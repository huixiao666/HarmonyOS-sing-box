package main

import (
	"encoding/json"
	"fmt"
	"github.com/sagernet/sing-box/adapter"
	C "github.com/sagernet/sing-box/constant"
	"github.com/sagernet/sing/common/control"
	"net"
	"net/netip"
)

type nativeNetwork struct {
	Name      string
	Index     int
	MTU       int
	Default   bool
	Bearer    int
	Addresses []string
	DNS       []string
}
type nativeNetworks struct {
	Error      string
	Interfaces []nativeNetwork
}
type platformNetworkState struct {
	Interfaces []adapter.NetworkInterface
	Default    *control.Interface
}

func decodePlatformNetworks(data []byte) (platformNetworkState, error) {
	var raw nativeNetworks
	if err := json.Unmarshal(data, &raw); err != nil {
		return platformNetworkState{}, fmt.Errorf("network snapshot: %w", err)
	}
	if raw.Error != "" {
		return platformNetworkState{}, fmt.Errorf("network snapshot: %s", raw.Error)
	}
	var state platformNetworkState
	seen := make(map[string]bool)
	for _, item := range raw.Interfaces {
		if item.Name == "" || item.Index <= 0 || seen[item.Name] {
			continue
		}
		seen[item.Name] = true
		iface := adapter.NetworkInterface{Interface: control.Interface{Index: item.Index, MTU: item.MTU, Name: item.Name, Flags: net.FlagUp | net.FlagRunning | net.FlagBroadcast | net.FlagMulticast}, DNSServers: item.DNS}
		switch item.Bearer {
		case 0:
			iface.Type = C.InterfaceTypeCellular
			iface.Expensive = true
		case 1:
			iface.Type = C.InterfaceTypeWIFI
		default:
			iface.Type = C.InterfaceTypeEthernet
		}
		for _, value := range item.Addresses {
			p, err := netip.ParsePrefix(value)
			if err != nil {
				return platformNetworkState{}, fmt.Errorf("invalid platform interface address: %w", err)
			}
			iface.Addresses = append(iface.Addresses, p)
		}
		state.Interfaces = append(state.Interfaces, iface)
		if item.Default {
			value := iface.Interface
			state.Default = &value
		}
	}
	return state, nil
}
