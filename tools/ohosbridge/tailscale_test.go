package main

import (
	"bufio"
	"context"
	"encoding/json"
	"net"
	"path/filepath"
	"sync"
	"testing"
	"time"

	"github.com/sagernet/sing-box/adapter"
)

type testTailscaleEndpoint struct {
	adapter.TailscaleEndpoint
	mu       sync.Mutex
	selected string
	calls    int
	sent     []byte
}

func (p *testTailscaleEndpoint) SetTailscaleExitNode(_ context.Context, id string) error {
	p.mu.Lock()
	defer p.mu.Unlock()
	p.selected = id
	p.calls++
	return nil
}
func testServer(t *testing.T) (*tailscaleServer, *testTailscaleEndpoint, string) {
	t.Helper()
	path := filepath.Join(t.TempDir(), "ts.sock")
	listener, err := net.Listen("unix", path)
	if err != nil {
		t.Fatal(err)
	}
	ctx, cancel := context.WithCancel(context.Background())
	provider := &testTailscaleEndpoint{}
	server := &tailscaleServer{
		generation: 42, ready: true, ctx: ctx, cancel: cancel, listener: listener,
		tags: []string{"test"}, clients: make(map[net.Conn]struct{}),
		snapshots: map[string]*adapter.TailscaleEndpointStatus{"test": {BackendState: "Running", NetworkName: "test-net"}},
		providers: map[string]adapter.TailscaleEndpoint{"test": provider},
	}
	go server.serve()
	t.Cleanup(server.close)
	return server, provider, path
}
func exchange(t *testing.T, path string, request tailscaleRequest) tailscaleResponse {
	t.Helper()
	conn, err := net.Dial("unix", path)
	if err != nil {
		t.Fatal(err)
	}
	defer conn.Close()
	conn.SetDeadline(time.Now().Add(time.Second))
	if err := json.NewEncoder(conn).Encode(request); err != nil {
		t.Fatal(err)
	}
	var result tailscaleResponse
	if err := json.NewDecoder(conn).Decode(&result); err != nil {
		t.Fatal(err)
	}
	return result
}
func TestStatusAcrossSocket(t *testing.T) {
	_, _, path := testServer(t)
	result := exchange(t, path, tailscaleRequest{Action: "status"})
	if result.Generation != 42 || !result.Ready || len(result.Endpoints) != 1 || result.Endpoints[0].NetworkName != "test-net" {
		t.Fatalf("unexpected snapshot: %+v", result)
	}
}
func TestExitNodeRejectsStaleRun(t *testing.T) {
	_, provider, path := testServer(t)
	stale := exchange(t, path, tailscaleRequest{Action: "exit", Generation: 41, Tag: "test", StableID: "peer"})
	if stale.Error == "" || provider.calls != 0 {
		t.Fatal("stale command reached endpoint")
	}
	current := exchange(t, path, tailscaleRequest{Action: "exit", Generation: 42, Tag: "test", StableID: "peer"})
	if current.Error != "" || provider.selected != "peer" {
		t.Fatalf("selection failed: %+v", current)
	}
	cleared := exchange(t, path, tailscaleRequest{Action: "exit", Generation: 42, Tag: "test"})
	if cleared.Error != "" || provider.selected != "" {
		t.Fatal("could not clear exit node")
	}
}
func TestStopClosesConnectedClients(t *testing.T) {
	server, _, path := testServer(t)
	conn, err := net.Dial("unix", path)
	if err != nil {
		t.Fatal(err)
	}
	defer conn.Close()
	conn.Write([]byte("{"))
	server.close()
	conn.SetReadDeadline(time.Now().Add(time.Second))
	if _, err := bufio.NewReader(conn).ReadByte(); err == nil {
		t.Fatal("stopped server kept client open")
	}
	if server.handle(tailscaleRequest{Action: "status"}).Error == "" {
		t.Fatal("stopped server published valid status")
	}
}

func TestControlGenerationIsUniqueAndArkTSExact(t *testing.T) {
	seen := make(map[uint64]bool)
	for i := 0; i < 1000; i++ {
		value, err := newControlGeneration()
		if err != nil {
			t.Fatal(err)
		}
		if value == 0 || value > 1<<53 || uint64(float64(value)) != value || seen[value] {
			t.Fatalf("invalid/repeated generation: %d", value)
		}
		seen[value] = true
	}
}
func TestRemoteReauthenticationCapability(t *testing.T) {
	if supportsReauthenticate(&remoteTailscaleEndpoint{reauth: false}) {
		t.Fatal("unsupported remote reauthentication exposed")
	}
	if !supportsReauthenticate(&remoteTailscaleEndpoint{reauth: true}) {
		t.Fatal("supported remote reauthentication hidden")
	}
}
