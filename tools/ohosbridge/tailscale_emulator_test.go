// Fictional local daemon for emulator UI tests. No real tailnet is accessed.
package main

import (
	"bytes"
	"context"
	"fmt"
	"net"
	"os"
	"sync"
	"testing"
	"time"

	"github.com/sagernet/sing-box/daemon"
	"google.golang.org/grpc"
	"google.golang.org/protobuf/types/known/emptypb"
)

type emulatorFixture struct {
	*remoteFixture
	inboxMu    sync.Mutex
	read       bool
	deleted    bool
	modifiedAt int64
}

func (f *emulatorFixture) SubscribeTailscaleStatus(_ *emptypb.Empty, stream grpc.ServerStreamingServer[daemon.TailscaleStatusUpdate]) error {
	ticker := time.NewTicker(500 * time.Millisecond)
	defer ticker.Stop()
	for {
		f.mu.Lock()
		selected := f.selected
		f.mu.Unlock()
		f.inboxMu.Lock()
		deleted, read := f.deleted, f.read
		f.inboxMu.Unlock()
		peer := &daemon.TailscalePeer{StableID: "peer", HostName: "sim-ssh-peer", DnsName: "sim-ssh-peer.test", TailscaleIPs: []string{"100.100.100.1"}, SshHostKeys: []string{testSSHKey}, Online: true, CanReceiveFiles: true, ExitNodeOption: true}
		self := &daemon.TailscalePeer{StableID: "self", HostName: "sim-this-device", TailscaleIPs: []string{"100.100.100.2"}, Online: true}
		endpoint := &daemon.TailscaleEndpointStatus{EndpointTag: "sim-ts", BackendState: "Running", NetworkName: "SIMULATOR TEST NETWORK", CanShareFiles: true, Self: self, UserGroups: []*daemon.TailscaleUserGroup{{UserID: 1, DisplayName: "Simulator test", Peers: []*daemon.TailscalePeer{peer, {StableID: "offline", HostName: "sim-offline", TailscaleIPs: []string{"100.100.100.3"}}}}}}
		if selected != "" {
			endpoint.ExitNode = peer
		}
		if !deleted {
			endpoint.WaitingFileCount = 1
			if !read {
				endpoint.UnreadFileCount = 1
			}
		}
		if err := stream.Send(&daemon.TailscaleStatusUpdate{Endpoints: []*daemon.TailscaleEndpointStatus{endpoint, {EndpointTag: "sim-login", BackendState: "NeedsLogin", AuthURL: "https://example.com/sim-login"}}}); err != nil {
			return err
		}
		select {
		case <-stream.Context().Done():
			return stream.Context().Err()
		case <-ticker.C:
		}
	}
}
func (f *emulatorFixture) SubscribeTaildropInbox(r *daemon.SubscribeTaildropInboxRequest, stream grpc.ServerStreamingServer[daemon.TaildropInbox]) error {
	ticker := time.NewTicker(500 * time.Millisecond)
	defer ticker.Stop()
	for {
		f.inboxMu.Lock()
		deleted := f.deleted
		f.inboxMu.Unlock()
		inbox := &daemon.TaildropInbox{EndpointTag: r.EndpointTag}
		if !deleted {
			inbox.Files = []*daemon.TaildropFile{{Name: "sim-received.txt", Size: 5, SenderName: "sim-ssh-peer", ModifiedAt: f.modifiedAt}}
		}
		if err := stream.Send(inbox); err != nil {
			return err
		}
		select {
		case <-stream.Context().Done():
			return stream.Context().Err()
		case <-ticker.C:
		}
	}
}
func (f *emulatorFixture) MarkTaildropInboxRead(context.Context, *daemon.MarkTaildropInboxReadRequest) (*emptypb.Empty, error) {
	f.inboxMu.Lock()
	f.read = true
	f.inboxMu.Unlock()
	return &emptypb.Empty{}, nil
}
func (f *emulatorFixture) DeleteTaildropFile(context.Context, *daemon.DeleteTaildropFileRequest) (*emptypb.Empty, error) {
	f.inboxMu.Lock()
	f.deleted = true
	f.inboxMu.Unlock()
	return &emptypb.Empty{}, nil
}
func (f *emulatorFixture) StartTailscalePing(_ *daemon.TailscalePingRequest, stream grpc.ServerStreamingServer[daemon.TailscalePingResponse]) error {
	ticker := time.NewTicker(time.Second)
	defer ticker.Stop()
	index := 0
	for {
		result := &daemon.TailscalePingResponse{LatencyMs: float64(5 + index%10), IsDirect: true, Endpoint: "127.0.0.1:18881"}
		if index%3 == 1 {
			result.IsDirect = false
			result.PeerRelay = "sim-relay"
		}
		if index%3 == 2 {
			result.IsDirect = false
			result.DerpRegionCode = "SIM"
		}
		if err := stream.Send(result); err != nil {
			return err
		}
		index++
		select {
		case <-stream.Context().Done():
			return stream.Context().Err()
		case <-ticker.C:
		}
	}
}
func (f *emulatorFixture) StartTailscaleSSHSession(stream grpc.BidiStreamingServer[daemon.TailscaleSSHClientMessage, daemon.TailscaleSSHServerMessage]) error {
	message, err := stream.Recv()
	if err != nil {
		return err
	}
	if message.GetStart() == nil {
		return fmt.Errorf("start required")
	}
	if err := stream.Send(&daemon.TailscaleSSHServerMessage{Message: &daemon.TailscaleSSHServerMessage_Ready{Ready: &daemon.TailscaleSSHReady{}}}); err != nil {
		return err
	}
	output := func(data []byte) error {
		return stream.Send(&daemon.TailscaleSSHServerMessage{Message: &daemon.TailscaleSSHServerMessage_Output{Output: &daemon.TailscaleSSHOutput{Data: data}}})
	}
	if err := output([]byte("\x1b]0;Simulator SSH\a\x1b[32mSimulator fixture — 中文终端\x1b[0m\r\n$ ")); err != nil {
		return err
	}
	var line []byte
	for {
		message, err := stream.Recv()
		if err != nil {
			return err
		}
		if input := message.GetInput(); input != nil {
			line = append(line, input.Data...)
			if err := output(input.Data); err != nil {
				return err
			}
			if bytes.Contains(line, []byte("exit")) {
				return stream.Send(&daemon.TailscaleSSHServerMessage{Message: &daemon.TailscaleSSHServerMessage_Exit{Exit: &daemon.TailscaleSSHExit{}}})
			}
			if bytes.ContainsAny(input.Data, "\r\n") {
				if err := output([]byte("\r\nfixture received UTF-8 input\r\n$ ")); err != nil {
					return err
				}
				line = nil
			}
		}
	}
}
func TestTailscaleEmulatorFixture(t *testing.T) {
	if os.Getenv("SB_TAILSCALE_EMULATOR") != "1" {
		t.Skip("Set SB_TAILSCALE_EMULATOR=1 to run the local UI fixture")
	}
	listener, err := net.Listen("tcp", "127.0.0.1:18881")
	if err != nil {
		t.Fatal(err)
	}
	fixture := &emulatorFixture{remoteFixture: &remoteFixture{stopped: make(chan struct{})}, modifiedAt: time.Now().Unix()}
	server := grpc.NewServer()
	daemon.RegisterStartedServiceServer(server, fixture)
	os.WriteFile("/private/tmp/sb-ts-emulator-fixture-ready", []byte("127.0.0.1:18881"), 0600)
	fmt.Println("SIMULATOR FIXTURE READY: fictional status and files, no real tailnet")
	t.Cleanup(server.Stop)
	if err := server.Serve(listener); err != nil {
		t.Fatal(err)
	}
}
