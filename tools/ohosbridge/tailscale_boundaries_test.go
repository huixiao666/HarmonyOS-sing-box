package main

import (
	"bytes"
	"context"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"io"
	"net"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"testing"
	"time"
)

func requireTailscaleError(t *testing.T, result tailscaleResponse, want string) {
	t.Helper()
	if !strings.Contains(result.Error, want) {
		t.Fatalf("error = %q, want %q", result.Error, want)
	}
}

func TestTaildropUploadValidation(t *testing.T) {
	for _, test := range []struct {
		name string
		size int64
	}{
		{"normal.txt", -1}, {"../escape", 0}, {".", 0}, {"", 0},
	} {
		t.Run(fmt.Sprintf("metadata_%q_%d", test.name, test.size), func(t *testing.T) {
			_, _, socket := jobFixture(t)
			result := exchange(t, socket, tailscaleRequest{Action: "file-create", Generation: 42, Tag: "test", StableID: "peer", Name: test.name, Size: test.size})
			requireTailscaleError(t, result, "Invalid file metadata")
		})
	}
	for _, test := range []struct {
		name               string
		online, canReceive bool
	}{
		{"offline", false, true}, {"not_allowed", true, false},
	} {
		t.Run(test.name, func(t *testing.T) {
			server, _, _ := jobFixture(t)
			peer := server.snapshots["test"].UserGroups[0].Peers[0]
			peer.Online, peer.CanReceiveFiles = test.online, test.canReceive
			if _, err := server.createUpload(tailscaleRequest{Tag: "test", StableID: "peer", Name: "x"}); err == nil {
				t.Fatal("unavailable peer accepted upload")
			}
		})
	}
	for _, size := range []int{0, tailscaleChunkSize - 1, tailscaleChunkSize, tailscaleChunkSize + 1} {
		t.Run(fmt.Sprintf("chunk_%d", size), func(t *testing.T) {
			server, _, socket := jobFixture(t)
			created := exchange(t, socket, tailscaleRequest{Action: "file-create", Generation: 42, Tag: "test", StableID: "peer", Name: "chunk.bin", Size: int64(size)})
			if created.Error != "" || created.Job == nil {
				t.Fatalf("create: %+v", created)
			}
			job, _ := server.job(created.Job.ID)
			temporary := job.temporary
			request := tailscaleRequest{Action: "file-chunk", Generation: 42, Tag: "test", JobID: created.Job.ID, Data: base64.StdEncoding.EncodeToString(bytes.Repeat([]byte{0xFF}, size))}
			result := exchange(t, socket, request)
			if size > tailscaleChunkSize {
				requireTailscaleError(t, result, "Invalid file chunk")
				if result.Job.Progress != 0 {
					t.Fatal("rejected chunk changed progress")
				}
			} else if result.Error != "" || result.Job.Progress != int64(size) {
				t.Fatalf("boundary chunk: %+v", result)
			}
			job.cancel()
			if _, err := os.Stat(temporary); !os.IsNotExist(err) {
				t.Fatalf("cancel retained private staged file: %v", err)
			}
			if err := job.uploadChunk(request); err == nil {
				t.Fatal("cancelled upload accepted data")
			}
		})
	}
}

func TestTaildropOffsetsCommitAndDiskFailure(t *testing.T) {
	server, provider, socket := jobFixture(t)
	job, err := server.createUpload(tailscaleRequest{Tag: "test", StableID: "peer", Name: "x", Size: 3})
	if err != nil {
		t.Fatal(err)
	}
	request := tailscaleRequest{Action: "file-chunk", Generation: 42, Tag: "test", JobID: job.state.ID}
	for _, test := range []struct {
		offset     int64
		data, want string
	}{
		{0, "%", "Invalid file chunk"}, {-1, "YQ==", "File offset"}, {1, "YQ==", "File offset"}, {0, "YWJjZA==", "File offset"},
	} {
		request.Offset, request.Data = test.offset, test.data
		requireTailscaleError(t, exchange(t, socket, request), test.want)
	}
	if err := server.commitUpload(job); err == nil {
		t.Fatal("incomplete commit accepted")
	}
	request.Offset, request.Data = 0, "YWJj"
	if result := exchange(t, socket, request); result.Error != "" {
		t.Fatal(result.Error)
	}
	if result := exchange(t, socket, request); result.Error != "" || result.Job.Progress != 3 {
		t.Fatalf("identical retry: %+v", result)
	}
	request.Data = "eHl6"
	requireTailscaleError(t, exchange(t, socket, request), "does not match")
	if err := server.commitUpload(job); err != nil {
		t.Fatal(err)
	}
	waitJob(t, server, job.state.ID, func(s tailscaleJobSnapshot) bool { return s.Done })
	if err := server.commitUpload(job); err != nil {
		t.Fatalf("successful commit not idempotent: %v", err)
	}
	provider.mu.Lock()
	sent := bytes.Clone(provider.sent)
	provider.mu.Unlock()
	if string(sent) != "abc" {
		t.Fatalf("bad retry corrupted file: %q", sent)
	}
	empty, err := server.createUpload(tailscaleRequest{Tag: "test", StableID: "peer", Name: "empty", Size: 0})
	if err != nil {
		t.Fatal(err)
	}
	if err = server.commitUpload(empty); err != nil {
		t.Fatal(err)
	}
	state := waitJob(t, server, empty.state.ID, func(s tailscaleJobSnapshot) bool { return s.Done })
	if state.Error != "" || state.Progress != 0 {
		t.Fatalf("zero-byte upload: %+v", state)
	}
	// Real filesystem failure: staging path is a file, never touch the user's directory.
	blocked := t.TempDir()
	if err = os.WriteFile(filepath.Join(blocked, "ts-send"), []byte("occupied"), 0600); err != nil {
		t.Fatal(err)
	}
	server.directory = blocked
	if _, err = server.createUpload(tailscaleRequest{Tag: "test", StableID: "peer", Name: "x"}); err == nil {
		t.Fatal("staging failure hidden")
	}
}

func TestSessionIsolationAndSSHInputBounds(t *testing.T) {
	server, _, socket := jobFixture(t)
	job, err := server.newJob(tailscaleRequest{Tag: "test"}, "ssh")
	if err != nil {
		t.Fatal(err)
	}
	request := tailscaleRequest{Action: "ssh-input", Generation: 42, Tag: "test", JobID: job.state.ID, Data: "YQ=="}
	for _, test := range []struct {
		tag, id    string
		generation uint64
		want       string
	}{
		{"test", "missing", 42, "unavailable"}, {"other", job.state.ID, 42, "another endpoint"}, {"test", job.state.ID, 41, "Service changed"},
	} {
		r := request
		r.Tag, r.JobID, r.Generation = test.tag, test.id, test.generation
		requireTailscaleError(t, exchange(t, socket, r), test.want)
	}
	for _, data := range []string{"%", base64.StdEncoding.EncodeToString(make([]byte, tailscaleChunkSize+1))} {
		request.Data = data
		requireTailscaleError(t, exchange(t, socket, request), "Invalid terminal input")
	}
	for _, size := range []int{tailscaleChunkSize - 1, tailscaleChunkSize} {
		request.Data = base64.StdEncoding.EncodeToString(make([]byte, size))
		if result := exchange(t, socket, request); result.Error != "" {
			t.Fatal(result.Error)
		}
		if input := <-job.input; len(input) != size {
			t.Fatal("valid terminal input truncated")
		}
	}
	for len(job.input) < cap(job.input) {
		job.input <- []byte("queued")
	}
	request.Data = "YQ=="
	requireTailscaleError(t, exchange(t, socket, request), "busy")
	job.cancel() // Keep queue full so cancellation is the only selectable case.
	requireTailscaleError(t, exchange(t, socket, request), "ended")
	other, err := server.newJob(tailscaleRequest{Tag: "test"}, "ping")
	if err != nil {
		t.Fatal(err)
	}
	request.JobID = other.state.ID
	requireTailscaleError(t, exchange(t, socket, request), "Not an SSH")
	request.Action = "file-close"
	requireTailscaleError(t, exchange(t, socket, request), "Not a download")
	request.Action = "job-dismiss"
	requireTailscaleError(t, exchange(t, socket, request), "Cancel the session")
	other.cancel()
	if result := exchange(t, socket, request); result.Error != "" {
		t.Fatal(result.Error)
	}
	if _, err = server.job(other.state.ID); err == nil {
		t.Fatal("dismissed job retained")
	}
}

func TestSSHResizeDecisionBoundaries(t *testing.T) {
	server, _, socket := jobFixture(t)
	job, err := server.newJob(tailscaleRequest{Tag: "test"}, "ssh")
	if err != nil {
		t.Fatal(err)
	}
	request := tailscaleRequest{Action: "ssh-resize", Generation: 42, Tag: "test", JobID: job.state.ID, Rows: 24, Columns: 80}
	requireTailscaleError(t, exchange(t, socket, request), "not ready")
	resizes := make(chan [2]int, 8)
	job.mu.Lock()
	job.resize = func(rows, cols int) error { resizes <- [2]int{rows, cols}; return nil }
	job.mu.Unlock()
	// Mutate one factor at a time: each OR operand can independently reject.
	for _, size := range [][2]int{{0, 80}, {1001, 80}, {24, 0}, {24, 1001}, {-1, 80}, {24, -1}} {
		request.Rows, request.Columns = size[0], size[1]
		requireTailscaleError(t, exchange(t, socket, request), "Invalid terminal size")
	}
	for _, size := range [][2]int{{1, 1}, {1000, 1000}} {
		request.Rows, request.Columns = size[0], size[1]
		if result := exchange(t, socket, request); result.Error != "" {
			t.Fatal(result.Error)
		}
	}
	for _, want := range [][2]int{{1, 1}, {1000, 1000}} {
		select {
		case got := <-resizes:
			if got != want {
				t.Fatalf("resize = %v, want %v", got, want)
			}
		default:
			t.Fatal("valid resize did not reach SSH")
		}
	}
	if len(resizes) != 0 {
		t.Fatal("invalid resize reached SSH")
	}
}

func TestSessionLimitsAndHistoryEviction(t *testing.T) {
	for _, test := range []struct {
		kind  string
		limit int
	}{{"ssh", 32}, {"send", 128}, {"download", 8}} {
		t.Run(test.kind, func(t *testing.T) {
			server, _, _ := jobFixture(t)
			var first *tailscaleJob
			for i := 0; i < test.limit; i++ {
				job, err := server.newJob(tailscaleRequest{Tag: "test"}, test.kind)
				if err != nil {
					t.Fatal(err)
				}
				if i == 0 {
					first = job
				}
			}
			if _, err := server.newJob(tailscaleRequest{Tag: "test"}, test.kind); err == nil {
				t.Fatal("session limit not enforced")
			}
			first.cancel()
			if _, err := server.newJob(tailscaleRequest{Tag: "test"}, test.kind); err != nil {
				t.Fatalf("finished session still counted: %v", err)
			}
		})
	}
	server, _, _ := jobFixture(t)
	active, err := server.newJob(tailscaleRequest{Tag: "test"}, "ping")
	if err != nil {
		t.Fatal(err)
	}
	var oldest string
	for i := 0; i < 159; i++ {
		job, err := server.newJob(tailscaleRequest{Tag: "test"}, "ping")
		if err != nil {
			t.Fatal(err)
		}
		job.state.CreatedAt = int64(i + 1)
		job.finish(nil)
		if i == 0 {
			oldest = job.state.ID
		}
	}
	if _, err = server.newJob(tailscaleRequest{Tag: "test"}, "ping"); err != nil {
		t.Fatal(err)
	}
	if len(server.jobs) != 160 {
		t.Fatal("history is not bounded")
	}
	if _, err = server.job(oldest); err == nil {
		t.Fatal("oldest finished job not evicted")
	}
	if _, err = server.job(active.state.ID); err != nil {
		t.Fatal("active session evicted")
	}
	server.close()
	if _, err = server.newJob(tailscaleRequest{}, "ping"); err == nil {
		t.Fatal("closed service created a session")
	}
}

// Host ST: use the real Unix listener/JSON framing and OS socket permissions.
// Endpoint operations remain fakes; this is not a real tailnet/device test.
func TestControlSocketProtocolErrorsAndRecovery(t *testing.T) {
	_, _, socket := jobFixture(t)
	for _, test := range []struct {
		name, payload string
		oversize      bool
	}{
		{"malformed", "{\n", false}, {"oversized", strings.Repeat("x", 256*1024) + "\n", true},
	} {
		t.Run(test.name, func(t *testing.T) {
			conn, err := net.Dial("unix", socket)
			if err != nil {
				t.Fatal(err)
			}
			defer conn.Close()
			conn.SetDeadline(time.Now().Add(time.Second))
			_, _ = io.WriteString(conn, test.payload)
			var response tailscaleResponse
			err = json.NewDecoder(conn).Decode(&response)
			if test.oversize {
				if err == nil {
					t.Fatal("oversized frame accepted")
				}
				if timeout, ok := err.(net.Error); ok && timeout.Timeout() {
					t.Fatal("oversized frame hung until client timeout")
				}
			} else if err != nil || response.Error != "Invalid Tailscale request" {
				t.Fatalf("malformed request: %+v, %v", response, err)
			}
			if healthy := exchange(t, socket, tailscaleRequest{Action: "status"}); !healthy.Ready {
				t.Fatal("bad client broke server")
			}
		})
	}
	requireTailscaleError(t, exchange(t, socket, tailscaleRequest{Action: "unknown", Tag: "test", Generation: 42}), "Unknown Tailscale action")
	requireTailscaleError(t, exchange(t, socket, tailscaleRequest{Action: "inbox", Tag: "missing", Generation: 42}), "unavailable")
	directory := t.TempDir()
	control, err := newTailscaleControl(context.Background(), nil, directory, true)
	if err != nil {
		t.Fatal(err)
	}
	defer control.close()
	info, err := os.Stat(filepath.Join(directory, "ts.sock"))
	if err != nil {
		t.Fatal(err)
	}
	// Windows does not apply Unix socket permission bits (Mode().Perm() reports 0666).
	if runtime.GOOS != "windows" && info.Mode().Perm() != 0600 {
		t.Fatalf("private socket permissions: %v", info.Mode())
	}
	if _, err = newTailscaleControl(context.Background(), nil, directory, true); err == nil {
		t.Fatal("second core replaced live socket")
	}
	if result := exchange(t, filepath.Join(directory, "ts.sock"), tailscaleRequest{Action: "status"}); result.Generation != control.generation {
		t.Fatal("collision damaged original server")
	}
}

func TestSSHInputRejectsEndedSession(t *testing.T) {
	server, _, _ := jobFixture(t)
	job, err := server.newJob(tailscaleRequest{Tag: "test"}, "ssh")
	if err != nil {
		t.Fatal(err)
	}
	job.cancel()
	// An empty input queue is writable even after context cancellation. A select
	// must not randomly choose that send over the already-cancelled context.
	for i := 0; i < 64; i++ {
		result := server.handle(tailscaleRequest{Action: "ssh-input", Generation: 42, Tag: "test", JobID: job.state.ID, Data: "YQ=="})
		requireTailscaleError(t, result, "SSH session ended")
	}
	if len(job.input) != 0 {
		t.Fatal("ended SSH retained terminal input")
	}
}

type failingTaildropEndpoint struct{ *testTailscaleEndpoint }

func (p *failingTaildropEndpoint) OpenTaildropFile(string) (io.ReadCloser, int64, error) {
	return nil, 0, fmt.Errorf("file disappeared")
}
func (p *failingTaildropEndpoint) SendTaildropFile(context.Context, string, string, int64, io.Reader, func(int64)) error {
	return fmt.Errorf("peer disconnected")
}
func TestTaildropEndpointAndDownloadErrors(t *testing.T) {
	server, provider, socket := jobFixture(t)
	server.mu.Lock()
	server.providers["test"] = &failingTaildropEndpoint{provider}
	server.mu.Unlock()
	requireTailscaleError(t, exchange(t, socket, tailscaleRequest{Action: "file-open", Generation: 42, Tag: "test", Name: "gone"}), "file disappeared")
	job, err := server.createUpload(tailscaleRequest{Tag: "test", StableID: "peer", Name: "empty"})
	if err != nil {
		t.Fatal(err)
	}
	temporary := job.temporary
	if err = server.commitUpload(job); err != nil {
		t.Fatal(err)
	}
	state := waitJob(t, server, job.state.ID, func(s tailscaleJobSnapshot) bool { return s.Done })
	if state.Error != "peer disconnected" {
		t.Fatalf("send error hidden: %+v", state)
	}
	if _, err = os.Stat(temporary); !os.IsNotExist(err) {
		t.Fatal("failed send retained staged file")
	}
	if err = server.commitUpload(job); err == nil {
		t.Fatal("failed send treated as successful replay")
	}
	// The endpoint can disappear after staging and before the queued transfer starts.
	job, err = server.createUpload(tailscaleRequest{Tag: "test", StableID: "peer", Name: "lost"})
	if err != nil {
		t.Fatal(err)
	}
	server.mu.Lock()
	delete(server.providers, "test")
	server.mu.Unlock()
	if err = server.commitUpload(job); err != nil {
		t.Fatal(err)
	}
	state = waitJob(t, server, job.state.ID, func(s tailscaleJobSnapshot) bool { return s.Done })
	if state.Error != "Endpoint disconnected" {
		t.Fatalf("lost endpoint error: %+v", state)
	}
	download, err := server.newJob(tailscaleRequest{Tag: "test", Size: 3}, "download")
	if err != nil {
		t.Fatal(err)
	}
	download.reader = io.NopCloser(strings.NewReader("abc"))
	for _, offset := range []int64{-1, 1, 4} {
		if err = download.readChunk(tailscaleRequest{Offset: offset}, &tailscaleResponse{}); err == nil {
			t.Fatal("out of order download read accepted")
		}
	}
	var result tailscaleResponse
	if err = download.readChunk(tailscaleRequest{}, &result); err != nil || result.Offset != 3 || result.Data != "YWJj" {
		t.Fatalf("download: %+v, %v", result, err)
	}
	if err = download.readChunk(tailscaleRequest{Offset: 3}, &result); err != nil || result.Data != "" || result.Offset != 3 {
		t.Fatalf("EOF: %+v, %v", result, err)
	}
	download.cancel()
	if err = download.readChunk(tailscaleRequest{Offset: 3}, &result); err == nil {
		t.Fatal("cancelled download continued reading")
	}
}
