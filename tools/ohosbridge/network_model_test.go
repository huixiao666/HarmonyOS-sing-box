package main

import (
	"errors"
	"net/netip"
	"os"
	"sync"
	"testing"
	"time"

	"github.com/sagernet/sing/common/control"
)

func TestOHOSNetworkSnapshot(t *testing.T) {
	raw := []byte(`{"Interfaces":[{"Name":"wlan0","Index":4,"MTU":1500,"Default":true,"Bearer":1,"Addresses":["192.0.2.3/24","2001:db8::3/64"],"DNS":["192.0.2.1"]},{"Name":"wlan0","Index":4},{"Name":"bad","Index":0},{"Name":"rmnet0","Index":5,"MTU":1500,"Bearer":0,"Addresses":["198.51.100.2/32"]}]}`)
	state, err := decodePlatformNetworks(raw)
	if err != nil {
		t.Fatal(err)
	}
	if len(state.Interfaces) != 2 || state.Default == nil || state.Default.Name != "wlan0" || state.Default.Index != 4 {
		t.Fatalf("wrong physical/default interfaces: %+v", state)
	}
	if len(state.Default.Addresses) != 2 || state.Default.Addresses[0] != netip.MustParsePrefix("192.0.2.3/24") || state.Interfaces[0].DNSServers[0] != "192.0.2.1" || !state.Interfaces[1].Expensive {
		t.Fatal("addresses, DNS or cellular cost lost")
	}
	for _, bad := range []string{`{`, `{"Error":"permission denied"}`, `{"Interfaces":[{"Name":"eth0","Index":2,"Addresses":["broken/24"]}]}`} {
		if _, err := decodePlatformNetworks([]byte(bad)); err == nil {
			t.Fatalf("accepted invalid platform data: %s", bad)
		}
	}
}
func TestOHOSNetworkChangesAndClose(t *testing.T) {
	var mu sync.Mutex
	value := &control.Interface{Name: "wlan0", Index: 4}
	m := newPlatformInterfaceMonitor(func() (platformNetworkState, error) {
		mu.Lock()
		defer mu.Unlock()
		return platformNetworkState{Default: value}, nil
	})
	if err := m.Start(); err != nil {
		t.Fatal(err)
	}
	calls := make(chan string, 4)
	callback := m.RegisterCallback(func(i *control.Interface, _ int) {
		if i == nil {
			calls <- "offline"
		} else {
			calls <- i.Name
		}
	})
	mu.Lock()
	value = &control.Interface{Name: "rmnet0", Index: 5}
	mu.Unlock()
	if err := m.refresh(); err != nil {
		t.Fatal(err)
	}
	if got := <-calls; got != "rmnet0" {
		t.Fatal(got)
	}
	if m.DefaultInterface().Index != 5 {
		t.Fatal("stale default")
	}
	_ = m.refresh()
	select {
	case <-calls:
		t.Fatal("unchanged state generated duplicate event")
	default:
	}
	mu.Lock()
	value = nil
	mu.Unlock()
	_ = m.refresh()
	if <-calls != "offline" || m.DefaultInterface() != nil {
		t.Fatal("offline state lost")
	}
	m.UnregisterCallback(callback)
	mu.Lock()
	value = &control.Interface{Name: "eth0", Index: 6}
	mu.Unlock()
	_ = m.refresh()
	select {
	case <-calls:
		t.Fatal("removed callback invoked")
	default:
	}
	done := make(chan struct{})
	go func() { _ = m.Close(); _ = m.Close(); close(done) }()
	select {
	case <-done:
	case <-time.After(time.Second):
		t.Fatal("monitor close blocked")
	}
	if !errors.Is(m.Start(), os.ErrClosed) {
		t.Fatal("closed monitor restarted")
	}
}
func TestOHOSNetworkMonitorInitialFailure(t *testing.T) {
	m := newPlatformInterfaceMonitor(func() (platformNetworkState, error) {
		return platformNetworkState{}, errors.New("NetManager unavailable")
	})
	if m.Start() == nil {
		t.Fatal("initial API error hidden")
	}
	_ = m.Close()
}

func TestPlatformUpdateFailureRetriesWithoutPublishingDefault(t *testing.T) {
	calls, updates := 0, 0
	iface := &control.Interface{Name: "wlan0", Index: 4}
	m := newPlatformInterfaceMonitor(func() (platformNetworkState, error) { return platformNetworkState{Default: iface}, nil })
	m.updateInterfaces = func() error {
		updates++
		if updates == 1 {
			return errors.New("upstream update failed")
		}
		return nil
	}
	m.RegisterCallback(func(_ *control.Interface, _ int) {
		calls++
		if updates < 2 {
			t.Error("published before upstream update")
		}
	})
	if m.refresh() == nil || calls != 0 || m.DefaultInterface() != nil {
		t.Fatal("failed update was published")
	}
	if err := m.refresh(); err != nil {
		t.Fatal(err)
	}
	if calls != 1 || updates != 2 || m.DefaultInterface().Name != "wlan0" {
		t.Fatal("failed snapshot was not retried")
	}
	if err := m.refresh(); err != nil {
		t.Fatal(err)
	}
	if updates != 2 || calls != 1 {
		t.Fatal("unchanged snapshot generated extra update")
	}
}
