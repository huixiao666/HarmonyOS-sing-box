package main

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"crypto/rand"
	"encoding/base64"
	"encoding/json"
	"io"
	"net"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/sagernet/sing-box/adapter"
	M "github.com/sagernet/sing/common/metadata"
	"golang.org/x/crypto/ssh"
)

func (p *testTailscaleEndpoint) StartTailscalePing(ctx context.Context, _ string, callback func(*adapter.TailscalePingResult)) error {
	callback(&adapter.TailscalePingResult{LatencyMs: 12, IsDirect: true, Endpoint: "127.0.0.1:1234"})
	<-ctx.Done()
	return ctx.Err()
}
func (p *testTailscaleEndpoint) SendTaildropFile(ctx context.Context, _ string, _ string, size int64, reader io.Reader, progress func(int64)) error {
	content, err := io.ReadAll(reader)
	if err != nil {
		return err
	}
	if err = ctx.Err(); err != nil {
		return err
	}
	p.mu.Lock()
	p.sent = bytes.Clone(content)
	p.mu.Unlock()
	progress(int64(len(content)))
	return nil
}
func (p *testTailscaleEndpoint) OpenTaildropFile(_ string) (io.ReadCloser, int64, error) {
	p.mu.Lock()
	defer p.mu.Unlock()
	return io.NopCloser(bytes.NewReader(p.sent)), int64(len(p.sent)), nil
}
func jobFixture(t *testing.T) (*tailscaleServer, *testTailscaleEndpoint, string) {
	server, provider, path := testServer(t)
	server.directory = filepath.Dir(path)
	server.snapshots["test"].UserGroups = []*adapter.TailscaleUserGroup{{Peers: []*adapter.TailscalePeer{{StableID: "peer", HostName: "peer", Online: true, CanReceiveFiles: true, TailscaleIPs: []string{"100.64.0.1"}}}}}
	return server, provider, path
}
func waitJob(t *testing.T, server *tailscaleServer, id string, predicate func(tailscaleJobSnapshot) bool) tailscaleJobSnapshot {
	t.Helper()
	deadline := time.Now().Add(3 * time.Second)
	for time.Now().Before(deadline) {
		job, err := server.job(id)
		if err != nil {
			t.Fatal(err)
		}
		snapshot := job.snapshot(0, true)
		if predicate(snapshot) {
			return snapshot
		}
		time.Sleep(5 * time.Millisecond)
	}
	t.Fatal("job did not reach expected state")
	return tailscaleJobSnapshot{}
}
func TestPingSessionCancellation(t *testing.T) {
	server, _, path := jobFixture(t)
	result := exchange(t, path, tailscaleRequest{Action: "ping-start", Generation: 42, Tag: "test", StableID: "peer"})
	if result.Error != "" || result.Job == nil {
		t.Fatalf("start ping: %+v", result)
	}
	waitJob(t, server, result.Job.ID, func(job tailscaleJobSnapshot) bool { return job.Ping != nil && len(job.History) == 1 })
	exchange(t, path, tailscaleRequest{Action: "job-cancel", Generation: 42, Tag: "test", JobID: result.Job.ID})
	job := waitJob(t, server, result.Job.ID, func(job tailscaleJobSnapshot) bool { return job.Done })
	if job.Error != "Cancelled" {
		t.Fatal(job.Error)
	}
}
func TestTaildropChunkedTransfer(t *testing.T) {
	server, provider, path := jobFixture(t)
	content := bytes.Repeat([]byte("binary\x00文件\xff"), 15000)
	created := exchange(t, path, tailscaleRequest{Action: "file-create", Generation: 42, Tag: "test", StableID: "peer", Name: "test.bin", Size: int64(len(content))})
	if created.Error != "" || created.Job == nil {
		t.Fatalf("create upload: %+v", created)
	}
	for offset := 0; offset < len(content); offset += tailscaleChunkSize {
		end := offset + tailscaleChunkSize
		if end > len(content) {
			end = len(content)
		}
		request := tailscaleRequest{Action: "file-chunk", Generation: 42, Tag: "test", JobID: created.Job.ID, Offset: int64(offset), Data: base64.StdEncoding.EncodeToString(content[offset:end])}
		result := exchange(t, path, request)
		if result.Error != "" {
			t.Fatal(result.Error)
		}
		if retry := exchange(t, path, request); retry.Error != "" {
			t.Fatalf("upload replay: %s", retry.Error)
		}
	}
	result := exchange(t, path, tailscaleRequest{Action: "file-commit", Generation: 42, Tag: "test", JobID: created.Job.ID})
	if result.Error != "" {
		t.Fatal(result.Error)
	}
	finished := waitJob(t, server, created.Job.ID, func(job tailscaleJobSnapshot) bool { return job.Done })
	if finished.Error != "" {
		t.Fatal(finished.Error)
	}
	provider.mu.Lock()
	sent := bytes.Clone(provider.sent)
	provider.mu.Unlock()
	if !bytes.Equal(content, sent) {
		t.Fatal("sent file differs from staged file")
	}
	download := exchange(t, path, tailscaleRequest{Action: "file-open", Generation: 42, Tag: "test", Name: "test.bin"})
	if download.Error != "" || download.Job == nil {
		t.Fatalf("open download: %+v", download)
	}
	var received []byte
	for int64(len(received)) < download.Job.Size {
		chunk := exchange(t, path, tailscaleRequest{Action: "file-read", Generation: 42, Tag: "test", JobID: download.Job.ID, Offset: int64(len(received))})
		if chunk.Error != "" {
			t.Fatal(chunk.Error)
		}
		retry := exchange(t, path, tailscaleRequest{Action: "file-read", Generation: 42, Tag: "test", JobID: download.Job.ID, Offset: int64(len(received))})
		if retry.Data != chunk.Data || retry.Offset != chunk.Offset {
			t.Fatal("download retry corrupted stream offset")
		}
		data, err := base64.StdEncoding.DecodeString(chunk.Data)
		if err != nil {
			t.Fatal(err)
		}
		if len(data) == 0 {
			t.Fatal("download ended early")
		}
		received = append(received, data...)
	}
	exchange(t, path, tailscaleRequest{Action: "file-close", Generation: 42, Tag: "test", JobID: download.Job.ID})
	if !bytes.Equal(content, received) {
		t.Fatal("downloaded file differs from sender content")
	}
	invalid := exchange(t, path, tailscaleRequest{Action: "file-create", Generation: 42, Tag: "test", StableID: "peer", Name: "../escape", Size: 1})
	if invalid.Error == "" {
		t.Fatal("accepted a path as file name")
	}
}

type testSSHDialer struct {
	adapter.Endpoint
	address string
}

func (d testSSHDialer) DialContext(ctx context.Context, _ string, _ M.Socksaddr) (net.Conn, error) {
	return (&net.Dialer{}).DialContext(ctx, "tcp", d.address)
}
func sshFixture(t *testing.T, validKey bool) (*tailscaleServer, string) {
	server, _, path := jobFixture(t)
	_, key, err := ed25519.GenerateKey(rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	signer, err := ssh.NewSignerFromKey(key)
	if err != nil {
		t.Fatal(err)
	}
	publicKey := signer.PublicKey()
	if !validKey {
		_, other, _ := ed25519.GenerateKey(rand.Reader)
		otherSigner, _ := ssh.NewSignerFromKey(other)
		publicKey = otherSigner.PublicKey()
	}
	server.snapshots["test"].UserGroups[0].Peers[0].SSHHostKeys = []string{string(ssh.MarshalAuthorizedKey(publicKey))}
	listener, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { listener.Close() })
	server.dialers = map[string]adapter.Endpoint{"test": testSSHDialer{address: listener.Addr().String()}}
	go func() {
		conn, err := listener.Accept()
		if err != nil {
			return
		}
		defer conn.Close()
		config := &ssh.ServerConfig{NoClientAuth: true, BannerCallback: func(ssh.ConnMetadata) string { return "Authorized test session" }}
		config.AddHostKey(signer)
		connection, channels, requests, err := ssh.NewServerConn(conn, config)
		if err != nil {
			return
		}
		defer connection.Close()
		go ssh.DiscardRequests(requests)
		for incoming := range channels {
			channel, requests, err := incoming.Accept()
			if err != nil {
				return
			}
			defer channel.Close()
			for request := range requests {
				if request.WantReply {
					request.Reply(true, nil)
				}
				if request.Type == "shell" {
					channel.Write([]byte("\x1b[32mready\x1b[0m\r\n"))
					buffer := make([]byte, 5)
					io.ReadFull(channel, buffer)
					channel.Write(buffer)
					channel.SendRequest("exit-status", false, ssh.Marshal(struct{ Status uint32 }{0}))
					return
				}
			}
		}
	}()
	return server, path
}
func TestSSHSessionAndPinnedHostKey(t *testing.T) {
	server, path := sshFixture(t, true)
	result := exchange(t, path, tailscaleRequest{Action: "ssh-start", Generation: 42, Tag: "test", StableID: "peer", Username: "root"})
	if result.Error != "" || result.Job == nil {
		t.Fatalf("start ssh: %+v", result)
	}
	waitJob(t, server, result.Job.ID, func(job tailscaleJobSnapshot) bool { return job.Phase == "running" })
	response := exchange(t, path, tailscaleRequest{Action: "ssh-input", Generation: 42, Tag: "test", JobID: result.Job.ID, Data: base64.StdEncoding.EncodeToString([]byte("hello"))})
	if response.Error != "" {
		t.Fatal(response.Error)
	}
	finished := waitJob(t, server, result.Job.ID, func(job tailscaleJobSnapshot) bool { return job.Done })
	output, _ := base64.StdEncoding.DecodeString(finished.Output)
	if finished.Error != "" || !bytes.Contains(output, []byte("hello")) || finished.Banner != "Authorized test session" {
		t.Fatalf("invalid session result: %+v", finished)
	}
}
func TestSSHRejectsDifferentHostKey(t *testing.T) {
	server, path := sshFixture(t, false)
	result := exchange(t, path, tailscaleRequest{Action: "ssh-start", Generation: 42, Tag: "test", StableID: "peer"})
	if result.Job == nil {
		t.Fatalf("start ssh: %+v", result)
	}
	finished := waitJob(t, server, result.Job.ID, func(job tailscaleJobSnapshot) bool { return job.Done })
	if !strings.Contains(finished.Error, "Untrusted SSH host key") {
		t.Fatal(finished.Error)
	}
}

type queuedEndpoint struct {
	*testTailscaleEndpoint
	active int
	peak   int
}

func (p *queuedEndpoint) SendTaildropFile(ctx context.Context, _ string, _ string, _ int64, _ io.Reader, _ func(int64)) error {
	p.mu.Lock()
	p.active++
	if p.active > p.peak {
		p.peak = p.active
	}
	p.mu.Unlock()
	<-ctx.Done()
	p.mu.Lock()
	p.active--
	p.mu.Unlock()
	return ctx.Err()
}
func TestSendQueueConcurrencyAndCancellation(t *testing.T) {
	server, provider, _ := jobFixture(t)
	queue := &queuedEndpoint{testTailscaleEndpoint: provider}
	server.mu.Lock()
	server.providers["test"] = queue
	server.mu.Unlock()
	var jobs []*tailscaleJob
	for i := 0; i < 8; i++ {
		job, err := server.createUpload(tailscaleRequest{Tag: "test", StableID: "peer", Name: "empty.txt"})
		if err != nil {
			t.Fatal(err)
		}
		if err = server.commitUpload(job); err != nil {
			t.Fatal(err)
		}
		jobs = append(jobs, job)
	}
	awaitCondition(t, func() bool { queue.mu.Lock(); defer queue.mu.Unlock(); return queue.active == 4 })
	queued := 0
	for _, job := range jobs {
		if job.snapshot(0, false).Phase == "queued" {
			queued++
		}
	}
	if queued != 4 {
		t.Fatalf("expected 4 queued files, got %d", queued)
	}
	for _, job := range jobs {
		job.cancel()
	}
	awaitCondition(t, func() bool { queue.mu.Lock(); defer queue.mu.Unlock(); return queue.active == 0 })
	queue.mu.Lock()
	peak := queue.peak
	queue.mu.Unlock()
	if peak > 4 {
		t.Fatalf("send concurrency exceeded limit: %d", peak)
	}
}

func TestMutationResponseDoesNotSerializeAllJobs(t *testing.T) {
	s, _, _ := jobFixture(t)
	for i := 0; i < 99; i++ {
		if _, err := s.newJob(tailscaleRequest{Tag: "test", Name: "example.txt"}, "send"); err != nil {
			t.Fatal(err)
		}
	}
	job, err := s.createUpload(tailscaleRequest{Tag: "test", StableID: "peer", Name: "example.txt", Size: 1})
	if err != nil {
		t.Fatal(err)
	}
	result := s.handle(tailscaleRequest{Action: "file-chunk", Tag: "test", Generation: 42, JobID: job.state.ID, Data: "YQ=="})
	if result.Error != "" || len(result.Jobs) > 0 || len(result.Endpoints) > 0 || !result.Busy {
		t.Fatalf("unexpected mutation snapshot: %+v", result)
	}
	payload, err := json.Marshal(result)
	if err != nil {
		t.Fatal(err)
	}
	t.Logf("100 jobs: file-chunk response is %d bytes", len(payload))
	if len(payload) > 2048 {
		t.Fatalf("mutation response scales with unrelated jobs: %d", len(payload))
	}
	status := s.handle(tailscaleRequest{Action: "status"})
	if len(status.Jobs) != 100 || len(status.Endpoints) != 1 {
		t.Fatal("status lost full snapshot")
	}
}
