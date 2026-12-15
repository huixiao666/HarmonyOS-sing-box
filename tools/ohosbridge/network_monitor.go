package main

import (
	"encoding/json"
	"os"
	"sync"
	"time"

	"github.com/sagernet/sing-tun"
	"github.com/sagernet/sing/common/control"
	"github.com/sagernet/sing/common/x/list"
)

// OHOS supplies snapshots through NetManager. No Linux netlink or proc route reads.
type platformInterfaceMonitor struct {
	refreshAccess    sync.Mutex
	mu               sync.Mutex
	read             func() (platformNetworkState, error)
	updateInterfaces func() error
	current          *control.Interface
	callbacks        list.List[tun.DefaultInterfaceUpdateCallback]
	own              []string
	signature        string
	stop             chan struct{}
	done             chan struct{}
	once             sync.Once
	started          bool
	closed           bool
}

func newPlatformInterfaceMonitor(read func() (platformNetworkState, error)) *platformInterfaceMonitor {
	return &platformInterfaceMonitor{read: read, stop: make(chan struct{}), done: make(chan struct{})}
}
func (m *platformInterfaceMonitor) Start() error {
	m.mu.Lock()
	if m.closed {
		m.mu.Unlock()
		return os.ErrClosed
	}
	if m.started {
		m.mu.Unlock()
		return nil
	}
	m.started = true
	m.mu.Unlock()
	if err := m.refresh(); err != nil {
		close(m.done)
		return err
	}
	go func() {
		defer close(m.done)
		ticker := time.NewTicker(2 * time.Second)
		defer ticker.Stop()
		for {
			select {
			case <-m.stop:
				return
			case <-ticker.C:
				_ = m.refresh()
			}
		}
	}()
	return nil
}
func (m *platformInterfaceMonitor) refresh() error {
	m.refreshAccess.Lock()
	defer m.refreshAccess.Unlock()
	state, err := m.read()
	if err != nil {
		return err
	}
	encoded, _ := json.Marshal(state)
	m.mu.Lock()
	signature := string(encoded)
	changed := signature != m.signature
	m.mu.Unlock()
	if !changed {
		return nil
	}
	// Update the upstream interface finder and route snapshot before callbacks
	// observe a new default interface. Failed updates remain retryable.
	if m.updateInterfaces != nil {
		if err := m.updateInterfaces(); err != nil {
			return err
		}
	}
	m.mu.Lock()
	m.signature = signature
	m.current = state.Default
	callbacks := make([]tun.DefaultInterfaceUpdateCallback, 0, m.callbacks.Len())
	if changed {
		for it := m.callbacks.Front(); it != nil; it = it.Next() {
			callbacks = append(callbacks, it.Value)
		}
	}
	m.mu.Unlock()
	for _, callback := range callbacks {
		callback(state.Default, 0)
	}
	return nil
}
func (m *platformInterfaceMonitor) Close() error {
	m.once.Do(func() { m.mu.Lock(); m.closed = true; m.mu.Unlock(); close(m.stop) })
	m.mu.Lock()
	started := m.started
	m.mu.Unlock()
	if started {
		<-m.done
	}
	return nil
}
func (m *platformInterfaceMonitor) DefaultInterface() *control.Interface {
	m.mu.Lock()
	defer m.mu.Unlock()
	return m.current
}
func (m *platformInterfaceMonitor) OverrideAndroidVPN() bool { return false }
func (m *platformInterfaceMonitor) AndroidVPNEnabled() bool  { return false }
func (m *platformInterfaceMonitor) RegisterCallback(callback tun.DefaultInterfaceUpdateCallback) *list.Element[tun.DefaultInterfaceUpdateCallback] {
	m.mu.Lock()
	defer m.mu.Unlock()
	return m.callbacks.PushBack(callback)
}
func (m *platformInterfaceMonitor) UnregisterCallback(element *list.Element[tun.DefaultInterfaceUpdateCallback]) {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.callbacks.Remove(element)
}
func (m *platformInterfaceMonitor) RegisterMyInterface(name string) {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.own = append(m.own, name)
}
func (m *platformInterfaceMonitor) MyInterfaces() []string {
	m.mu.Lock()
	defer m.mu.Unlock()
	return append([]string(nil), m.own...)
}
