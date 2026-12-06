//go:build ref1nd

package main

import (
	"errors"

	"github.com/sagernet/sing-box/option"
	"github.com/sagernet/sing-tun"
)

// OpenInterface 对应 reF1nd 分支的 PlatformInterface 签名（多了 androidVPNRouteBypass）。
// 我们不用平台自带 tun，永远返回 nil。
func (ohosPlatform) OpenInterface(options *tun.Options, platformOptions option.TunPlatformOptions, androidVPNRouteBypass bool) (tun.Tun, error) {
	return nil, nil
}

// CreateAutoRedirectListener 是 reF1nd 分支新增的自动重定向监听口，
// 鸿蒙没有对应系统能力（iptransparentproxy），返回不支持即可。
func (ohosPlatform) CreateAutoRedirectListener(inet6 bool) (int, error) {
	return -1, errors.New("auto redirect listener not supported on HarmonyOS")
}
