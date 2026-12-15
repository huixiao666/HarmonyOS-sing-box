package main

import (
	"bytes"
	"context"
	"encoding/base64"
	"io"
	"net"
	"path/filepath"
	"sync"
	"testing"
	"time"

	"github.com/sagernet/sing-box/daemon"
	"google.golang.org/grpc"
	"google.golang.org/grpc/codes"
	"google.golang.org/grpc/metadata"
	"google.golang.org/grpc/status"
	"google.golang.org/protobuf/types/known/emptypb"
)

type remoteFixture struct {
	daemon.UnimplementedStartedServiceServer
	mu         sync.Mutex
	selected   string
	received   []byte
	stopped    chan struct{}
	sshStarted *daemon.TailscaleSSHStart
}

func (f *remoteFixture) GetVersion(ctx context.Context, _ *emptypb.Empty) (*daemon.Version, error) {
	md, _ := metadata.FromIncomingContext(ctx)
	if values := md.Get("authorization"); len(values) != 1 || values[0] != "Bearer test-secret" {
		return nil, status.Error(codes.Unauthenticated, "missing credential")
	}
	return &daemon.Version{ApiVersion: 7, Version: "test"}, nil
}
func (f *remoteFixture) SubscribeServiceStatus(_ *emptypb.Empty, stream grpc.ServerStreamingServer[daemon.ServiceStatus]) error {
	if err := stream.Send(&daemon.ServiceStatus{Status: daemon.ServiceStatus_STARTED}); err != nil {
		return err
	}
	select {
	case <-stream.Context().Done():
		return stream.Context().Err()
	case <-f.stopped:
		return stream.Send(&daemon.ServiceStatus{Status: daemon.ServiceStatus_IDLE})
	}
}
func (f *remoteFixture) SubscribeTailscaleStatus(_ *emptypb.Empty, stream grpc.ServerStreamingServer[daemon.TailscaleStatusUpdate]) error {
	err := stream.Send(&daemon.TailscaleStatusUpdate{Endpoints: []*daemon.TailscaleEndpointStatus{
		{EndpointTag: "remote", BackendState: "Running", NetworkName: "remote-net", CanShareFiles: true, Self: &daemon.TailscalePeer{StableID: "self", HostName: "this"}, UserGroups: []*daemon.TailscaleUserGroup{{UserID: 3, DisplayName: "User", Peers: []*daemon.TailscalePeer{{StableID: "peer", HostName: "remote-peer", DnsName: "remote-peer.test", TailscaleIPs: []string{"100.100.100.1"}, SshHostKeys: []string{testSSHKey}, Online: true, CanReceiveFiles: true, KeyExpiry: 12345678}}}}},
		{EndpointTag: "second", BackendState: "NeedsLogin", AuthURL: "https://example.com/login"},
	}})
	if err != nil {
		return err
	}
	<-stream.Context().Done()
	return stream.Context().Err()
}
func (f *remoteFixture) SetTailscaleExitNode(_ context.Context, r *daemon.SetTailscaleExitNodeRequest) (*emptypb.Empty, error) {
	f.mu.Lock()
	f.selected = r.StableID
	f.mu.Unlock()
	return &emptypb.Empty{}, nil
}
func (f *remoteFixture) StartTailscalePing(_ *daemon.TailscalePingRequest, stream grpc.ServerStreamingServer[daemon.TailscalePingResponse]) error {
	if err := stream.Send(&daemon.TailscalePingResponse{LatencyMs: 12.5, IsDirect: true, Endpoint: "test:1"}); err != nil {
		return err
	}
	<-stream.Context().Done()
	return stream.Context().Err()
}
func (f *remoteFixture) SubscribeTaildropInbox(r *daemon.SubscribeTaildropInboxRequest, stream grpc.ServerStreamingServer[daemon.TaildropInbox]) error {
	err := stream.Send(&daemon.TaildropInbox{EndpointTag: r.EndpointTag, Files: []*daemon.TaildropFile{{Name: "received.txt", Size: 5, SenderName: "remote-peer"}}})
	if err != nil {
		return err
	}
	<-stream.Context().Done()
	return stream.Context().Err()
}
func (f *remoteFixture) DownloadTaildropFile(_ *daemon.DownloadTaildropFileRequest, stream grpc.ServerStreamingServer[daemon.DownloadTaildropFileChunk]) error {
	return stream.Send(&daemon.DownloadTaildropFileChunk{Size: 5, Data: []byte("hello")})
}
func (f *remoteFixture) SendTaildropFiles(stream grpc.BidiStreamingServer[daemon.TaildropSendClientMessage, daemon.TaildropSendServerMessage]) error {
	start, err := stream.Recv()
	if err != nil {
		return err
	}
	if start.GetStart() == nil {
		return status.Error(codes.InvalidArgument, "start required")
	}
	var data []byte
	for {
		message, err := stream.Recv()
		if err != nil {
			return err
		}
		if chunk := message.GetChunk(); chunk != nil {
			data = append(data, chunk.Data...)
		}
		if message.GetFileDone() != nil {
			break
		}
	}
	f.mu.Lock()
	f.received = bytes.Clone(data)
	f.mu.Unlock()
	return stream.Send(&daemon.TaildropSendServerMessage{Message: &daemon.TaildropSendServerMessage_Progress{Progress: &daemon.TaildropSendProgress{SentBytes: int64(len(data)), FileCompleted: true}}})
}
func (f *remoteFixture) StartTailscaleSSHSession(stream grpc.BidiStreamingServer[daemon.TailscaleSSHClientMessage, daemon.TailscaleSSHServerMessage]) error {
	message, err := stream.Recv()
	if err != nil {
		return err
	}
	f.mu.Lock()
	f.sshStarted = message.GetStart()
	f.mu.Unlock()
	if err := stream.Send(&daemon.TailscaleSSHServerMessage{Message: &daemon.TailscaleSSHServerMessage_Ready{Ready: &daemon.TailscaleSSHReady{}}}); err != nil {
		return err
	}
	for {
		message, err := stream.Recv()
		if err != nil {
			return err
		}
		if input := message.GetInput(); input != nil {
			if err := stream.Send(&daemon.TailscaleSSHServerMessage{Message: &daemon.TailscaleSSHServerMessage_Output{Output: &daemon.TailscaleSSHOutput{Data: input.Data}}}); err != nil {
				return err
			}
			return stream.Send(&daemon.TailscaleSSHServerMessage{Message: &daemon.TailscaleSSHServerMessage_Exit{Exit: &daemon.TailscaleSSHExit{ExitCode: 3, Signal: "TERM"}}})
		}
	}
}

const testSSHKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIHNtMEnwzS8hUtqtcRqDmzWln8oHX8Y4+j4n1a+x4eiA"

func startRemoteFixture(t *testing.T) (*remoteFixture, string) {
	t.Helper()
	listener, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	fixture := &remoteFixture{stopped: make(chan struct{})}
	server := grpc.NewServer()
	daemon.RegisterStartedServiceServer(server, fixture)
	go server.Serve(listener)
	t.Cleanup(server.Stop)
	return fixture, "http://" + listener.Addr().String()
}
func awaitCondition(t *testing.T, fn func() bool) {
	t.Helper()
	deadline := time.Now().Add(4 * time.Second)
	for time.Now().Before(deadline) {
		if fn() {
			return
		}
		time.Sleep(10 * time.Millisecond)
	}
	t.Fatal("condition timed out")
}
func TestRemoteParityThroughPrivateSocket(t *testing.T) {
	fixture, url := startRemoteFixture(t)
	dir := t.TempDir()
	server, err := newRemoteTailscaleServer(dir, url, "test-secret")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(server.close)
	path := filepath.Join(dir, "ts.sock")
	awaitCondition(t, func() bool { return server.handle(tailscaleRequest{Action: "status"}).Ready })
	snapshot := exchange(t, path, tailscaleRequest{Action: "status"})
	generation := snapshot.Generation
	if len(snapshot.Endpoints) != 2 || snapshot.Endpoints[0].NetworkName != "remote-net" || snapshot.Endpoints[0].UserGroups[0].Peers[0].DNSName != "remote-peer.test" {
		t.Fatalf("incorrect remote mapping: %+v", snapshot)
	}
	call := func(action string, edit func(*tailscaleRequest)) tailscaleResponse {
		r := tailscaleRequest{Action: action, Generation: generation, Tag: "remote", StableID: "peer"}
		if edit != nil {
			edit(&r)
		}
		result := exchange(t, path, r)
		if result.Error != "" {
			t.Fatalf("%s: %s", action, result.Error)
		}
		return result
	}
	call("exit", nil)
	fixture.mu.Lock()
	selected := fixture.selected
	fixture.mu.Unlock()
	if selected != "peer" {
		t.Fatal("remote exit selection failed")
	}
	ping := call("ping-start", nil).Job
	awaitCondition(t, func() bool { job, _ := server.job(ping.ID); return job.snapshot(0, false).Ping != nil })
	call("job-cancel", func(r *tailscaleRequest) { r.JobID = ping.ID })
	upload := call("file-create", func(r *tailscaleRequest) { r.Name = "send.txt"; r.Size = 5 }).Job
	call("file-chunk", func(r *tailscaleRequest) {
		r.JobID = upload.ID
		r.Data = base64.StdEncoding.EncodeToString([]byte("hello"))
	})
	call("file-commit", func(r *tailscaleRequest) { r.JobID = upload.ID })
	awaitCondition(t, func() bool { job, _ := server.job(upload.ID); return job.snapshot(0, false).Done })
	fixture.mu.Lock()
	received := string(fixture.received)
	fixture.mu.Unlock()
	if received != "hello" {
		t.Fatalf("remote send mismatch: %s", received)
	}
	download := call("file-open", func(r *tailscaleRequest) { r.Name = "received.txt" }).Job
	content := call("file-read", func(r *tailscaleRequest) { r.JobID = download.ID })
	if content.Data != "aGVsbG8=" {
		t.Fatal("remote download mismatch")
	}
	call("file-close", func(r *tailscaleRequest) { r.JobID = download.ID })
	session := call("ssh-start", func(r *tailscaleRequest) { r.Username = "tester"; r.TerminalType = "xterm-256color" }).Job
	awaitCondition(t, func() bool { job, _ := server.job(session.ID); return job.snapshot(0, false).Phase == "running" })
	call("ssh-resize", func(r *tailscaleRequest) { r.JobID = session.ID; r.Rows = 30; r.Columns = 100 })
	call("ssh-input", func(r *tailscaleRequest) {
		r.JobID = session.ID
		r.Data = base64.StdEncoding.EncodeToString([]byte("你好\n"))
	})
	awaitCondition(t, func() bool { job, _ := server.job(session.ID); return job.snapshot(0, false).Done })
	output := call("job", func(r *tailscaleRequest) { r.JobID = session.ID }).Job
	if output.Output != base64.StdEncoding.EncodeToString([]byte("你好\n")) || output.ExitCode != 3 || output.Signal != "TERM" {
		t.Fatalf("remote SSH result: %+v", output)
	}
	fixture.mu.Lock()
	start := fixture.sshStarted
	fixture.mu.Unlock()
	if start.PeerAddress != "100.100.100.1" || start.Username != "tester" || len(start.HostKeys) != 1 {
		t.Fatal("remote SSH start lost pinned keys/options")
	}
	close(fixture.stopped)
	awaitCondition(t, func() bool { return server.handle(tailscaleRequest{Action: "status"}).Generation != generation })
	stale := exchange(t, path, tailscaleRequest{Action: "exit", Generation: generation, Tag: "remote"})
	if stale.Error == "" {
		t.Fatal("stale remote command accepted")
	}
}
func TestRemoteRejectsInvalidCredential(t *testing.T) {
	_, url := startRemoteFixture(t)
	server, err := newRemoteTailscaleServer(t.TempDir(), url, "wrong")
	if err != nil {
		t.Fatal(err)
	}
	defer server.close()
	awaitCondition(t, func() bool { return server.handle(tailscaleRequest{Action: "status"}).Error != "" })
	if server.handle(tailscaleRequest{Action: "status"}).Ready {
		t.Fatal("unauthenticated remote is ready")
	}
}
func TestDownloadCancellationInterruptsBlockedReader(t *testing.T) {
	server, _, _ := testServer(t)
	job, err := server.newJob(tailscaleRequest{Tag: "test"}, "download")
	if err != nil {
		t.Fatal(err)
	}
	reader, writer := io.Pipe()
	defer writer.Close()
	job.mu.Lock()
	job.reader = reader
	job.mu.Unlock()
	done := make(chan struct{})
	go func() { defer close(done); _ = job.readChunk(tailscaleRequest{}, &tailscaleResponse{}) }()
	time.Sleep(10 * time.Millisecond)
	job.cancel()
	select {
	case <-done:
	case <-time.After(time.Second):
		t.Fatal("blocked download did not cancel")
	}
}
func TestTerminalOutputBoundedReplayAndNotifications(t *testing.T) {
	server, _, _ := testServer(t)
	job, _ := server.newJob(tailscaleRequest{Tag: "test"}, "ssh")
	job.appendOutput(bytes.Repeat([]byte("x"), terminalOutputLimit+20))
	job.appendOutput([]byte("\x1b]777;notify;Title;"))
	job.appendOutput([]byte("Body\a"))
	snapshot := job.snapshot(0, true)
	data, _ := base64.StdEncoding.DecodeString(snapshot.Output)
	if snapshot.OutputStart <= 0 || len(data) != tailscaleChunkSize || snapshot.Notice != "Title · Body" || snapshot.NoticeSerial != 1 {
		t.Fatalf("bad bounded replay/OSC: %+v", snapshot)
	}
	replay := job.snapshot(snapshot.OutputStart, true)
	if replay.Output != snapshot.Output {
		t.Fatal("output retry changed data")
	}
}

func TestRemoteTargetReusePreservesSessions(t *testing.T) {
	_, url := startRemoteFixture(t)
	dir := t.TempDir()
	if err := startRemoteControl(dir, url, "test-secret"); err != nil {
		t.Fatal(err)
	}
	defer stopRemoteControl()
	original := remoteControl.server
	awaitCondition(t, func() bool { return original.handle(tailscaleRequest{Action: "status"}).Ready })
	job, err := original.newJob(tailscaleRequest{Tag: "remote"}, "ssh")
	if err != nil {
		t.Fatal(err)
	}
	if err = startRemoteControl(dir, url, "test-secret"); err != nil {
		t.Fatal(err)
	}
	if remoteControl.server != original || job.snapshot(0, false).Done {
		t.Fatal("reopening target terminated its sessions")
	}
}
