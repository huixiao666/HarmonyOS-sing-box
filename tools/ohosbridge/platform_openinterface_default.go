//go:build !ref1nd

package main

import (
	"github.com/sagernet/sing-box/option"
	"github.com/sagernet/sing-tun"
)

// OpenInterface 对应官方 SagerNet/sing-box 的 PlatformInterface 签名。
func (ohosPlatform) OpenInterface(options *tun.Options, platformOptions option.TunPlatformOptions) (tun.Tun, error) {
	return nil, nil
}
