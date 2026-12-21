#include <algorithm>
#include <cstdlib>
#include <cerrno>
#include <cstdio>
#include <sys/ioctl.h>
#include <sys/socket.h>
#include <unistd.h>
#include <vector>
#include <cstring>
#include <iomanip>
#include <memory>
#include <net/if.h>
#include <network/netmanager/net_connection.h>
#include <sstream>
#include <string>

extern "C" int ohos_capture_physical_net(char*, int);
extern "C" int ohos_default_net_id();

namespace {
std::string JsonString(const std::string& value)
{
    std::string out = "\"";
    for (unsigned char c : value) {
        switch (c) {
            case '"': out += "\\\""; break;
            case '\\': out += "\\\\"; break;
            case '\b': out += "\\b"; break;
            case '\f': out += "\\f"; break;
            case '\n': out += "\\n"; break;
            case '\r': out += "\\r"; break;
            case '\t': out += "\\t"; break;
            default:
                if (c < 0x20) {
                    char escaped[7];
                    std::snprintf(escaped, sizeof(escaped), "\\u%04x", c);
                    out += escaped;
                } else {
                    out += static_cast<char>(c);
                }
                break;
        }
    }
    out += '"';
    return out;
}
bool IsTunnel(const std::string& name)
{
    return name.rfind("vpn", 0) == 0 || name.rfind("tun", 0) == 0 || name.rfind("tailscale", 0) == 0;
}
unsigned InterfaceIndex(const std::string& name)
{
    auto index = if_nametoindex(name.c_str());
    if (index != 0) return index;
    const int fd = socket(AF_INET, SOCK_DGRAM | SOCK_CLOEXEC, 0);
    if (fd < 0) return 0;
    ifreq request{};
    strncpy(request.ifr_name, name.c_str(), IFNAMSIZ - 1);
    const int rc = ioctl(fd, SIOCGIFINDEX, &request);
    close(fd);
    return rc == 0 ? static_cast<unsigned>(request.ifr_ifindex) : 0;
}
void Addresses(std::ostream& out, const NetConn_NetAddr* addresses, int count, bool prefixes)
{
    out << '[';
    for (int i = 0; i < count; ++i) {
        if (i) out << ',';
        std::string value(addresses[i].address, strnlen(addresses[i].address, NETCONN_MAX_STR_LEN));
        if (prefixes) value += "/" + std::to_string(addresses[i].prefixlen);
        out << JsonString(value);
    }
    out << ']';
}
}

// Caller releases this libc allocation with free(). No C++ exceptions cross the C ABI.
extern "C" char* ohos_network_snapshot()
{
    try {
        // 刷新「绑出站用的物理网句柄」缓存（给 ohos_bind_socket 用）；快照里的 Default 标记另算。
        ohos_capture_physical_net(nullptr, 0);
        auto nets = std::make_unique<NetConn_NetHandleList>();
        const int rc = OH_NetConn_GetAllNets(nets.get());
        if (rc != 0) return strdup(("{\"Error\":" + JsonString("GetAllNets: " + std::to_string(rc)) + "}").c_str());
        std::vector<NetConn_NetHandle> handles;
        for (int i = 0; i < std::clamp(nets->netHandleListSize, 0, NETCONN_MAX_NET_SIZE); ++i) handles.push_back(nets->netHandles[i]);
        auto append = [&](NetConn_NetHandle handle) {
            if (std::none_of(handles.begin(), handles.end(), [&](const auto& item) { return item.netId == handle.netId; })) handles.push_back(handle);
        };
        // 旧实现把缓存里的「物理网句柄」netId 当作 Default 标记：多活网络时系统默认网 A 与物理缓存 B
        // 不一致，Go 侧 platformInterfaceMonitor 会把 B 当成默认接口回调给 sing-box（选错出站网卡）。
        // 这里 Default 一律以系统当前默认网（OH_NetConn_GetDefaultNet）为准。
        int defaultId = -1;
        NetConn_NetHandle currentDefault{};
        if (OH_NetConn_GetDefaultNet(&currentDefault) == 0) {
            defaultId = currentDefault.netId;
            append(currentDefault);
        }
        int missingProps = 0, missingName = 0, missingIndex = 0, missingBearer = 0;
        std::ostringstream out;
        out << "{\"Interfaces\":[";
        bool first = true;
        const int count = static_cast<int>(handles.size());
        for (int i = 0; i < count; ++i) {
            auto props = std::make_unique<NetConn_ConnectionProperties>();
            if (OH_NetConn_GetConnectionProperties(&handles[i], props.get()) != 0) { ++missingProps; continue; }
            const std::string name(props->ifaceName, strnlen(props->ifaceName, NETCONN_MAX_STR_LEN));
            if (name.empty() || IsTunnel(name)) { ++missingName; continue; }
            const auto index = InterfaceIndex(name);
            if (index == 0) { ++missingIndex; continue; }
            NetConn_NetCapabilities caps{};
            int bearer = -1;
            // 能力查询失败/为空时旧实现输出 Bearer:-1，Go 侧把非 0/1 一律当以太网且不计费：
            // 蜂窝口被误判成「廉价以太网」，会影响默认接口排序/计费判断。这里直接跳过并计数，
            // 下次刷新再试（与 missingProps 的处理一致）。
            if (OH_NetConn_GetNetCapabilities(&handles[i], &caps) != 0 || caps.bearerTypesSize <= 0) {
                ++missingBearer;
                continue;
            }
            {
                bool vpn = false;
                for (int j = 0; j < std::clamp(caps.bearerTypesSize, 0, NETCONN_MAX_BEARER_TYPE_SIZE); ++j) {
                    if (caps.bearerTypes[j] == NETCONN_BEARER_VPN) vpn = true;
                }
                if (vpn) continue;
                bearer = caps.bearerTypes[0];
            }
            if (!first) out << ',';
            first = false;
            out << "{\"Name\":" << JsonString(name) << ",\"Index\":" << index
                << ",\"MTU\":" << props->mtu << ",\"Default\":"
                << (handles[i].netId == defaultId ? "true" : "false")
                << ",\"Bearer\":" << bearer << ",\"Addresses\":";
            Addresses(out, props->netAddrList, std::clamp(props->netAddrListSize, 0, NETCONN_MAX_ADDR_SIZE), true);
            out << ",\"DNS\":";
            Addresses(out, props->dnsList, std::clamp(props->dnsListSize, 0, NETCONN_MAX_ADDR_SIZE), false);
            out << '}';
        }
        if (first) {
            // 没有任何可用接口时给出可诊断的错误（无论系统当前是否有默认网）。
            const std::string error = "No physical interface from OHOS: handles=" + std::to_string(count) + ", properties=" + std::to_string(missingProps) + ", names=" + std::to_string(missingName) + ", indexes=" + std::to_string(missingIndex) + ", bearers=" + std::to_string(missingBearer);
            return strdup(("{\"Error\":" + JsonString(error) + "}").c_str());
        }
        out << "]}";
        return strdup(out.str().c_str());
    } catch (...) {
        return nullptr;
    }
}
