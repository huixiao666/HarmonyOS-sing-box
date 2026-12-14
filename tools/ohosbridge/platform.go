package main

/*
#include <stdint.h>

extern int ohos_bind_socket(int fd);
extern int ohos_capture_default_net(void);
*/
import "C"

import (
	"context"
	"fmt"
	"net/netip"

	"github.com/sagernet/sing-box/adapter"
	"github.com/sagernet/sing-box/option"
	"github.com/sagernet/sing-tun"
	"github.com/sagernet/sing/common/logger"
)

// ohosPlatform 只实现"给 socket 绑物理网络"这一件事，
// 其余能力一律关闭，让 sing-box 走自己的实现。
type ohosPlatform struct{}

var _ adapter.PlatformInterface = ohosPlatform{}

func (ohosPlatform) Initialize(networkManager adapter.NetworkManager) error { return nil }

func (ohosPlatform) UsePlatformAutoDetectInterfaceControl() bool { return true }

// AutoDetectInterfaceControl 在创建每个出站 socket 后调用，
// 通过 OH_NetConn_BindSocket 把 socket 绑定到 VPN 建立前抓到的物理网络，
// 从而避免 sing-box 自己的出站流量再次进入 tun（回环）。
func (ohosPlatform) AutoDetectInterfaceControl(fd int) error {
	rc := int(C.ohos_bind_socket(C.int(fd)))
	// 诊断：确认每个出站 socket 是否真的被绑到物理网卡、返回值是多少
	trace("bind fd=%d rc=%d", fd, rc)
	if rc != 0 {
		return fmt.Errorf("ohos_bind_socket(%d) rc=%d", fd, rc)
	}
	return nil
}

func (ohosPlatform) UsePlatformInterface() bool { return false }

// OpenInterface 的签名随上游变化（reF1nd 分支多了 androidVPNRouteBypass 参数），
// 按构建标签分别放在 platform_openinterface_*.go 里。

func (ohosPlatform) ProcessPlatformOptions(options option.TunPlatformOptions) error { return nil }

func (ohosPlatform) UsePlatformDefaultInterfaceMonitor() bool { return false }

func (ohosPlatform) CreateDefaultInterfaceMonitor(logger logger.Logger) tun.DefaultInterfaceMonitor {
	return nil
}

func (ohosPlatform) UsePlatformNetworkInterfaces() bool { return false }

func (ohosPlatform) NetworkInterfaces() ([]adapter.NetworkInterface, error) { return nil, nil }

func (ohosPlatform) UnderNetworkExtension() bool { return false }

// UnderAppStore is new since beta.1; OHOS has no App Store sandbox.
func (ohosPlatform) UnderAppStore() bool { return false }

func (ohosPlatform) NetworkExtensionIncludeAllNetworks() bool { return false }

func (ohosPlatform) ClearDNSCache() {}

func (ohosPlatform) RequestPermissionForWIFIState() error { return nil }

func (ohosPlatform) ReadWIFIState(ctx context.Context) adapter.WIFIState {
	return adapter.WIFIState{}
}

func (ohosPlatform) UsePlatformConnectionOwnerFinder() bool { return false }

func (ohosPlatform) FindConnectionOwner(request *adapter.FindConnectionOwnerRequest) (*adapter.ConnectionOwner, error) {
	return nil, nil
}

func (ohosPlatform) UsePlatformWIFIMonitor() bool { return false }

func (ohosPlatform) UsePlatformNotification() bool { return false }

func (ohosPlatform) SendNotification(notification *adapter.Notification) error { return nil }

func (ohosPlatform) CancelNotification(identifier string, typeID int32) error { return nil }

func (ohosPlatform) MyInterfaceAddress() []netip.Addr { return nil }

func (ohosPlatform) UsePlatformNeighborResolver() bool { return false }

func (ohosPlatform) StartNeighborMonitor(listener adapter.NeighborUpdateListener) error { return nil }

func (ohosPlatform) CloseNeighborMonitor(listener adapter.NeighborUpdateListener) error { return nil }

func (ohosPlatform) UsePlatformShell() bool { return false }

func (ohosPlatform) CheckPlatformShell() error { return nil }

func (ohosPlatform) OpenShellSession(user *adapter.PlatformUser, command string, env []string, term string, rows int32, cols int32) (adapter.ShellSession, error) {
	return nil, nil
}

func (ohosPlatform) LookupUser(username string) (*adapter.PlatformUser, error) { return nil, nil }

func (ohosPlatform) LookupSFTPServer() (string, error) { return "", nil }

func (ohosPlatform) ReadSystemSSHHostKey() ([]byte, error) { return nil, nil }

func (ohosPlatform) TailscaleHostname() string { return "" }

func (ohosPlatform) UsePlatformBridge() bool { return false }

func (ohosPlatform) CreateBridge(options adapter.BridgeOptions) (adapter.BridgeSession, error) {
	return nil, nil
}

func (ohosPlatform) UsePlatformAutoRedirect() bool { return false }

func (ohosPlatform) CreateAutoRedirect(options adapter.AutoRedirectOptions) (adapter.AutoRedirectSession, error) {
	return nil, nil
}

//export SBCaptureDefaultNet
func SBCaptureDefaultNet() C.int {
	return C.ohos_capture_default_net()
}
