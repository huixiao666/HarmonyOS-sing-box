// AI生成
#include <string>
#include <cstdio>
#include <cstdlib>
#include <cerrno>
#include <sstream>
#include <vector>
#include <fcntl.h>
#include <unistd.h>
#include <poll.h>
#include <dirent.h>
#include <cstring>
#include <algorithm>
#include <mutex>
#include <sys/socket.h>
#include <network/netmanager/net_connection.h>
#include "napi/native_api.h"

// 由 libsbbridge.a（Go 编译的 sing-box + 桥接层）导出
static std::mutex g_networkMutex;
static NetConn_NetHandle g_defaultNet = {};
static bool g_hasDefaultNet = false;

extern "C" int ohos_capture_default_net(void)
{
    NetConn_NetHandle network{};
    const int rc = OH_NetConn_GetDefaultNet(&network);
    if (rc == 0) {
        std::lock_guard<std::mutex> guard(g_networkMutex);
        g_defaultNet = network;
        g_hasDefaultNet = true;
    }
    return rc;
}
extern "C" int ohos_default_net_id()
{
    std::lock_guard<std::mutex> guard(g_networkMutex);
    return g_hasDefaultNet ? g_defaultNet.netId : -1;
}
extern "C" int ohos_bind_socket(int fd)
{
    NetConn_NetHandle network{};
    {
        std::lock_guard<std::mutex> guard(g_networkMutex);
        if (!g_hasDefaultNet) return -1;
        network = g_defaultNet;
    }
    return OH_NetConn_BindSocket(fd, &network);
}

// 重新抓「物理网络」：枚举所有网络，跳过 VPN 接口，优先 rmnet/wlan/eth。
// 起因：VPN 启动时抓的 NetHandle 在切网（Wi‑Fi ↔ 蜂窝）后会失效，
// 之后绑到这个句柄的出站 socket 会静默超时（日志只有 context deadline exceeded）。
extern "C" int ohos_capture_physical_net(char* outName, int outLen)
{
    NetConn_NetHandleList list = {};
    int rc = OH_NetConn_GetAllNets(&list);
    if (rc == 0) {
        for (int i = 0; i < list.netHandleListSize; i++) {
            NetConn_ConnectionProperties props = {};
            if (OH_NetConn_GetConnectionProperties(&list.netHandles[i], &props) != 0) {
                continue;
            }
            const char* name = props.ifaceName;
            if (name == nullptr || name[0] == 0) {
                continue;
            }
            if (strstr(name, "vpn") != nullptr) {
                continue;
            }
            bool usable = strncmp(name, "rmnet", 5) == 0 || strncmp(name, "wlan", 4) == 0 ||
                          strncmp(name, "eth", 3) == 0 || strncmp(name, "en", 2) == 0;
            if (!usable) {
                continue;
            }
            {
                std::lock_guard<std::mutex> guard(g_networkMutex);
                g_defaultNet = list.netHandles[i];
                g_hasDefaultNet = true;
            }
            if (outName != nullptr && outLen > 0) {
                snprintf(outName, outLen, "%s#%d", name, list.netHandles[i].netId);
            }
            return 0;
        }
    }
    // 回退：枚举没找到可用的物理口时再看系统默认网。但 VPN 开启后 GetDefaultNet 返回的正是
    // VPN 的句柄（vpn-tun）；把它缓存成「绑定的出站网络」会让内核出站被绑回 tun → 自环/超时。
    // 旧实现不校验就写入并返回 0（名为 default#），5 秒一次的定时器日志也看不出失败。
    // 现在只接受确实是物理网（有接口名、不是隧道、承载类型不含 VPN）的候选。
    NetConn_NetHandle network{};
    rc = OH_NetConn_GetDefaultNet(&network);
    if (rc != 0) {
        if (outName != nullptr && outLen > 0) {
            snprintf(outName, outLen, "error#%d", rc);
        }
        return rc;
    }
    NetConn_ConnectionProperties fbProps = {};
    if (OH_NetConn_GetConnectionProperties(&network, &fbProps) != 0) {
        if (outName != nullptr && outLen > 0) {
            snprintf(outName, outLen, "rejected#%d:no-props", network.netId);
        }
        return -1;
    }
    const char* fbName = fbProps.ifaceName;
    bool physical = fbName != nullptr && fbName[0] != 0 &&
        strstr(fbName, "vpn") == nullptr && strncmp(fbName, "tun", 3) != 0 &&
        strncmp(fbName, "tailscale", 9) != 0;
    if (physical) {
        NetConn_NetCapabilities fbCaps = {};
        if (OH_NetConn_GetNetCapabilities(&network, &fbCaps) == 0) {
            const int n = std::min(fbCaps.bearerTypesSize, NETCONN_MAX_BEARER_TYPE_SIZE);
            for (int i = 0; i < n; i++) {
                if (fbCaps.bearerTypes[i] == NETCONN_BEARER_VPN) {
                    physical = false;
                }
            }
        }
    }
    if (!physical) {
        // 保留上一次有效的物理句柄（若曾抓到过）；没有就返回失败，由调用方保持现状。
        if (outName != nullptr && outLen > 0) {
            snprintf(outName, outLen, "rejected#%d:%s", network.netId, fbName != nullptr ? fbName : "?");
        }
        return -1;
    }
    {
        std::lock_guard<std::mutex> guard(g_networkMutex);
        g_defaultNet = network;
        g_hasDefaultNet = true;
    }
    if (outName != nullptr && outLen > 0) {
        snprintf(outName, outLen, "default#%d:%s", network.netId, fbName);
    }
    return 0;
}
extern "C" char* SBStart(char* configJSON);
extern "C" char* SBStop();
extern "C" int SBIsRunning();
extern "C" int SBState();
extern "C" char* SBLastLog();
extern "C" char* SBLastError();
extern "C" void SBSetLogDir(char* dir);
extern "C" char* SBReadLog();
extern "C" char* SBStats();
extern "C" char* SBVersion();
// WARP：注册 / 端点探测，均为「启动 + 轮询」的异步接口
extern "C" char* SBWarpGenerateMasque();
extern "C" char* SBWarpPoll();
extern "C" char* SBWarpReset();
extern "C" void GoFree(void* p);

#ifndef NM_MODNAME
#define NM_MODNAME "entry"
#endif

extern "C" char* SBTailscaleRemoteStart(char*, char*, char*);
extern "C" void SBTailscaleRemoteStop();
napi_value TailscaleRequest(napi_env env, napi_callback_info info);

namespace {

std::string TakeString(char* p)
{
    if (p == nullptr) {
        return std::string();
    }
    std::string out(p);
    GoFree(p);
    return out;
}

napi_value MakeString(napi_env env, const std::string& text)
{
    napi_value result = nullptr;
    // 显式传长度：Go 返回的错误串里若含内嵌 NUL/非法 UTF-8，NAPI_AUTO_LENGTH 会失败；
    // 创建失败时回退空串，绝不能把 nullptr 当成 JS 字符串返回（会让调用方崩溃）。
    if (napi_create_string_utf8(env, text.c_str(), text.size(), &result) != napi_ok || result == nullptr) {
        napi_create_string_utf8(env, "", 0, &result);
    }
    return result;
}

napi_value TailscaleRemoteStart(napi_env env, napi_callback_info info)
{
    size_t argc = 3;
    napi_value argv[3]{};
    napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
    if (argc != 3) return MakeString(env, "Expected directory, server URL and secret");
    std::string args[3];
    for (size_t i = 0; i < 3; ++i) {
        size_t len = 0;
        if (napi_get_value_string_utf8(env, argv[i], nullptr, 0, &len) != napi_ok || len > 8192)
            return MakeString(env, "Invalid remote target");
        args[i].resize(len + 1);
        napi_get_value_string_utf8(env, argv[i], &args[i][0], len + 1, &len);
        args[i].resize(len);
    }
    return MakeString(env, TakeString(SBTailscaleRemoteStart(&args[0][0], &args[1][0], &args[2][0])));
}
napi_value TailscaleRemoteStop(napi_env env, napi_callback_info)
{
    SBTailscaleRemoteStop();
    return MakeString(env, "");
}

napi_value SbStart(napi_env env, napi_callback_info info)
{
    size_t argc = 1;
    napi_value argv[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
    if (argc < 1 || argv[0] == nullptr) {
        return MakeString(env, "missing config");
    }

    size_t len = 0;
    if (napi_get_value_string_utf8(env, argv[0], nullptr, 0, &len) != napi_ok) {
        return MakeString(env, "invalid config");
    }
    std::string config(len + 1, '\0');
    if (napi_get_value_string_utf8(env, argv[0], &config[0], len + 1, &len) != napi_ok) {
        return MakeString(env, "invalid config");
    }
    config.resize(len);

    std::string err = TakeString(SBStart(const_cast<char*>(config.c_str())));
    return MakeString(env, err.empty() ? "ok" : err);
}

napi_value SbStop(napi_env env, napi_callback_info info)
{
    (void)info;
    std::string err = TakeString(SBStop());
    return MakeString(env, err.empty() ? "ok" : err);
}

napi_value SbState(napi_env env, napi_callback_info info)
{
    (void)info;
    napi_value result = nullptr;
    napi_create_int32(env, SBState(), &result);
    return result;
}

napi_value SbIsRunning(napi_env env, napi_callback_info info)
{
    (void)info;
    napi_value result = nullptr;
    napi_create_int32(env, SBIsRunning(), &result);
    return result;
}

napi_value SbLastLog(napi_env env, napi_callback_info info)
{
    (void)info;
    return MakeString(env, TakeString(SBLastLog()));
}

napi_value SbLastError(napi_env env, napi_callback_info info)
{
    (void)info;
    return MakeString(env, TakeString(SBLastError()));
}

napi_value SbSetLogDir(napi_env env, napi_callback_info info)
{
    size_t argc = 1;
    napi_value argv[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
    if (argc < 1 || argv[0] == nullptr) {
        return MakeString(env, "missing log dir");
    }
    size_t len = 0;
    if (napi_get_value_string_utf8(env, argv[0], nullptr, 0, &len) != napi_ok) {
        return MakeString(env, "invalid log dir");
    }
    std::string dir(len + 1, '\0');
    napi_get_value_string_utf8(env, argv[0], &dir[0], len + 1, &len);
    dir.resize(len);
    SBSetLogDir(const_cast<char*>(dir.c_str()));
    return MakeString(env, "ok");
}

napi_value SbReadLog(napi_env env, napi_callback_info info)
{
    (void)info;
    return MakeString(env, TakeString(SBReadLog()));
}

napi_value SbProbeTun(napi_env env, napi_callback_info info)
{
    size_t argc = 1;
    napi_value argv[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
    if (argc < 1 || argv[0] == nullptr) {
        return MakeString(env, "missing fd");
    }
    int32_t fd = -1;
    napi_get_value_int32(env, argv[0], &fd);
    if (fd < 0) {
        return MakeString(env, "invalid fd");
    }

    std::string out;
    char buf[256];

    errno = 0;
    int flags = fcntl(fd, F_GETFL);
    snprintf(buf, sizeof(buf), "fd=%d F_GETFL=%d errno=%d; ", fd, flags, errno);
    out += buf;

    struct pollfd pfd;
    pfd.fd = fd;
    pfd.events = POLLIN;
    pfd.revents = 0;
    errno = 0;
    int pr = poll(&pfd, 1, 1500);
    snprintf(buf, sizeof(buf), "poll=%d revents=%d errno=%d; ", pr, pfd.revents, errno);
    out += buf;

    if (pr > 0 && (pfd.revents & POLLIN) != 0) {
        unsigned char pkt[2048];
        errno = 0;
        ssize_t n = read(fd, pkt, sizeof(pkt));
        snprintf(buf, sizeof(buf), "read=%zd errno=%d", n, errno);
        out += buf;
        if (n > 0) {
            snprintf(buf, sizeof(buf), " ver=%d", (pkt[0] >> 4) & 0x0F);
            out += buf;
        }
    } else {
        out += "no readable data";
    }
    return MakeString(env, out);
}

napi_value SbCaptureNet(napi_env env, napi_callback_info info)
{
    (void)info;
    int rc = ohos_capture_default_net();
    napi_value result = nullptr;
    napi_create_int32(env, rc, &result);
    return result;
}

napi_value SbBindSocket(napi_env env, napi_callback_info info)
{
    size_t argc = 1;
    napi_value argv[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
    if (argc < 1 || argv[0] == nullptr) {
        return MakeString(env, "missing fd");
    }
    int32_t fd = -1;
    napi_get_value_int32(env, argv[0], &fd);
    int rc = ohos_bind_socket(fd);
    napi_value result = nullptr;
    napi_create_int32(env, rc, &result);
    return result;
}

napi_value SbStats(napi_env env, napi_callback_info info)
{
    (void)info;
    return MakeString(env, TakeString(SBStats()));
}

napi_value SbVersion(napi_env env, napi_callback_info info)
{
    (void)info;
    return MakeString(env, TakeString(SBVersion()));
}

// ---------------- WARP ----------------

napi_value SbWarpGenerateMasque(napi_env env, napi_callback_info info)
{
    (void)info;
    return MakeString(env, TakeString(SBWarpGenerateMasque()));
}

napi_value SbWarpPoll(napi_env env, napi_callback_info info)
{
    (void)info;
    return MakeString(env, TakeString(SBWarpPoll()));
}

napi_value SbWarpReset(napi_env env, napi_callback_info info)
{
    (void)info;
    return MakeString(env, TakeString(SBWarpReset()));
}

// 读取当前进程 netns 中已建立的代理服务器连接（受保护、绕过 TUN 的隧道 socket）
static std::string ReadTunnelsJson()
{
    std::string out = "[";
    bool first = true;
    FILE* fp = fopen("/proc/self/net/tcp", "r");
    if (fp == nullptr) {
        return "[\"E\"]";
    }
    char buf[2048];
    bool header = true;
    int lineCount = 0;
    while (fgets(buf, sizeof(buf), fp) != nullptr) {
        lineCount++;
        if (header) {
            header = false;
            continue;
        }
        std::istringstream iss(buf);
        std::vector<std::string> tok;
        std::string t;
        while (iss >> t) {
            tok.push_back(t);
        }
        if (tok.size() < 4 || tok[3] != "01") {
            continue;
        }
        const std::string& remote = tok[2];
        size_t pos = remote.rfind(':');
        if (pos == std::string::npos) {
            continue;
        }
        const std::string iphex = remote.substr(0, pos);
        if (iphex.size() != 8) {
            continue;
        }
        int port = static_cast<int>(strtol(remote.substr(pos + 1).c_str(), nullptr, 16));
        if (port != 2096 && port != 2083 && port != 2087 && port != 8443) {
            continue;
        }
        int b0 = static_cast<int>(strtol(iphex.substr(6, 2).c_str(), nullptr, 16));
        int b1 = static_cast<int>(strtol(iphex.substr(4, 2).c_str(), nullptr, 16));
        int b2 = static_cast<int>(strtol(iphex.substr(2, 2).c_str(), nullptr, 16));
        int b3 = static_cast<int>(strtol(iphex.substr(0, 2).c_str(), nullptr, 16));
        char one[64];
        snprintf(one, sizeof(one), "%d.%d.%d.%d:%d", b0, b1, b2, b3, port);
        std::string item(one);
        if (out.find("\"" + item + "\"") != std::string::npos) {
            continue;
        }
        if (!first) {
            out += ",";
        }
        first = false;
        out += "\"";
        out += item;
        out += "\"";
    }
    fclose(fp);
    if (lineCount <= 1) {
        return "[\"Z\"]";
    }
    out += "]";
    return out;
}

napi_value SbTunnels(napi_env env, napi_callback_info info)
{
    (void)info;
    return MakeString(env, ReadTunnelsJson());
}

// ---------------- 内存详情：读 /proc 汇总 ----------------
#ifndef NM_MODNAME
#define NM_MODNAME "entry"
#endif

namespace {

std::string ReadSmallFile(const std::string& path, size_t maxLen)
{
    int fd = open(path.c_str(), O_RDONLY | O_CLOEXEC);
    if (fd < 0) {
        return std::string();
    }
    std::vector<char> buf(maxLen + 1, 0);
    ssize_t n = read(fd, buf.data(), maxLen);
    close(fd);
    if (n <= 0) {
        return std::string();
    }
    buf[n] = 0;
    return std::string(buf.data(), static_cast<size_t>(n));
}

// 从 "Key:    1234 kB" 里取数值
long ParseKbField(const std::string& text, const char* key)
{
    size_t pos = text.find(key);
    if (pos == std::string::npos) {
        return -1;
    }
    pos += strlen(key);
    while (pos < text.size() && (text[pos] == ' ' || text[pos] == '\t')) {
        pos++;
    }
    return strtol(text.c_str() + pos, nullptr, 10);
}

bool IsAllDigits(const char* s)
{
    if (s == nullptr || *s == 0) {
        return false;
    }
    for (const char* p = s; *p != 0; p++) {
        if (*p < '0' || *p > '9') {
            return false;
        }
    }
    return true;
}

struct ProcMem {
    long rssKb;
    int pid;
    std::string name;
};

} // namespace

// 返回 TSV：先是内存汇总，再是进程 RSS 排行
// total/free/avail/cached/swapTotal/swapFree/zram 单位 kB
// proc\t<rssKB>\t<pid>\t<name>
napi_value SbMemTop(napi_env env, napi_callback_info info)
{
    (void)info;
    std::string meminfo = ReadSmallFile("/proc/meminfo", 8192);
    std::ostringstream out;
    out << "total\t" << ParseKbField(meminfo, "MemTotal:") << "\n";
    out << "free\t" << ParseKbField(meminfo, "MemFree:") << "\n";
    out << "avail\t" << ParseKbField(meminfo, "MemAvailable:") << "\n";
    out << "cached\t" << ParseKbField(meminfo, "Cached:") << "\n";
    out << "reclaim\t" << ParseKbField(meminfo, "SReclaimable:") << "\n";
    out << "swapTotal\t" << ParseKbField(meminfo, "SwapTotal:") << "\n";
    out << "swapFree\t" << ParseKbField(meminfo, "SwapFree:") << "\n";
    out << "zram\t" << ParseKbField(meminfo, "ZramUsed:") << "\n";

    std::vector<ProcMem> procs;
    int scanned = 0;
    int readable = 0;
    DIR* dir = opendir("/proc");
    if (dir != nullptr) {
        struct dirent* entry = nullptr;
        while ((entry = readdir(dir)) != nullptr) {
            if (!IsAllDigits(entry->d_name)) {
                continue;
            }
            int pid = atoi(entry->d_name);
            scanned++;
            std::string base = std::string("/proc/") + entry->d_name;
            std::string status = ReadSmallFile(base + "/status", 4096);
            long rss = ParseKbField(status, "VmRSS:");
            if (rss <= 0) {
                rss = 0;
                // 退路：statm 第二列是驻留页数
                std::string statm = ReadSmallFile(base + "/statm", 256);
                if (!statm.empty()) {
                    std::istringstream ss(statm);
                    long size = 0;
                    long resident = 0;
                    if ((ss >> size >> resident) && resident > 0) {
                        rss = resident * 4; // 4 KB / page
                    }
                }
            }
            if (rss <= 0) {
                continue;
            }
            std::string name;
            std::string cmdline = ReadSmallFile(base + "/cmdline", 256);
            size_t nul = cmdline.find('\0');
            if (!cmdline.empty()) {
                name = cmdline.substr(0, nul);
            }
            if (name.empty()) {
                size_t pos = status.find("Name:");
                if (pos != std::string::npos) {
                    size_t start = pos + 5;
                    while (start < status.size() && (status[start] == ' ' || status[start] == '\t')) {
                        start++;
                    }
                    size_t end = status.find('\n', start);
                    name = status.substr(start, end - start);
                }
            }
            if (name.empty()) {
                name = "pid " + std::to_string(pid);
            }
            readable++;
            procs.push_back(ProcMem{rss, pid, name});
        }
        closedir(dir);
    }

    out << "scanned\t" << scanned << "\n";
    out << "readable\t" << readable << "\n";
    std::sort(procs.begin(), procs.end(), [](const ProcMem& a, const ProcMem& b) {
        return a.rssKb > b.rssKb;
    });
    size_t limit = procs.size() < 25 ? procs.size() : 25;
    for (size_t i = 0; i < limit; i++) {
        out << "proc\t" << procs[i].rssKb << "\t" << procs[i].pid << "\t" << procs[i].name << "\n";
    }
    return MakeString(env, out.str());
}

napi_value SbRecaptureNet(napi_env env, napi_callback_info info)
{
    (void)info;
    char buf[128] = {0};
    int rc = ohos_capture_physical_net(buf, sizeof(buf));
    std::string out = std::to_string(rc) + " " + std::string(buf);
    return MakeString(env, out);
}

napi_value Init(napi_env env, napi_value exports)
{
    napi_property_descriptor desc[] = {
        {"tailscaleRemoteStart", nullptr, TailscaleRemoteStart, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"tailscaleRemoteStop", nullptr, TailscaleRemoteStop, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"tailscaleRequest", nullptr, TailscaleRequest, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"sbStart", nullptr, SbStart, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"sbStop", nullptr, SbStop, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"sbIsRunning", nullptr, SbIsRunning, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"sbState", nullptr, SbState, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"sbLastLog", nullptr, SbLastLog, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"sbLastError", nullptr, SbLastError, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"sbSetLogDir", nullptr, SbSetLogDir, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"sbReadLog", nullptr, SbReadLog, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"sbStats", nullptr, SbStats, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"sbVersion", nullptr, SbVersion, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"sbTunnels", nullptr, SbTunnels, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"sbProbeTun", nullptr, SbProbeTun, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"sbCaptureNet", nullptr, SbCaptureNet, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"sbRecaptureNet", nullptr, SbRecaptureNet, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"sbBindSocket", nullptr, SbBindSocket, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"sbMemTop", nullptr, SbMemTop, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"sbWarpGenerateMasque", nullptr, SbWarpGenerateMasque, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"sbWarpPoll", nullptr, SbWarpPoll, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"sbWarpReset", nullptr, SbWarpReset, nullptr, nullptr, nullptr, napi_default, nullptr},
    };
    napi_define_properties(env, exports, sizeof(desc) / sizeof(desc[0]), desc);
    return exports;
}

napi_module g_module = {
    .nm_version = 1,
    .nm_flags = 0,
    .nm_filename = nullptr,
    .nm_register_func = Init,
    .nm_modname = NM_MODNAME,
    .nm_priv = nullptr,
    .reserved = {0},
};

} // namespace

extern "C" __attribute__((constructor)) void RegisterEntryModule(void)
{
    napi_module_register(&g_module);
}
