package main

import (
	"context"
	"net"
	"net/netip"
	"sync"
	"testing"

	"github.com/sagernet/sing-box/adapter"
	"github.com/sagernet/sing-box/log"
	"github.com/sagernet/sing-box/option"
	"github.com/sagernet/sing-box/route"
	"github.com/sagernet/sing-tun"
	"github.com/sagernet/sing/common/logger"
	"github.com/sagernet/sing/service"
	"github.com/sagernet/sing/service/pause"
)

type testNetworkPlatform struct {
	adapter.PlatformInterface
	monitor *platformInterfaceMonitor
}

func (p *testNetworkPlatform) Initialize(n adapter.NetworkManager) error {
	p.monitor.updateInterfaces = n.UpdateInterfaces
	return nil
}
func (*testNetworkPlatform) UsePlatformDefaultInterfaceMonitor() bool { return true }
func (*testNetworkPlatform) UsePlatformNetworkInterfaces() bool       { return true }
func (*testNetworkPlatform) UsePlatformWIFIMonitor() bool             { return false }
func (p *testNetworkPlatform) CreateDefaultInterfaceMonitor(logger.Logger) tun.DefaultInterfaceMonitor {
	return p.monitor
}
func (p *testNetworkPlatform) NetworkInterfaces() ([]adapter.NetworkInterface, error) {
	s, e := p.monitor.read()
	return s.Interfaces, e
}

func TestPlatformMonitorUpdatesRealNetworkManager(t *testing.T) {
	ctx := pause.WithDefaultManager(service.ContextWithDefaultRegistry(context.Background()))
	var mu sync.Mutex
	state := platformNetworkState{}
	set := func(name string, index int, address string) {
		mu.Lock()
		defer mu.Unlock()
		state = platformNetworkState{}
		if name != "" {
			item := adapter.NetworkInterface{}
			item.Name = name
			item.Index = index
			item.Flags = net.FlagUp
			item.Addresses = []netip.Prefix{netip.MustParsePrefix(address)}
			state.Interfaces = []adapter.NetworkInterface{item}
			state.Default = &item.Interface
		}
	}
	set("wlan0", 4, "192.0.2.2/24")
	m := newPlatformInterfaceMonitor(func() (platformNetworkState, error) { mu.Lock(); defer mu.Unlock(); return state, nil })
	p := &testNetworkPlatform{monitor: m}
	service.MustRegister[adapter.PlatformInterface](ctx, p)
	logger := log.NewNOPFactory().Logger()
	nm, err := route.NewNetworkManager(ctx, logger, option.RouteOptions{AutoDetectInterface: true}, option.DNSOptions{})
	if err != nil {
		t.Fatal(err)
	}
	// Box.New calls Platform.Initialize after constructing NetworkManager, before Start.
	if err = p.Initialize(nm); err != nil {
		t.Fatal(err)
	}
	scope := adapter.NewScope(ctx, logger)
	defer scope.Close()
	if err = nm.Start(adapter.StartStateInitialize, scope); err != nil {
		t.Fatal(err)
	}
	check := func(name, address string) {
		t.Helper()
		got := nm.NetworkInterfaces()
		finder := nm.InterfaceFinder().Interfaces()
		if name == "" {
			if len(got) != 0 || len(finder) != 0 || m.DefaultInterface() != nil {
				t.Fatal("offline snapshot not propagated")
			}
			return
		}
		if len(got) != 1 || got[0].Name != name || got[0].Addresses[0].String() != address || len(finder) != 1 || finder[0].Name != name || finder[0].Addresses[0].String() != address {
			t.Fatalf("upstream stale: network=%v finder=%v", got, finder)
		}
	}
	check("wlan0", "192.0.2.2/24")
	set("rmnet0", 5, "198.51.100.2/32")
	if err = m.refresh(); err != nil {
		t.Fatal(err)
	}
	check("rmnet0", "198.51.100.2/32")
	set("rmnet0", 5, "198.51.100.3/32")
	if err = m.refresh(); err != nil {
		t.Fatal(err)
	}
	check("rmnet0", "198.51.100.3/32")
	set("", 0, "")
	if err = m.refresh(); err != nil {
		t.Fatal(err)
	}
	check("", "")
}
