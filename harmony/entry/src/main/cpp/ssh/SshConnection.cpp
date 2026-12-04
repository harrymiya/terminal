#include "SshConnection.h"

#include <openssl/evp.h>

#include <arpa/inet.h>
#include <fcntl.h>
#include <netdb.h>
#include <poll.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <unistd.h>

#include <algorithm>
#include <array>
#include <chrono>
#include <cstring>
#include <sstream>
#include <utility>

namespace remote_dev::ssh {

void setSocketTimeout(int fd, int timeoutMs) {
  const int bounded = std::max(100, std::min(timeoutMs, 120000));
  timeval timeout{};
  timeout.tv_sec = bounded / 1000;
  timeout.tv_usec = (bounded % 1000) * 1000;
  setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof(timeout));
  setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, sizeof(timeout));
}

namespace {

std::mutex gConnectionsMutex;
std::unordered_map<uint32_t, std::shared_ptr<SshConnection>> gConnections;
std::atomic<uint32_t> gNextConnectionId{1};
std::once_flag gLibsshInit;

std::string jsonEscape(const std::string& value) {
  std::ostringstream escaped;
  for (const unsigned char ch : value) {
    switch (ch) {
      case '"': escaped << "\\\""; break;
      case '\\': escaped << "\\\\"; break;
      case '\b': escaped << "\\b"; break;
      case '\f': escaped << "\\f"; break;
      case '\n': escaped << "\\n"; break;
      case '\r': escaped << "\\r"; break;
      case '\t': escaped << "\\t"; break;
      default:
        if (ch < 0x20) {
          const char* hex = "0123456789abcdef";
          escaped << "\\u00" << hex[(ch >> 4) & 0x0f] << hex[ch & 0x0f];
        } else {
          escaped << static_cast<char>(ch);
        }
    }
  }
  return escaped.str();
}

int openSocket(const std::string& address, uint16_t port, int timeoutMs) {
  addrinfo hints{};
  hints.ai_family = AF_UNSPEC;
  hints.ai_socktype = SOCK_STREAM;
  hints.ai_protocol = IPPROTO_TCP;
  addrinfo* addresses = nullptr;
  const std::string service = std::to_string(port);
  const int lookup = getaddrinfo(address.c_str(), service.c_str(), &hints, &addresses);
  if (lookup != 0 || addresses == nullptr) {
    throw SshFailure("SSH_DNS_ERROR", "Could not resolve SSH host: " + address);
  }

  const auto deadline = std::chrono::steady_clock::now() + std::chrono::milliseconds(timeoutMs);
  int connected = -1;
  for (addrinfo* candidate = addresses; candidate != nullptr; candidate = candidate->ai_next) {
    int fd = socket(candidate->ai_family, candidate->ai_socktype, candidate->ai_protocol);
    if (fd < 0) continue;
    const int oldFlags = fcntl(fd, F_GETFL, 0);
    if (oldFlags < 0 || fcntl(fd, F_SETFL, oldFlags | O_NONBLOCK) < 0) {
      ::close(fd);
      continue;
    }
    int result = ::connect(fd, candidate->ai_addr, candidate->ai_addrlen);
    if (result < 0 && errno == EINPROGRESS) {
      const auto remaining = std::chrono::duration_cast<std::chrono::milliseconds>(
          deadline - std::chrono::steady_clock::now()).count();
      if (remaining > 0) {
        pollfd waitFd{fd, POLLOUT, 0};
        result = poll(&waitFd, 1, static_cast<int>(remaining));
        int socketError = 0;
        socklen_t errorLength = sizeof(socketError);
        if (result > 0 && getsockopt(fd, SOL_SOCKET, SO_ERROR, &socketError, &errorLength) == 0 &&
            socketError == 0) {
          result = 0;
        } else {
          result = -1;
        }
      }
    }
    if (result == 0 && fcntl(fd, F_SETFL, oldFlags) == 0) {
      setSocketTimeout(fd, timeoutMs);
      connected = fd;
      break;
    }
    ::close(fd);
    if (std::chrono::steady_clock::now() >= deadline) break;
  }
  freeaddrinfo(addresses);
  if (connected < 0) throw SshFailure("SSH_CONNECT_FAILED", "Could not connect to SSH endpoint");
  return connected;
}

std::string fingerprintForHostKey(const unsigned char* key, size_t keyLength) {
  if (key == nullptr || keyLength == 0) throw SshFailure("SSH_HOST_KEY_ERROR", "SSH server did not provide a host key");
  std::array<unsigned char, EVP_MAX_MD_SIZE> digest{};
  unsigned int digestLength = 0;
  if (EVP_Digest(key, keyLength, digest.data(), &digestLength, EVP_sha256(), nullptr) != 1 || digestLength != 32) {
    throw SshFailure("SSH_HOST_KEY_ERROR", "Could not calculate the SSH host-key fingerprint");
  }
  std::array<unsigned char, 64> encoded{};
  const int encodedLength = EVP_EncodeBlock(encoded.data(), digest.data(), static_cast<int>(digestLength));
  if (encodedLength <= 0) throw SshFailure("SSH_HOST_KEY_ERROR", "Could not encode the SSH host-key fingerprint");
  std::string result(reinterpret_cast<const char*>(encoded.data()), static_cast<size_t>(encodedLength));
  while (!result.empty() && result.back() == '=') result.pop_back();
  return "SHA256:" + result;
}

std::string lastSessionError(LIBSSH2_SESSION* session, const std::string& fallback) {
  char* message = nullptr;
  int length = 0;
  if (session != nullptr && libssh2_session_last_error(session, &message, &length, 0) == 0 &&
      message != nullptr && length > 0) {
    return std::string(message, static_cast<size_t>(length));
  }
  return fallback;
}

void ensureNotCancelled(const std::shared_ptr<SshConnection>& connection) {
  if (connection->cancelled.load()) throw SshFailure("SSH_CANCELLED", "SSH operation was cancelled");
  if (connection->session == nullptr || connection->socketFd < 0) {
    throw SshFailure("SSH_CLOSED", "SSH connection is closed");
  }
}

}  // namespace

SshFailure::SshFailure(const std::string& errorCode, const std::string& message)
    : std::runtime_error(message), code(errorCode) {}

SshConnection::~SshConnection() {
  std::lock_guard<std::mutex> lock(mutex);
  closeLocked();
}

void SshConnection::closeLocked() {
  if (ptyChannel != nullptr) {
    libssh2_channel_close(ptyChannel);
    libssh2_channel_free(ptyChannel);
    ptyChannel = nullptr;
  }
  if (sftp != nullptr) {
    libssh2_sftp_shutdown(sftp);
    sftp = nullptr;
  }
  if (session != nullptr) {
    libssh2_session_free(session);
    session = nullptr;
  }
  if (socketFd >= 0) {
    ::close(socketFd);
    socketFd = -1;
  }
}

void SshConnection::cancel() {
  cancelled.store(true);
  if (socketFd >= 0) shutdown(socketFd, SHUT_RDWR);
}

uint32_t connect(const ConnectOptions& options) {
  std::call_once(gLibsshInit, []() {
    if (libssh2_init(0) != 0) throw SshFailure("SSH_INIT_FAILED", "Could not initialize libssh2");
  });
  if (options.address.empty() || options.port < 1 || options.username.empty()) {
    throw SshFailure("SSH_INVALID_OPTIONS", "SSH address, port, and username are required");
  }
  const int timeoutMs = std::max(1000, std::min(options.timeoutMs, 120000));
  auto connection = std::make_shared<SshConnection>();
  connection->address = options.address;
  connection->port = options.port;
  connection->socketFd = openSocket(options.address, options.port, timeoutMs);
  connection->session = libssh2_session_init();
  if (connection->session == nullptr) throw SshFailure("SSH_INIT_FAILED", "Could not create SSH session");
  libssh2_session_set_blocking(connection->session, 1);
  libssh2_session_set_timeout(connection->session, static_cast<long>(timeoutMs));
  const int handshake = libssh2_session_handshake(connection->session, connection->socketFd);
  if (handshake != 0) {
    throw SshFailure("SSH_HANDSHAKE_FAILED", lastSessionError(connection->session, "SSH handshake failed"));
  }

  size_t hostKeyLength = 0;
  int hostKeyType = 0;
  const char* hostKey = libssh2_session_hostkey(connection->session, &hostKeyLength, &hostKeyType);
  (void)hostKeyType;
  const std::string fingerprint = fingerprintForHostKey(
      reinterpret_cast<const unsigned char*>(hostKey), hostKeyLength);
  const bool trusted = std::find(options.trustedFingerprints.begin(), options.trustedFingerprints.end(), fingerprint) !=
                       options.trustedFingerprints.end();
  if (!trusted) {
    const std::string challenge = "{\"address\":\"" + jsonEscape(options.address) + "\",\"port\":" +
        std::to_string(options.port) + ",\"fingerprint\":\"" + jsonEscape(fingerprint) + "\"}";
    throw SshFailure("HOST_KEY_APPROVAL_REQUIRED", challenge);
  }

  int authResult = LIBSSH2_ERROR_AUTHENTICATION_FAILED;
  if (!options.privateKey.empty()) {
    authResult = libssh2_userauth_publickey_frommemory(
        connection->session,
        options.username.c_str(), options.username.size(),
        options.publicKey.empty() ? nullptr : options.publicKey.data(), options.publicKey.size(),
        options.privateKey.data(), options.privateKey.size(),
        options.privateKeyPassphrase.empty() ? nullptr : options.privateKeyPassphrase.c_str());
  }
  if (authResult != 0 && !options.password.empty()) {
    authResult = libssh2_userauth_password_ex(connection->session,
        options.username.c_str(), static_cast<unsigned int>(options.username.size()),
        options.password.c_str(), static_cast<unsigned int>(options.password.size()), nullptr);
  }
  if (authResult != 0) {
    throw SshFailure("SSH_AUTH_FAILED", lastSessionError(connection->session, "SSH authentication failed"));
  }

  const uint32_t id = gNextConnectionId.fetch_add(1);
  {
    std::lock_guard<std::mutex> lock(gConnectionsMutex);
    gConnections[id] = connection;
  }
  return id;
}

std::shared_ptr<SshConnection> findConnection(uint32_t id) {
  std::lock_guard<std::mutex> lock(gConnectionsMutex);
  const auto found = gConnections.find(id);
  if (found == gConnections.end()) throw SshFailure("SSH_CLOSED", "SSH connection is no longer available");
  return found->second;
}

void cancel(uint32_t id) {
  const auto connection = findConnection(id);
  connection->cancel();
}

void close(uint32_t id) {
  std::shared_ptr<SshConnection> connection;
  {
    std::lock_guard<std::mutex> lock(gConnectionsMutex);
    const auto found = gConnections.find(id);
    if (found == gConnections.end()) return;
    connection = found->second;
    gConnections.erase(found);
  }
  connection->cancel();
  std::lock_guard<std::mutex> lock(connection->mutex);
  connection->closeLocked();
}

void openPty(uint32_t id, int columns, int rows, const std::string& command) {
  auto connection = findConnection(id);
  std::lock_guard<std::mutex> lock(connection->mutex);
  ensureNotCancelled(connection);
  if (connection->ptyChannel != nullptr) throw SshFailure("SSH_PTY_EXISTS", "A terminal PTY is already open");
  connection->ptyChannel = libssh2_channel_open_session(connection->session);
  if (connection->ptyChannel == nullptr) {
    throw SshFailure("SSH_PTY_FAILED", lastSessionError(connection->session, "Could not open SSH terminal channel"));
  }
  const int pty = libssh2_channel_request_pty_ex(connection->ptyChannel, "xterm-256color", 14, nullptr, 0,
      static_cast<int>(std::max(1, std::min(columns, 1000))),
      static_cast<int>(std::max(1, std::min(rows, 1000))), 0, 0);
  if (pty != 0) throw SshFailure("SSH_PTY_FAILED", "Remote server rejected terminal PTY allocation");
  if (libssh2_channel_shell(connection->ptyChannel) != 0) {
    throw SshFailure("SSH_PTY_FAILED", "Remote server rejected the terminal shell request");
  }
  if (!command.empty()) {
    const std::string initial = command + "\n";
    size_t offset = 0;
    while (offset < initial.size()) {
      ensureNotCancelled(connection);
      const ssize_t written = libssh2_channel_write(connection->ptyChannel, initial.data() + offset,
          static_cast<size_t>(initial.size() - offset));
      if (written <= 0) throw SshFailure("SSH_WRITE_FAILED", "Could not send initial terminal command");
      offset += static_cast<size_t>(written);
    }
  }
}

void write(uint32_t id, const std::string& data) {
  auto connection = findConnection(id);
  std::lock_guard<std::mutex> lock(connection->mutex);
  ensureNotCancelled(connection);
  if (connection->ptyChannel == nullptr) throw SshFailure("SSH_PTY_CLOSED", "SSH terminal PTY is not open");
  size_t offset = 0;
  while (offset < data.size()) {
    ensureNotCancelled(connection);
    const ssize_t written = libssh2_channel_write(connection->ptyChannel, data.data() + offset, data.size() - offset);
    if (written <= 0) throw SshFailure("SSH_WRITE_FAILED", lastSessionError(connection->session, "SSH write failed"));
    offset += static_cast<size_t>(written);
  }
}

std::vector<uint8_t> read(uint32_t id, size_t maximumBytes, int timeoutMs) {
  auto connection = findConnection(id);
  std::lock_guard<std::mutex> lock(connection->mutex);
  ensureNotCancelled(connection);
  if (connection->ptyChannel == nullptr) throw SshFailure("SSH_PTY_CLOSED", "SSH terminal PTY is not open");
  setSocketTimeout(connection->socketFd, timeoutMs);
  libssh2_session_set_timeout(connection->session, static_cast<long>(std::max(100, std::min(timeoutMs, 120000))));
  std::vector<uint8_t> bytes(std::max<size_t>(1, std::min<size_t>(maximumBytes, 1024 * 1024)));
  const ssize_t count = libssh2_channel_read(connection->ptyChannel, reinterpret_cast<char*>(bytes.data()), bytes.size());
  if (count == LIBSSH2_ERROR_EAGAIN || count == LIBSSH2_ERROR_TIMEOUT || count == 0) return {};
  if (count < 0) throw SshFailure("SSH_READ_FAILED", lastSessionError(connection->session, "SSH terminal read failed"));
  bytes.resize(static_cast<size_t>(count));
  return bytes;
}

void resize(uint32_t id, int columns, int rows) {
  auto connection = findConnection(id);
  std::lock_guard<std::mutex> lock(connection->mutex);
  ensureNotCancelled(connection);
  if (connection->ptyChannel == nullptr) throw SshFailure("SSH_PTY_CLOSED", "SSH terminal PTY is not open");
  const int result = libssh2_channel_request_pty_size_ex(connection->ptyChannel,
      std::max(1, std::min(columns, 1000)), std::max(1, std::min(rows, 1000)), 0, 0);
  if (result != 0) throw SshFailure("SSH_RESIZE_FAILED", "Remote server rejected terminal resize");
}

}  // namespace remote_dev::ssh
