package main

import (
	"context"
	"os"
	"path/filepath"
	"testing"

	"github.com/sagernet/sing-box/adapter"
	"github.com/sagernet/sing-box/option"
)

func TestUnnamedTailscaleDirectoryIsolation(t *testing.T) {
	a, b, c := &option.TailscaleEndpointOptions{}, &option.TailscaleEndpointOptions{}, &option.TailscaleEndpointOptions{StateDirectory: "custom-state", TaildropDirectory: "custom-drop"}
	endpoints := []option.Endpoint{{Type: "tailscale", Options: a}, {Type: "tailscale", Options: b}, {Type: "tailscale", Tag: "named", Options: c}}
	prepareTailscaleDirectories(endpoints)
	if a.StateDirectory == b.StateDirectory || a.TaildropDirectory == b.TaildropDirectory {
		t.Fatal("unnamed endpoints share storage")
	}
	namedZero := &option.TailscaleEndpointOptions{}
	prepareTailscaleDirectories([]option.Endpoint{{Type: "tailscale", Tag: "0", Options: namedZero}})
	if a.StateDirectory != namedZero.StateDirectory {
		t.Fatal("unnamed endpoint did not use Box's effective tag")
	}
	again := &option.TailscaleEndpointOptions{}
	prepareTailscaleDirectories([]option.Endpoint{{Type: "tailscale", Options: again}})
	if again.StateDirectory != a.StateDirectory || c.StateDirectory != "custom-state" || c.TaildropDirectory != "custom-drop" {
		t.Fatal("identity continuity or explicit paths changed")
	}
}
func TestOrdinaryCoreDoesNotCreateTailscaleSocket(t *testing.T) {
	dir := t.TempDir()
	socket := filepath.Join(dir, "ts.sock")
	content := []byte("unrelated reserved file")
	if err := os.WriteFile(socket, content, 0600); err != nil {
		t.Fatal(err)
	}
	s, err := newTailscaleControl(context.Background(), []adapter.Endpoint{}, dir, false)
	if err != nil || s != nil {
		t.Fatalf("no-endpoint core depends on control service: %v", err)
	}
	got, err := os.ReadFile(socket)
	if err != nil || string(got) != string(content) {
		t.Fatal("ordinary core touched control path")
	}
}
