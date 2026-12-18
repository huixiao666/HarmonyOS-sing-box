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
        ohos_capture_physical_net(nullptr, 0);
        const int defaultId = ohos_default_net_id();
        auto nets = std::make_unique<NetConn_NetHandleList>();
        const int rc = OH_NetConn_GetAllNets(nets.get());
        if (rc != 0) return strdup(("{\"Error\":" + JsonString("GetAllNets: " + std::to_string(rc)) + "}").c_str());
        std::vector<NetConn_NetHandle> handles;
        for (int i = 0; i < std::clamp(nets->netHandleListSize, 0, NETCONN_MAX_NET_SIZE); ++i) handles.push_back(nets->netHandles[i]);
        auto append = [&](NetConn_NetHandle handle) {
            if (std::none_of(handles.begin(), handles.end(), [&](const auto& item) { return item.netId == handle.netId; })) handles.push_back(handle);
        };
        if (defaultId >= 0) append(NetConn_NetHandle{defaultId});
        NetConn_NetHandle currentDefault{};
        if (OH_NetConn_GetDefaultNet(&currentDefault) == 0) append(currentDefault);
        int missingProps = 0, missingName = 0, missingIndex = 0;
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
            if (OH_NetConn_GetNetCapabilities(&handles[i], &caps) == 0 && caps.bearerTypesSize > 0) {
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
        if (first && defaultId >= 0) {
            const std::string error = "No physical interface from OHOS: handles=" + std::to_string(count) + ", properties=" + std::to_string(missingProps) + ", names=" + std::to_string(missingName) + ", indexes=" + std::to_string(missingIndex);
            return strdup(("{\"Error\":" + JsonString(error) + "}").c_str());
        }
        out << "]}";
        return strdup(out.str().c_str());
    } catch (...) {
        return nullptr;
    }
}
