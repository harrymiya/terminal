#include "SshConnection.h"

#include <node_api.h>

#include <openssl/bio.h>
#include <openssl/bn.h>
#include <openssl/core_names.h>
#include <openssl/crypto.h>
#include <openssl/evp.h>
#include <openssl/pem.h>
#include <openssl/rsa.h>

#include <algorithm>
#include <cstring>
#include <functional>
#include <memory>
#include <stdexcept>
#include <string>
#include <utility>
#include <vector>

#include <openssl/buffer.h>

namespace {

using remote_dev::ssh::CommandExecResult;
using remote_dev::ssh::ConnectOptions;
using remote_dev::ssh::RemoteFileEntry;
using remote_dev::ssh::SshFailure;

struct ProgressUpdate {
  uint64_t transferred;
  uint64_t total;
};

struct AsyncJob {
  napi_async_work work = nullptr;
  napi_deferred deferred = nullptr;
  napi_threadsafe_function progress = nullptr;
  std::function<void(AsyncJob&)> execute;
  std::function<napi_value(napi_env, AsyncJob&)> result;
  std::string error;
  std::string errorCode;
  uint32_t connectionId = 0;
  int exitCode = 0;
  bool timedOut = false;
  std::string text;
  std::string stderrText;
  std::vector<uint8_t> bytes;
  std::vector<RemoteFileEntry> entries;
  std::string path;
  std::string privateKey;
  std::string publicKey;

  ~AsyncJob() {
    if (!privateKey.empty()) OPENSSL_cleanse(privateKey.data(), privateKey.size());
  }
};

void AppendUInt32(std::vector<uint8_t>& target, uint32_t value) {
  target.push_back(static_cast<uint8_t>((value >> 24) & 0xff));
  target.push_back(static_cast<uint8_t>((value >> 16) & 0xff));
  target.push_back(static_cast<uint8_t>((value >> 8) & 0xff));
  target.push_back(static_cast<uint8_t>(value & 0xff));
}

void AppendSshString(std::vector<uint8_t>& target, const uint8_t* bytes, size_t size) {
  AppendUInt32(target, static_cast<uint32_t>(size));
  target.insert(target.end(), bytes, bytes + size);
}

void AppendMpint(std::vector<uint8_t>& target, const BIGNUM* value) {
  if (value == nullptr || BN_is_zero(value)) {
    AppendUInt32(target, 0);
    return;
  }
  const size_t size = static_cast<size_t>(BN_num_bytes(value));
  std::vector<uint8_t> encoded(size + (BN_is_bit_set(value, static_cast<int>(size * 8 - 1)) ? 1 : 0), 0);
  const size_t offset = encoded.size() - size;
  if (BN_bn2bin(value, encoded.data() + offset) != static_cast<int>(size)) {
    throw std::runtime_error("Could not encode the SSH public-key integer");
  }
  AppendUInt32(target, static_cast<uint32_t>(encoded.size()));
  target.insert(target.end(), encoded.begin(), encoded.end());
}

std::string Base64(const std::vector<uint8_t>& bytes) {
  if (bytes.empty()) return {};
  std::string encoded(4 * ((bytes.size() + 2) / 3), '\0');
  const int size = EVP_EncodeBlock(reinterpret_cast<unsigned char*>(encoded.data()), bytes.data(),
                                   static_cast<int>(bytes.size()));
  if (size < 0) throw std::runtime_error("Could not encode the SSH public key");
  encoded.resize(static_cast<size_t>(size));
  return encoded;
}

void GenerateRsaSshKeyPair(AsyncJob& job) {
  EVP_PKEY_CTX* generator = EVP_PKEY_CTX_new_id(EVP_PKEY_RSA, nullptr);
  EVP_PKEY* key = nullptr;
  BIO* privateBio = nullptr;
  BIGNUM* exponent = nullptr;
  BIGNUM* modulus = nullptr;
  try {
    if (generator == nullptr || EVP_PKEY_keygen_init(generator) <= 0 ||
        EVP_PKEY_CTX_set_rsa_keygen_bits(generator, 3072) <= 0 || EVP_PKEY_keygen(generator, &key) <= 0) {
      throw std::runtime_error("OpenSSL could not generate an RSA-3072 SSH key");
    }
    if (EVP_PKEY_get_bn_param(key, OSSL_PKEY_PARAM_RSA_E, &exponent) != 1 ||
        EVP_PKEY_get_bn_param(key, OSSL_PKEY_PARAM_RSA_N, &modulus) != 1) {
      throw std::runtime_error("OpenSSL could not read the generated RSA public key");
    }
    privateBio = BIO_new(BIO_s_mem());
    if (privateBio == nullptr || PEM_write_bio_PrivateKey(privateBio, key, nullptr, nullptr, 0, nullptr, nullptr) != 1) {
      throw std::runtime_error("OpenSSL could not encode the generated SSH private key");
    }
    BUF_MEM* privateBuffer = nullptr;
    BIO_get_mem_ptr(privateBio, &privateBuffer);
    if (privateBuffer == nullptr || privateBuffer->data == nullptr || privateBuffer->length == 0) {
      throw std::runtime_error("OpenSSL returned an empty SSH private key");
    }
    job.privateKey.assign(privateBuffer->data, privateBuffer->length);

    const std::string algorithm = "ssh-rsa";
    std::vector<uint8_t> wire;
    AppendSshString(wire, reinterpret_cast<const uint8_t*>(algorithm.data()), algorithm.size());
    AppendMpint(wire, exponent);
    AppendMpint(wire, modulus);
    job.publicKey = algorithm + " " + Base64(wire) + " remote-dev-terminal";
    if (privateBuffer->data != nullptr) OPENSSL_cleanse(privateBuffer->data, privateBuffer->length);
    BIO_free(privateBio);
    privateBio = nullptr;
    BN_clear_free(exponent);
    BN_clear_free(modulus);
    EVP_PKEY_free(key);
    EVP_PKEY_CTX_free(generator);
  } catch (...) {
    if (privateBio != nullptr) {
      BUF_MEM* privateBuffer = nullptr;
      BIO_get_mem_ptr(privateBio, &privateBuffer);
      if (privateBuffer != nullptr && privateBuffer->data != nullptr) OPENSSL_cleanse(privateBuffer->data, privateBuffer->length);
      BIO_free(privateBio);
    }
    BN_clear_free(exponent);
    BN_clear_free(modulus);
    EVP_PKEY_free(key);
    EVP_PKEY_CTX_free(generator);
    throw;
  }
}

void CallProgressOnJsThread(napi_env env, napi_value callback, void*, void* data) {
  std::unique_ptr<ProgressUpdate> update(static_cast<ProgressUpdate*>(data));
  if (env == nullptr || callback == nullptr || update == nullptr) return;
  napi_value values[2];
  napi_create_double(env, static_cast<double>(update->transferred), &values[0]);
  napi_create_double(env, static_cast<double>(update->total), &values[1]);
  napi_value receiver;
  napi_get_undefined(env, &receiver);
  napi_call_function(env, receiver, callback, 2, values, nullptr);
}

napi_value MakeError(napi_env env, const std::string& code, const std::string& message) {
  napi_value text;
  napi_value error;
  napi_create_string_utf8(env, message.c_str(), message.size(), &text);
  napi_create_error(env, nullptr, text, &error);
  if (!code.empty()) {
    napi_value codeValue;
    napi_create_string_utf8(env, code.c_str(), code.size(), &codeValue);
    napi_set_named_property(env, error, "code", codeValue);
  }
  return error;
}

void ExecuteAsyncWork(napi_env, void* data) {
  auto* job = static_cast<AsyncJob*>(data);
  try {
    job->execute(*job);
  } catch (const SshFailure& failure) {
    job->errorCode = failure.code;
    job->error = failure.what();
  } catch (const std::exception& failure) {
    job->errorCode = "SSH_NATIVE_ERROR";
    job->error = failure.what();
  } catch (...) {
    job->errorCode = "SSH_NATIVE_ERROR";
    job->error = "Unexpected native SSH error";
  }
}

void CompleteAsyncWork(napi_env env, napi_status status, void* data) {
  std::unique_ptr<AsyncJob> job(static_cast<AsyncJob*>(data));
  if (status != napi_ok && job->error.empty()) {
    job->errorCode = "SSH_CANCELLED";
    job->error = "SSH operation was cancelled";
  }
  if (job->progress != nullptr) {
    napi_release_threadsafe_function(job->progress, napi_tsfn_release);
    job->progress = nullptr;
  }
  if (!job->error.empty()) {
    napi_reject_deferred(env, job->deferred, MakeError(env, job->errorCode, job->error));
  } else {
    napi_resolve_deferred(env, job->deferred, job->result(env, *job));
  }
  napi_delete_async_work(env, job->work);
}

napi_value QueueAsync(napi_env env, const char* name,
                      std::function<void(AsyncJob&)> execute,
                      std::function<napi_value(napi_env, AsyncJob&)> result,
                      napi_threadsafe_function progress = nullptr) {
  auto job = std::make_unique<AsyncJob>();
  job->execute = std::move(execute);
  job->result = std::move(result);
  job->progress = progress;
  napi_value promise;
  if (napi_create_promise(env, &job->deferred, &promise) != napi_ok) {
    if (progress != nullptr) napi_release_threadsafe_function(progress, napi_tsfn_abort);
    return nullptr;
  }
  napi_value resourceName;
  napi_create_string_utf8(env, name, NAPI_AUTO_LENGTH, &resourceName);
  if (napi_create_async_work(env, nullptr, resourceName, ExecuteAsyncWork, CompleteAsyncWork,
                             job.get(), &job->work) != napi_ok) {
    if (progress != nullptr) napi_release_threadsafe_function(progress, napi_tsfn_abort);
    napi_reject_deferred(env, job->deferred, MakeError(env, "SSH_ASYNC_FAILED", "Could not create SSH async work"));
    return promise;
  }
  if (napi_queue_async_work(env, job->work) != napi_ok) {
    napi_delete_async_work(env, job->work);
    if (progress != nullptr) napi_release_threadsafe_function(progress, napi_tsfn_abort);
    napi_reject_deferred(env, job->deferred, MakeError(env, "SSH_ASYNC_FAILED", "Could not queue SSH async work"));
    return promise;
  }
  job.release();
  return promise;
}

bool ReadString(napi_env env, napi_value value, std::string& output, bool required = false) {
  napi_valuetype type;
  if (napi_typeof(env, value, &type) != napi_ok) return false;
  if (type == napi_undefined || type == napi_null) return !required;
  if (type != napi_string) return false;
  size_t length = 0;
  if (napi_get_value_string_utf8(env, value, nullptr, 0, &length) != napi_ok) return false;
  output.resize(length + 1);
  size_t copied = 0;
  if (napi_get_value_string_utf8(env, value, output.data(), length + 1, &copied) != napi_ok) return false;
  output.resize(copied);
  return true;
}

bool ReadNamedString(napi_env env, napi_value object, const char* name, std::string& output, bool required = false) {
  napi_value value;
  if (napi_get_named_property(env, object, name, &value) != napi_ok) return !required;
  return ReadString(env, value, output, required);
}

int32_t ReadNamedInteger(napi_env env, napi_value object, const char* name, int32_t fallback) {
  napi_value value;
  if (napi_get_named_property(env, object, name, &value) != napi_ok) return fallback;
  napi_valuetype type;
  int32_t number = fallback;
  if (napi_typeof(env, value, &type) == napi_ok && type == napi_number) napi_get_value_int32(env, value, &number);
  return number;
}

uint32_t ReadConnectionId(napi_env env, napi_value value) {
  napi_valuetype type;
  double id = 0;
  if (napi_typeof(env, value, &type) != napi_ok || type != napi_number ||
      napi_get_value_double(env, value, &id) != napi_ok || id < 1 || id > UINT32_MAX) {
    napi_throw_range_error(env, nullptr, "Connection id must be a positive integer");
    return 0;
  }
  return static_cast<uint32_t>(id);
}

bool ReadStringArray(napi_env env, napi_value object, const char* name, std::vector<std::string>& output) {
  napi_value array;
  if (napi_get_named_property(env, object, name, &array) != napi_ok) return true;
  bool isArray = false;
  if (napi_is_array(env, array, &isArray) != napi_ok || !isArray) return false;
  uint32_t length = 0;
  napi_get_array_length(env, array, &length);
  for (uint32_t index = 0; index < length; ++index) {
    napi_value value;
    std::string item;
    if (napi_get_element(env, array, index, &value) != napi_ok || !ReadString(env, value, item, true)) return false;
    output.push_back(std::move(item));
  }
  return true;
}

napi_value NumberValue(napi_env env, double number) {
  napi_value value;
  napi_create_double(env, number, &value);
  return value;
}

napi_value StringValue(napi_env env, const std::string& value) {
  napi_value result;
  napi_create_string_utf8(env, value.c_str(), value.size(), &result);
  return result;
}

napi_value CreateReadBuffer(napi_env env, const std::vector<uint8_t>& bytes) {
  napi_value buffer;
  void* data = nullptr;
  napi_create_arraybuffer(env, bytes.size(), &data, &buffer);
  if (!bytes.empty() && data != nullptr) std::memcpy(data, bytes.data(), bytes.size());
  napi_value typedArray;
  napi_create_typedarray(env, napi_uint8_array, bytes.size(), buffer, 0, &typedArray);
  return typedArray;
}

napi_threadsafe_function CreateProgressFunction(napi_env env, napi_value callback, const char* name) {
  napi_valuetype type;
  if (napi_typeof(env, callback, &type) != napi_ok || type == napi_undefined || type == napi_null) return nullptr;
  if (type != napi_function) return nullptr;
  napi_value resourceName;
  napi_create_string_utf8(env, name, NAPI_AUTO_LENGTH, &resourceName);
  napi_threadsafe_function progress = nullptr;
  if (napi_create_threadsafe_function(env, callback, nullptr, resourceName, 0, 1, nullptr, nullptr,
                                      nullptr, CallProgressOnJsThread, &progress) != napi_ok) return nullptr;
  return progress;
}

napi_value Connect(napi_env env, napi_callback_info info) {
  size_t argc = 1;
  napi_value args[1];
  napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
  if (argc < 1) return MakeError(env, "SSH_INVALID_OPTIONS", "SSH options are required");
  ConnectOptions options;
  if (!ReadNamedString(env, args[0], "address", options.address, true) ||
      !ReadNamedString(env, args[0], "username", options.username, true) ||
      !ReadNamedString(env, args[0], "password", options.password) ||
      !ReadNamedString(env, args[0], "publicKey", options.publicKey) ||
      !ReadNamedString(env, args[0], "privateKey", options.privateKey) ||
      !ReadNamedString(env, args[0], "privateKeyPassphrase", options.privateKeyPassphrase) ||
      !ReadStringArray(env, args[0], "trustedFingerprints", options.trustedFingerprints)) {
    napi_throw_type_error(env, nullptr, "SSH options contain invalid string fields");
    return nullptr;
  }
  const int32_t port = ReadNamedInteger(env, args[0], "port", 22);
  if (port < 1 || port > 65535) {
    napi_throw_range_error(env, nullptr, "SSH port must be between 1 and 65535");
    return nullptr;
  }
  options.port = static_cast<uint16_t>(port);
  options.timeoutMs = ReadNamedInteger(env, args[0], "timeoutMs", 12000);
  return QueueAsync(env, "ssh.connect",
      [options](AsyncJob& job) { job.connectionId = remote_dev::ssh::connect(options); },
      [](napi_env resultEnv, AsyncJob& job) { return NumberValue(resultEnv, job.connectionId); });
}

napi_value OpenPty(napi_env env, napi_callback_info info) {
  size_t argc = 4;
  napi_value args[4];
  napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
  if (argc < 3) return MakeError(env, "SSH_INVALID_OPTIONS", "Connection id, columns, and rows are required");
  const uint32_t id = ReadConnectionId(env, args[0]);
  if (id == 0) return nullptr;
  int32_t columns = 80;
  int32_t rows = 24;
  napi_get_value_int32(env, args[1], &columns);
  napi_get_value_int32(env, args[2], &rows);
  std::string command;
  if (argc > 3 && !ReadString(env, args[3], command)) return MakeError(env, "SSH_INVALID_OPTIONS", "Invalid PTY command");
  return QueueAsync(env, "ssh.openPty",
      [=](AsyncJob&) { remote_dev::ssh::openPty(id, columns, rows, command); },
      [](napi_env resultEnv, AsyncJob&) { napi_value value; napi_get_undefined(resultEnv, &value); return value; });
}

napi_value Write(napi_env env, napi_callback_info info) {
  size_t argc = 2;
  napi_value args[2];
  napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
  if (argc < 2) return MakeError(env, "SSH_INVALID_OPTIONS", "Connection id and terminal data are required");
  const uint32_t id = ReadConnectionId(env, args[0]);
  if (id == 0) return nullptr;
  std::string data;
  if (!ReadString(env, args[1], data, true)) return MakeError(env, "SSH_INVALID_OPTIONS", "Terminal data must be a string");
  return QueueAsync(env, "ssh.write",
      [id, data](AsyncJob&) { remote_dev::ssh::write(id, data); },
      [](napi_env resultEnv, AsyncJob&) { napi_value value; napi_get_undefined(resultEnv, &value); return value; });
}

napi_value Read(napi_env env, napi_callback_info info) {
  size_t argc = 3;
  napi_value args[3];
  napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
  if (argc < 1) return MakeError(env, "SSH_INVALID_OPTIONS", "Connection id is required");
  const uint32_t id = ReadConnectionId(env, args[0]);
  int32_t maximumBytes = 16384;
  if (argc > 1) napi_get_value_int32(env, args[1], &maximumBytes);
  int32_t timeoutMs = 250;
  if (argc > 2) napi_get_value_int32(env, args[2], &timeoutMs);
  return QueueAsync(env, "ssh.read",
      [=](AsyncJob& job) { job.bytes = remote_dev::ssh::read(id, static_cast<size_t>(maximumBytes), timeoutMs); },
      [](napi_env resultEnv, AsyncJob& job) { return CreateReadBuffer(resultEnv, job.bytes); });
}

napi_value Resize(napi_env env, napi_callback_info info) {
  size_t argc = 3;
  napi_value args[3];
  napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
  if (argc < 3) return MakeError(env, "SSH_INVALID_OPTIONS", "Connection id, columns, and rows are required");
  const uint32_t id = ReadConnectionId(env, args[0]);
  if (id == 0) return nullptr;
  int32_t columns = 80;
  int32_t rows = 24;
  napi_get_value_int32(env, args[1], &columns);
  napi_get_value_int32(env, args[2], &rows);
  return QueueAsync(env, "ssh.resize",
      [=](AsyncJob&) { remote_dev::ssh::resize(id, columns, rows); },
      [](napi_env resultEnv, AsyncJob&) { napi_value value; napi_get_undefined(resultEnv, &value); return value; });
}

napi_value Exec(napi_env env, napi_callback_info info) {
  size_t argc = 4;
  napi_value args[4];
  napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
  if (argc < 2) return MakeError(env, "SSH_INVALID_OPTIONS", "Connection id and command are required");
  const uint32_t id = ReadConnectionId(env, args[0]);
  if (id == 0) return nullptr;
  std::string command;
  std::string cwd;
  if (!ReadString(env, args[1], command, true) || (argc > 2 && !ReadString(env, args[2], cwd))) {
    napi_throw_type_error(env, nullptr, "Remote command and working directory must be strings");
    return nullptr;
  }
  const int32_t timeoutMs = argc > 3 ? [&]() { int32_t value = 30000; napi_get_value_int32(env, args[3], &value); return value; }() : 30000;
  return QueueAsync(env, "ssh.exec",
      [=](AsyncJob& job) {
        const CommandExecResult result = remote_dev::ssh::exec(id, command, cwd, timeoutMs);
        job.exitCode = result.exitCode;
        job.timedOut = result.timedOut;
        job.text = result.stdoutText;
        job.stderrText = result.stderrText;
      },
      [](napi_env resultEnv, AsyncJob& job) {
        napi_value result;
        napi_create_object(resultEnv, &result);
        napi_set_named_property(resultEnv, result, "exitCode", NumberValue(resultEnv, job.exitCode));
        napi_value timedOut;
        napi_get_boolean(resultEnv, job.timedOut, &timedOut);
        napi_set_named_property(resultEnv, result, "timedOut", timedOut);
        napi_set_named_property(resultEnv, result, "stdout", StringValue(resultEnv, job.text));
        napi_set_named_property(resultEnv, result, "stderr", StringValue(resultEnv, job.stderrText));
        return result;
      });
}

napi_value ListFiles(napi_env env, napi_callback_info info) {
  size_t argc = 2;
  napi_value args[2];
  napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
  if (argc < 2) return MakeError(env, "SSH_INVALID_OPTIONS", "Connection id and remote path are required");
  const uint32_t id = ReadConnectionId(env, args[0]);
  if (id == 0) return nullptr;
  std::string path;
  if (!ReadString(env, args[1], path, true)) return MakeError(env, "SSH_INVALID_OPTIONS", "Remote path must be a string");
  return QueueAsync(env, "ssh.listFiles",
      [=](AsyncJob& job) { job.path = path; job.entries = remote_dev::ssh::listFiles(id, path); },
      [](napi_env resultEnv, AsyncJob& job) {
        napi_value result;
        napi_value entries;
        napi_create_object(resultEnv, &result);
        napi_create_array_with_length(resultEnv, job.entries.size(), &entries);
        napi_set_named_property(resultEnv, result, "path", StringValue(resultEnv, job.path));
        for (size_t index = 0; index < job.entries.size(); ++index) {
          const RemoteFileEntry& entry = job.entries[index];
          napi_value item;
          napi_create_object(resultEnv, &item);
          napi_set_named_property(resultEnv, item, "name", StringValue(resultEnv, entry.name));
          napi_set_named_property(resultEnv, item, "longName", StringValue(resultEnv, entry.longName));
          napi_set_named_property(resultEnv, item, "size", NumberValue(resultEnv, static_cast<double>(entry.size)));
          napi_set_named_property(resultEnv, item, "modifiedAt", NumberValue(resultEnv, entry.modifiedAt));
          napi_set_named_property(resultEnv, item, "permissions", NumberValue(resultEnv, entry.permissions));
          napi_value directory;
          napi_value symbolicLink;
          napi_get_boolean(resultEnv, entry.directory, &directory);
          napi_get_boolean(resultEnv, entry.symbolicLink, &symbolicLink);
          napi_set_named_property(resultEnv, item, "directory", directory);
          napi_set_named_property(resultEnv, item, "symbolicLink", symbolicLink);
          napi_set_element(resultEnv, entries, index, item);
        }
        napi_set_named_property(resultEnv, result, "entries", entries);
        return result;
      });
}

napi_value Transfer(napi_env env, napi_callback_info info, bool isUpload) {
  size_t argc = 4;
  napi_value args[4];
  napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
  if (argc < 3) return MakeError(env, "SSH_INVALID_OPTIONS", "Connection id and source/destination paths are required");
  const uint32_t id = ReadConnectionId(env, args[0]);
  if (id == 0) return nullptr;
  std::string source;
  std::string destination;
  if (!ReadString(env, args[1], source, true) || !ReadString(env, args[2], destination, true)) {
    napi_throw_type_error(env, nullptr, "Transfer paths must be strings");
    return nullptr;
  }
  napi_threadsafe_function progress = nullptr;
  if (argc > 3) {
    progress = CreateProgressFunction(env, args[3], isUpload ? "ssh.upload.progress" : "ssh.download.progress");
  }
  auto report = [progress](uint64_t transferred, uint64_t total) {
    if (progress == nullptr) return;
    auto* update = new ProgressUpdate{transferred, total};
    if (napi_call_threadsafe_function(progress, update, napi_tsfn_nonblocking) != napi_ok) delete update;
  };
  return QueueAsync(env, isUpload ? "ssh.upload" : "ssh.download",
      [=](AsyncJob&) {
        if (isUpload) remote_dev::ssh::upload(id, source, destination, report);
        else remote_dev::ssh::download(id, source, destination, report);
      },
      [](napi_env resultEnv, AsyncJob&) { napi_value value; napi_get_undefined(resultEnv, &value); return value; }, progress);
}

napi_value Upload(napi_env env, napi_callback_info info) { return Transfer(env, info, true); }
napi_value Download(napi_env env, napi_callback_info info) { return Transfer(env, info, false); }

napi_value Close(napi_env env, napi_callback_info info) {
  size_t argc = 1;
  napi_value args[1];
  napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
  if (argc < 1) return MakeError(env, "SSH_INVALID_OPTIONS", "Connection id is required");
  const uint32_t id = ReadConnectionId(env, args[0]);
  if (id == 0) return nullptr;
  return QueueAsync(env, "ssh.close",
      [id](AsyncJob&) { remote_dev::ssh::close(id); },
      [](napi_env resultEnv, AsyncJob&) { napi_value value; napi_get_undefined(resultEnv, &value); return value; });
}

napi_value Cancel(napi_env env, napi_callback_info info) {
  size_t argc = 1;
  napi_value args[1];
  napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
  if (argc < 1) return MakeError(env, "SSH_INVALID_OPTIONS", "Connection id is required");
  try {
    const uint32_t id = ReadConnectionId(env, args[0]);
    if (id == 0) return nullptr;
    remote_dev::ssh::cancel(id);
  } catch (const SshFailure& error) {
    return MakeError(env, error.code, error.what());
  }
  napi_value value;
  napi_get_undefined(env, &value);
  return value;
}

napi_value GenerateSshKeyPair(napi_env env, napi_callback_info) {
  return QueueAsync(env, "ssh.generateKeyPair",
      [](AsyncJob& job) { GenerateRsaSshKeyPair(job); },
      [](napi_env resultEnv, AsyncJob& job) {
        napi_value result;
        napi_value privateKey;
        napi_value publicKey;
        napi_create_object(resultEnv, &result);
        napi_create_string_utf8(resultEnv, job.privateKey.data(), job.privateKey.size(), &privateKey);
        napi_create_string_utf8(resultEnv, job.publicKey.data(), job.publicKey.size(), &publicKey);
        napi_set_named_property(resultEnv, result, "privateKey", privateKey);
        napi_set_named_property(resultEnv, result, "publicKey", publicKey);
        return result;
      });
}

napi_value Initialize(napi_env env, napi_value exports) {
  const napi_property_descriptor functions[] = {
      {"connect", nullptr, Connect, nullptr, nullptr, nullptr, napi_default, nullptr},
      {"openPty", nullptr, OpenPty, nullptr, nullptr, nullptr, napi_default, nullptr},
      {"write", nullptr, Write, nullptr, nullptr, nullptr, napi_default, nullptr},
      {"read", nullptr, Read, nullptr, nullptr, nullptr, napi_default, nullptr},
      {"resize", nullptr, Resize, nullptr, nullptr, nullptr, napi_default, nullptr},
      {"exec", nullptr, Exec, nullptr, nullptr, nullptr, napi_default, nullptr},
      {"listFiles", nullptr, ListFiles, nullptr, nullptr, nullptr, napi_default, nullptr},
      {"upload", nullptr, Upload, nullptr, nullptr, nullptr, napi_default, nullptr},
      {"download", nullptr, Download, nullptr, nullptr, nullptr, napi_default, nullptr},
      {"close", nullptr, Close, nullptr, nullptr, nullptr, napi_default, nullptr},
      {"cancel", nullptr, Cancel, nullptr, nullptr, nullptr, napi_default, nullptr},
      {"generateSshKeyPair", nullptr, GenerateSshKeyPair, nullptr, nullptr, nullptr, napi_default, nullptr},
  };
  napi_define_properties(env, exports, sizeof(functions) / sizeof(functions[0]), functions);
  return exports;
}

}  // namespace

NAPI_MODULE(sshbridge, Initialize)
