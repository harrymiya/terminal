#include "SshConnection.h"

#include <sys/stat.h>

#include <algorithm>
#include <array>
#include <chrono>
#include <cstdio>
#include <cstring>
#include <thread>

namespace remote_dev::ssh {
namespace {

std::shared_ptr<SshConnection> requireConnection(uint32_t id) {
  auto connection = findConnection(id);
  if (connection->cancelled.load() || connection->session == nullptr) {
    throw SshFailure("SSH_CLOSED", "SSH connection is closed");
  }
  return connection;
}

LIBSSH2_SFTP* ensureSftp(SshConnection& connection) {
  if (connection.sftp == nullptr) {
    connection.sftp = libssh2_sftp_init(connection.session);
    if (connection.sftp == nullptr) {
      throw SshFailure("SFTP_INIT_FAILED", "Could not start the remote SFTP subsystem");
    }
  }
  return connection.sftp;
}

void checkCancelled(const SshConnection& connection) {
  if (connection.cancelled.load()) throw SshFailure("SSH_CANCELLED", "SSH operation was cancelled");
}

class RemoteHandle {
 public:
  explicit RemoteHandle(LIBSSH2_SFTP_HANDLE* handle) : handle_(handle) {}
  ~RemoteHandle() { if (handle_ != nullptr) libssh2_sftp_close_handle(handle_); }
  RemoteHandle(const RemoteHandle&) = delete;
  RemoteHandle& operator=(const RemoteHandle&) = delete;
  LIBSSH2_SFTP_HANDLE* get() const { return handle_; }
 private:
  LIBSSH2_SFTP_HANDLE* handle_;
};

class LocalFile {
 public:
  LocalFile(const std::string& path, const char* mode) : file_(std::fopen(path.c_str(), mode)) {}
  ~LocalFile() { if (file_ != nullptr) std::fclose(file_); }
  LocalFile(const LocalFile&) = delete;
  LocalFile& operator=(const LocalFile&) = delete;
  FILE* get() const { return file_; }
 private:
  FILE* file_;
};

uint64_t localFileSize(FILE* file) {
  if (fseeko(file, 0, SEEK_END) != 0) return 0;
  const off_t size = ftello(file);
  if (size < 0 || fseeko(file, 0, SEEK_SET) != 0) return 0;
  return static_cast<uint64_t>(size);
}

std::string shellQuote(const std::string& path) {
  std::string quoted = "'";
  for (const char ch : path) {
    if (ch == '\'') quoted += "'\\''";
    else quoted += ch;
  }
  quoted += "'";
  return quoted;
}

}  // namespace

CommandExecResult exec(uint32_t id, const std::string& command, const std::string& cwd, int timeoutMs) {
  auto connection = requireConnection(id);
  std::lock_guard<std::mutex> lock(connection->mutex);
  checkCancelled(*connection);
  if (command.empty()) throw SshFailure("SSH_INVALID_COMMAND", "Remote command cannot be empty");

  const int boundedTimeout = std::max(1000, std::min(timeoutMs, 600000));
  LIBSSH2_CHANNEL* channel = libssh2_channel_open_session(connection->session);
  if (channel == nullptr) throw SshFailure("SSH_EXEC_FAILED", "Could not open remote command channel");
  const auto closeChannel = [&channel]() {
    if (channel != nullptr) {
      libssh2_channel_close(channel);
      libssh2_channel_free(channel);
      channel = nullptr;
    }
  };

  std::string request = command;
  if (!cwd.empty()) request = "cd -- " + shellQuote(cwd) + " && " + command;
  const int started = libssh2_channel_process_startup(channel, "exec", 4, request.c_str(), request.size());
  if (started != 0) {
    closeChannel();
    throw SshFailure("SSH_EXEC_FAILED", "Remote server rejected command execution");
  }

  CommandExecResult result;
  std::array<char, 8192> buffer{};
  const auto deadline = std::chrono::steady_clock::now() + std::chrono::milliseconds(boundedTimeout);
  try {
    while (!libssh2_channel_eof(channel)) {
      checkCancelled(*connection);
      if (std::chrono::steady_clock::now() >= deadline) {
        result.timedOut = true;
        break;
      }
      const auto remaining = std::chrono::duration_cast<std::chrono::milliseconds>(
          deadline - std::chrono::steady_clock::now()).count();
      const int sliceMs = static_cast<int>(std::max<int64_t>(100, std::min<int64_t>(remaining, 500)));
      setSocketTimeout(connection->socketFd, sliceMs);
      libssh2_session_set_timeout(connection->session, sliceMs);
      bool received = false;
      for (int stream = 0; stream <= 1; ++stream) {
        const ssize_t count = libssh2_channel_read_ex(channel, stream, buffer.data(), buffer.size());
        if (count > 0) {
          received = true;
          if (stream == 0) result.stdoutText.append(buffer.data(), static_cast<size_t>(count));
          else result.stderrText.append(buffer.data(), static_cast<size_t>(count));
        } else if (count < 0 && count != LIBSSH2_ERROR_EAGAIN && count != LIBSSH2_ERROR_TIMEOUT) {
          throw SshFailure("SSH_EXEC_FAILED", "Remote command output failed");
        }
      }
      if (!received && !libssh2_channel_eof(channel)) std::this_thread::sleep_for(std::chrono::milliseconds(20));
    }
    if (result.timedOut) {
      libssh2_channel_send_eof(channel);
      result.exitCode = -1;
    } else {
      libssh2_channel_wait_closed(channel);
      result.exitCode = libssh2_channel_get_exit_status(channel);
    }
  } catch (...) {
    closeChannel();
    throw;
  }
  closeChannel();
  setSocketTimeout(connection->socketFd, 12000);
  libssh2_session_set_timeout(connection->session, 12000);
  return result;
}

std::vector<RemoteFileEntry> listFiles(uint32_t id, const std::string& path) {
  auto connection = requireConnection(id);
  std::lock_guard<std::mutex> lock(connection->mutex);
  checkCancelled(*connection);
  LIBSSH2_SFTP* sftp = ensureSftp(*connection);
  LIBSSH2_SFTP_HANDLE* rawDirectory = libssh2_sftp_opendir(sftp, path.c_str());
  if (rawDirectory == nullptr) throw SshFailure("SFTP_LIST_FAILED", "Could not open remote directory: " + path);
  RemoteHandle directory(rawDirectory);
  std::vector<RemoteFileEntry> entries;
  std::array<char, 4096> name{};
  std::array<char, 8192> longName{};
  for (;;) {
    checkCancelled(*connection);
    LIBSSH2_SFTP_ATTRIBUTES attributes{};
    const ssize_t length = libssh2_sftp_readdir_ex(directory.get(), name.data(), name.size() - 1,
        longName.data(), longName.size() - 1, &attributes);
    if (length == 0) break;
    if (length < 0) throw SshFailure("SFTP_LIST_FAILED", "Could not read remote directory entries");
    name[static_cast<size_t>(length)] = '\0';
    RemoteFileEntry entry;
    entry.name.assign(name.data(), static_cast<size_t>(length));
    entry.longName.assign(longName.data());
    entry.size = (attributes.flags & LIBSSH2_SFTP_ATTR_SIZE) != 0 ? attributes.filesize : 0;
    entry.modifiedAt = (attributes.flags & LIBSSH2_SFTP_ATTR_ACMODTIME) != 0 ? attributes.mtime : 0;
    entry.permissions = (attributes.flags & LIBSSH2_SFTP_ATTR_PERMISSIONS) != 0 ? attributes.permissions : 0;
    const uint32_t type = entry.permissions & LIBSSH2_SFTP_S_IFMT;
    entry.directory = type == LIBSSH2_SFTP_S_IFDIR;
    entry.symbolicLink = type == LIBSSH2_SFTP_S_IFLNK;
    entries.push_back(entry);
  }
  return entries;
}

void upload(uint32_t id, const std::string& source, const std::string& destination,
            const std::function<void(uint64_t, uint64_t)>& progress) {
  auto connection = requireConnection(id);
  std::lock_guard<std::mutex> lock(connection->mutex);
  checkCancelled(*connection);
  LocalFile local(source, "rb");
  if (local.get() == nullptr) throw SshFailure("SFTP_LOCAL_FILE_ERROR", "Could not open local file for upload");
  const uint64_t total = localFileSize(local.get());
  LIBSSH2_SFTP* sftp = ensureSftp(*connection);
  LIBSSH2_SFTP_HANDLE* rawRemote = libssh2_sftp_open(sftp, destination.c_str(),
      LIBSSH2_FXF_WRITE | LIBSSH2_FXF_CREAT | LIBSSH2_FXF_TRUNC,
      LIBSSH2_SFTP_S_IRUSR | LIBSSH2_SFTP_S_IWUSR | LIBSSH2_SFTP_S_IRGRP | LIBSSH2_SFTP_S_IROTH);
  if (rawRemote == nullptr) throw SshFailure("SFTP_UPLOAD_FAILED", "Could not create remote file: " + destination);
  RemoteHandle remote(rawRemote);
  std::array<char, 64 * 1024> buffer{};
  uint64_t transferred = 0;
  for (;;) {
    checkCancelled(*connection);
    const size_t count = std::fread(buffer.data(), 1, buffer.size(), local.get());
    if (count == 0) {
      if (std::ferror(local.get()) != 0) throw SshFailure("SFTP_LOCAL_FILE_ERROR", "Could not read local file");
      break;
    }
    size_t offset = 0;
    while (offset < count) {
      checkCancelled(*connection);
      const ssize_t written = libssh2_sftp_write(remote.get(), buffer.data() + offset, count - offset);
      if (written <= 0) throw SshFailure("SFTP_UPLOAD_FAILED", "Remote file write failed");
      offset += static_cast<size_t>(written);
      transferred += static_cast<uint64_t>(written);
    }
    if (progress) progress(transferred, total);
  }
  if (progress) progress(total, total);
}

void download(uint32_t id, const std::string& source, const std::string& destination,
              const std::function<void(uint64_t, uint64_t)>& progress) {
  auto connection = requireConnection(id);
  std::lock_guard<std::mutex> lock(connection->mutex);
  checkCancelled(*connection);
  LIBSSH2_SFTP* sftp = ensureSftp(*connection);
  LIBSSH2_SFTP_ATTRIBUTES attributes{};
  uint64_t total = 0;
  if (libssh2_sftp_stat(sftp, source.c_str(), &attributes) == 0 &&
      (attributes.flags & LIBSSH2_SFTP_ATTR_SIZE) != 0) total = attributes.filesize;
  LIBSSH2_SFTP_HANDLE* rawRemote = libssh2_sftp_open(sftp, source.c_str(), LIBSSH2_FXF_READ, 0);
  if (rawRemote == nullptr) throw SshFailure("SFTP_DOWNLOAD_FAILED", "Could not open remote file: " + source);
  RemoteHandle remote(rawRemote);
  LocalFile local(destination, "wb");
  if (local.get() == nullptr) throw SshFailure("SFTP_LOCAL_FILE_ERROR", "Could not create local download file");
  std::array<char, 64 * 1024> buffer{};
  uint64_t transferred = 0;
  for (;;) {
    checkCancelled(*connection);
    const ssize_t count = libssh2_sftp_read(remote.get(), buffer.data(), buffer.size());
    if (count == 0) break;
    if (count < 0) throw SshFailure("SFTP_DOWNLOAD_FAILED", "Remote file read failed");
    const size_t bytes = static_cast<size_t>(count);
    if (std::fwrite(buffer.data(), 1, bytes, local.get()) != bytes) {
      throw SshFailure("SFTP_LOCAL_FILE_ERROR", "Could not write local download file");
    }
    transferred += static_cast<uint64_t>(count);
    if (progress) progress(transferred, total);
  }
  if (std::fflush(local.get()) != 0) throw SshFailure("SFTP_LOCAL_FILE_ERROR", "Could not flush local download file");
  if (progress) progress(transferred, total);
}

}  // namespace remote_dev::ssh
