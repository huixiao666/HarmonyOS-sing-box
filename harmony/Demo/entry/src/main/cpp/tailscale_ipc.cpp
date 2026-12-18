#include "napi/native_api.h"
#include <cerrno>
#include <cstddef>
#include <cstring>
#include <memory>
#include <string>
#include <sys/socket.h>
#include <sys/time.h>
#include <sys/un.h>
#include <unistd.h>

namespace {
struct Request {
    napi_async_work work = nullptr;
    napi_deferred deferred = nullptr;
    std::string path;
    std::string body;
    std::string response;
    std::string error;
};
class Socket {
public:
    explicit Socket(int fd) : fd_(fd) {}
    ~Socket() { if (fd_ >= 0) close(fd_); }
    Socket(const Socket&) = delete;
    Socket& operator=(const Socket&) = delete;
    int get() const { return fd_; }
private:
    int fd_;
};
bool ReadString(napi_env env, napi_value value, std::string& out)
{
    size_t size = 0;
    if (napi_get_value_string_utf8(env, value, nullptr, 0, &size) != napi_ok || size > 256 * 1024) return false;
    out.resize(size + 1);
    if (napi_get_value_string_utf8(env, value, &out[0], out.size(), &size) != napi_ok) return false;
    out.resize(size);
    if (out.find('\0') != std::string::npos) return false;
    return true;
}
void Execute(napi_env, void* data)
{
    auto& req = *static_cast<Request*>(data);
    sockaddr_un address{};
    address.sun_family = AF_UNIX;
    if (req.path.empty()) { req.error = "Tailscale socket path is empty"; return; }
    if (req.path.size() >= sizeof(address.sun_path)) { req.error = "Tailscale socket path is too long"; return; }
    std::memcpy(address.sun_path, req.path.c_str(), req.path.size() + 1);
    Socket socketFd(socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0));
    if (socketFd.get() < 0) { req.error = "Cannot create Tailscale socket"; return; }
    timeval timeout{12, 0};
    setsockopt(socketFd.get(), SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof(timeout));
    setsockopt(socketFd.get(), SOL_SOCKET, SO_SNDTIMEO, &timeout, sizeof(timeout));
    const size_t addressLength = offsetof(sockaddr_un, sun_path) + req.path.size() + 1;
    if (connect(socketFd.get(), reinterpret_cast<sockaddr*>(&address), static_cast<socklen_t>(addressLength)) != 0) {
        req.error = "Cannot connect to the running Tailscale service"; return;
    }
    req.body += '\n';
    size_t sent = 0;
    while (sent < req.body.size()) {
        const auto count = send(socketFd.get(), req.body.data() + sent, req.body.size() - sent, MSG_NOSIGNAL);
        if (count < 0 && errno == EINTR) continue;
        if (count <= 0) { req.error = "Cannot send Tailscale request"; return; }
        sent += static_cast<size_t>(count);
    }
    char buffer[8192];
    constexpr size_t kMaxResponse = 4 * 1024 * 1024;
    while (req.response.size() <= kMaxResponse) {
        const auto count = recv(socketFd.get(), buffer, sizeof(buffer), 0);
        if (count < 0 && errno == EINTR) continue;
        if (count <= 0) { req.error = "Tailscale service interrupted the response"; return; }
        req.response.append(buffer, static_cast<size_t>(count));
        const auto newline = req.response.find('\n');
        if (newline != std::string::npos) {
            if (newline + 1 > kMaxResponse) { req.error = "Tailscale response exceeds 4 MB"; return; }
            return;
        }
        if (req.response.size() > kMaxResponse) break;
    }
    req.error = "Tailscale response exceeds 4 MB";
}
void Complete(napi_env env, napi_status status, void* data)
{
    std::unique_ptr<Request> req(static_cast<Request*>(data));
    napi_value value = nullptr;
    if (status != napi_ok && req->error.empty()) req->error = "Tailscale request cancelled";
    if (req->error.empty() &&
        napi_create_string_utf8(env, req->response.c_str(), req->response.size(), &value) != napi_ok) {
        req->error = "Cannot encode Tailscale response";
    }
    if (req->error.empty()) {
        napi_resolve_deferred(env, req->deferred, value);
    } else {
        napi_value message = nullptr;
        if (napi_create_string_utf8(env, req->error.c_str(), NAPI_AUTO_LENGTH, &message) != napi_ok ||
            napi_create_error(env, nullptr, message, &value) != napi_ok) {
            napi_get_undefined(env, &value);
        }
        napi_reject_deferred(env, req->deferred, value);
    }
    napi_delete_async_work(env, req->work);
}

// reject 一个已创建的 deferred（同时抛同步异常，调用方仍能拿到 throw）。
// 注意：deferred 一旦被 reject 就归 NAPI 所有，不能再传给 napi_delete_async_work 之外的地方。
void RejectDeferred(napi_env env, napi_deferred deferred, const char* message)
{
    napi_value text = nullptr;
    napi_value error = nullptr;
    napi_create_string_utf8(env, message, NAPI_AUTO_LENGTH, &text);
    if (napi_create_error(env, nullptr, text, &error) == napi_ok) {
        napi_reject_deferred(env, deferred, error);
    }
    napi_throw_error(env, nullptr, message);
}
}

napi_value TailscaleRequest(napi_env env, napi_callback_info info)
{
    auto req = std::make_unique<Request>();
    size_t argc = 2;
    napi_value argv[2]{};
    if (napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr) != napi_ok) {
        napi_throw_error(env, nullptr, "Cannot read Tailscale request arguments"); return nullptr;
    }
    if (argc != 2 || !ReadString(env, argv[0], req->path) || !ReadString(env, argv[1], req->body)) {
        napi_throw_type_error(env, nullptr, "Expected socket path and JSON request"); return nullptr;
    }
    napi_value promise = nullptr;
    if (napi_create_promise(env, &req->deferred, &promise) != napi_ok) {
        napi_throw_error(env, nullptr, "Cannot create Tailscale request promise"); return nullptr;
    }
    napi_value name = nullptr;
    napi_create_string_utf8(env, "TailscaleRequest", NAPI_AUTO_LENGTH, &name);
    if (napi_create_async_work(env, nullptr, name, Execute, Complete, req.get(), &req->work) != napi_ok) {
        // promise 已经建好了：直接抛异常返回会让它永远不 settle，
        // ArkTS 侧的 await 永久挂起（表现为「Tailscale 状态一直转圈，没有任何报错」）。
        // 先把 deferred reject 掉，再抛同步异常。
        RejectDeferred(env, req->deferred, "Cannot create Tailscale request");
        return nullptr;
    }
    if (napi_queue_async_work(env, req->work) != napi_ok) {
        napi_delete_async_work(env, req->work);
        RejectDeferred(env, req->deferred, "Cannot schedule Tailscale request");
        return nullptr;
    }
    req.release();
    return promise;
}
