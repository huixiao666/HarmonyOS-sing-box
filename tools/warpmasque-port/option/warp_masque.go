package option

import (
	"net/netip"

	"github.com/sagernet/sing/common/json/badoption"
)

type WARPMASQUEEndpointOptions struct {
	System                 bool                             `json:"system,omitempty"`
	Name                   string                           `json:"name,omitempty"`
	MTU                    uint32                           `json:"mtu,omitempty"`
	Address                badoption.Listable[netip.Prefix] `json:"address"`
	PrivateKey             string                           `json:"private_key"`
	PeerPublicKey          string                           `json:"peer_public_key,omitempty"`
	HTTPVersion            int                              `json:"http_version,omitempty" enum:"2,3"`
	DisableVersionFallback bool                             `json:"disable_version_fallback,omitempty"`
	UDPTimeout             badoption.Duration               `json:"udp_timeout,omitempty"`
	UDPMapping             UDPNATBehavior                   `json:"udp_mapping,omitempty"`
	UDPFiltering           UDPNATBehavior                   `json:"udp_filtering,omitempty"`
	UDPNATMax              uint32                           `json:"udp_nat_max,omitempty"`
	ServerOptions
	// FallbackServers 是备用端点列表：当前端点连接失败时依次轮换（本地补丁）。
	FallbackServers []string `json:"fallback_servers,omitempty"`
	OutboundTLSOptionsContainer
	QUICOptions
	DialerOptions
}
