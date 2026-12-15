#include "napi/native_api.h"
#include <cerrno>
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
    return true;
}
void Execute(napi_env, void* data)
{
    auto& req = *static_cast<Request*>(data);
    sockaddr_un address{};
    address.sun_family = AF_UNIX;
    if (req.path.size() >= sizeof(address.sun_path)) { req.error = "Tailscale socket path is too long"; return; }
    std::memcpy(address.sun_path, req.path.c_str(), req.path.size() + 1);
    Socket socketFd(socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0));
    if (socketFd.get() < 0) { req.error = "Cannot create Tailscale socket"; return; }
    timeval timeout{12, 0};
    setsockopt(socketFd.get(), SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof(timeout));
    setsockopt(socketFd.get(), SOL_SOCKET, SO_SNDTIMEO, &timeout, sizeof(timeout));
    if (connect(socketFd.get(), reinterpret_cast<sockaddr*>(&address), sizeof(address)) != 0) {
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
    while (req.response.size() < 4 * 1024 * 1024) {
        const auto count = recv(socketFd.get(), buffer, sizeof(buffer), 0);
        if (count < 0 && errno == EINTR) continue;
        if (count <= 0) { req.error = "Tailscale service interrupted the response"; return; }
        req.response.append(buffer, static_cast<size_t>(count));
        if (req.response.find('\n') != std::string::npos) return;
    }
    req.error = "Tailscale response exceeds 4 MB";
}
void Complete(napi_env env, napi_status status, void* data)
{
    std::unique_ptr<Request> req(static_cast<Request*>(data));
    napi_value value = nullptr;
    if (status != napi_ok && req->error.empty()) req->error = "Tailscale request cancelled";
    if (req->error.empty()) {
        napi_create_string_utf8(env, req->response.c_str(), req->response.size(), &value);
        napi_resolve_deferred(env, req->deferred, value);
    } else {
        napi_value message = nullptr;
        napi_create_string_utf8(env, req->error.c_str(), NAPI_AUTO_LENGTH, &message);
        napi_create_error(env, nullptr, message, &value);
        napi_reject_deferred(env, req->deferred, value);
    }
    napi_delete_async_work(env, req->work);
}
}

napi_value TailscaleRequest(napi_env env, napi_callback_info info)
{
    auto req = std::make_unique<Request>();
    size_t argc = 2;
    napi_value argv[2]{};
    napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
    if (argc != 2 || !ReadString(env, argv[0], req->path) || !ReadString(env, argv[1], req->body)) {
        napi_throw_type_error(env, nullptr, "Expected socket path and JSON request"); return nullptr;
    }
    napi_value promise = nullptr;
    napi_create_promise(env, &req->deferred, &promise);
    napi_value name = nullptr;
    napi_create_string_utf8(env, "TailscaleRequest", NAPI_AUTO_LENGTH, &name);
    if (napi_create_async_work(env, nullptr, name, Execute, Complete, req.get(), &req->work) != napi_ok) {
        napi_throw_error(env, nullptr, "Cannot create Tailscale request"); return nullptr;
    }
    if (napi_queue_async_work(env, req->work) != napi_ok) {
        napi_delete_async_work(env, req->work);
        napi_throw_error(env, nullptr, "Cannot schedule Tailscale request"); return nullptr;
    }
    req.release();
    return promise;
}
