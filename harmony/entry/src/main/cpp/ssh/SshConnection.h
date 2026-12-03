#ifndef REMOTE_DEV_SSH_CONNECTION_H
#define REMOTE_DEV_SSH_CONNECTION_H

#include <libssh2.h>
#include <libssh2_sftp.h>

#include <atomic>
#include <cstdint>
#include <functional>
#include <memory>
#include <mutex>
#include <stdexcept>
#include <string>
#include <unordered_map>
#include <vector>

namespace remote_dev::ssh {

struct SshFailure : std::runtime_error {
  SshFailure(const std::string& code, const std::string& message);
  std::string code;
};

struct ConnectOptions {
  std::string address;
  uint16_t port = 22;
  std::string username;
  std::string password;
  std::string publicKey;
  std::string privateKey;
  std::string privateKeyPassphrase;
  std::vector<std::string> trustedFingerprints;
  int timeoutMs = 12000;
};

struct SshConnection {
  int socketFd = -1;
  LIBSSH2_SESSION* session = nullptr;
  LIBSSH2_CHANNEL* ptyChannel = nullptr;
  LIBSSH2_SFTP* sftp = nullptr;
  std::string address;
  uint16_t port = 22;
  std::atomic<bool> cancelled{false};
  std::mutex mutex;

  ~SshConnection();
  void closeLocked();
  void cancel();
};

struct CommandExecResult {
  int exitCode = -1;
  bool timedOut = false;
  std::string stdoutText;
  std::string stderrText;
};

struct RemoteFileEntry {
  std::string name;
  std::string longName;
  uint64_t size = 0;
  uint32_t modifiedAt = 0;
  uint32_t permissions = 0;
  bool directory = false;
  bool symbolicLink = false;
};

void setSocketTimeout(int fd, int timeoutMs);
uint32_t connect(const ConnectOptions& options);
std::shared_ptr<SshConnection> findConnection(uint32_t id);
void close(uint32_t id);
void cancel(uint32_t id);
void openPty(uint32_t id, int columns, int rows, const std::string& command);
void write(uint32_t id, const std::string& data);
std::vector<uint8_t> read(uint32_t id, size_t maximumBytes, int timeoutMs);
void resize(uint32_t id, int columns, int rows);
CommandExecResult exec(uint32_t id, const std::string& command, const std::string& cwd, int timeoutMs);
std::vector<RemoteFileEntry> listFiles(uint32_t id, const std::string& path);
void upload(uint32_t id, const std::string& source, const std::string& destination,
            const std::function<void(uint64_t, uint64_t)>& progress);
void download(uint32_t id, const std::string& source, const std::string& destination,
              const std::function<void(uint64_t, uint64_t)>& progress);

}  // namespace remote_dev::ssh

#endif
