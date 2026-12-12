package main

import (
	"bytes"
	"context"
	"crypto/rand"
	"encoding/base64"
	"encoding/hex"
	"errors"
	"io"
	"net"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"sync"
	"time"

	"github.com/sagernet/sing-box/adapter"
	M "github.com/sagernet/sing/common/metadata"
	"golang.org/x/crypto/ssh"
)

const tailscaleChunkSize = 64 * 1024
const terminalOutputLimit = 1024 * 1024

type tailscaleJobSnapshot struct {
	ID           string
	Tag          string
	GroupID      string
	Kind         string
	Name         string
	PeerName     string
	PeerID       string
	Username     string
	TerminalType string
	Phase        string
	Error        string
	Banner       string
	Done         bool
	Size         int64
	Progress     int64
	CreatedAt    int64
	ExitCode     int
	Signal       string
	Ping         *adapter.TailscalePingResult
	History      []float64
	Output       string
	OutputStart  int64
	OutputEnd    int64
	Notice       string
	NoticeSerial int64
	LastViewedAt int64
}

type tailscaleJob struct {
	mu             sync.Mutex
	readMu         sync.Mutex
	lastReadOffset int64
	lastReadData   []byte
	oscPending     string
	state          tailscaleJobSnapshot
	ctx            context.Context
	stop           context.CancelFunc
	input          chan []byte
	sshSession     *ssh.Session
	resize         func(int, int) error
	connection     io.Closer
	file           *os.File
	reader         io.ReadCloser
	temporary      string
	output         []byte
	outputEnd      int64
}

func (j *tailscaleJob) snapshot(offset int64, includeOutput bool) tailscaleJobSnapshot {
	j.mu.Lock()
	defer j.mu.Unlock()
	result := j.state
	result.History = append([]float64(nil), j.state.History...)
	if includeOutput {
		start := j.outputEnd - int64(len(j.output))
		if offset < start {
			offset = start
		}
		if offset > j.outputEnd {
			offset = j.outputEnd
		}
		end := offset + tailscaleChunkSize
		if end > j.outputEnd {
			end = j.outputEnd
		}
		result.OutputStart = offset
		result.OutputEnd = end
		result.Output = base64.StdEncoding.EncodeToString(j.output[offset-start : end-start])
	}
	return result
}

func (j *tailscaleJob) appendOutput(content []byte) {
	j.mu.Lock()
	defer j.mu.Unlock()
	j.parseNotices(content)
	j.output = append(j.output, content...)
	j.outputEnd += int64(len(content))
	if len(j.output) > terminalOutputLimit {
		j.output = bytes.Clone(j.output[len(j.output)-terminalOutputLimit:])
	}
}

func (j *tailscaleJob) finish(err error) {
	j.mu.Lock()
	if j.state.Done {
		j.mu.Unlock()
		return
	}
	j.state.Done = true
	j.state.Phase = "finished"
	if err != nil {
		j.state.Error = err.Error()
		if errors.Is(err, context.Canceled) {
			j.state.Error = "Cancelled"
		}
	}
	file, reader, connection, path := j.file, j.reader, j.connection, j.temporary
	j.file = nil
	j.reader = nil
	j.connection = nil
	j.mu.Unlock()
	j.stop()
	if connection != nil {
		connection.Close()
	}
	if file != nil {
		file.Close()
	}
	if reader != nil {
		reader.Close()
	}
	if path != "" {
		os.Remove(path)
	}
}

func (j *tailscaleJob) cancel() { j.finish(context.Canceled) }

func (s *tailscaleServer) newJob(request tailscaleRequest, kind string) (*tailscaleJob, error) {
	id := make([]byte, 16)
	if _, err := rand.Read(id); err != nil {
		return nil, err
	}
	ctx, cancel := context.WithCancel(s.ctx)
	job := &tailscaleJob{ctx: ctx, stop: cancel, input: make(chan []byte, 32), state: tailscaleJobSnapshot{
		ID: hex.EncodeToString(id), Tag: request.Tag, GroupID: request.GroupID, Kind: kind, Name: request.Name,
		PeerID: request.StableID, Phase: "starting", CreatedAt: time.Now().UnixMilli(), Size: request.Size,
	}}
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.closed {
		cancel()
		return nil, errors.New("Tailscale service stopped")
	}
	if s.jobs == nil {
		s.jobs = make(map[string]*tailscaleJob)
	}
	active := 0
	limit := 32
	if kind == "send" {
		limit = 128
	}
	if kind == "download" {
		limit = 8
	}
	for _, existing := range s.jobs {
		state := existing.snapshot(0, false)
		if !state.Done && state.Kind == kind {
			active++
		}
	}
	if active >= limit {
		cancel()
		return nil, errors.New("Too many active Tailscale sessions of this type")
	}
	if s.sendSlots == nil {
		s.sendSlots = make(chan struct{}, 4)
	}
	// Retain a bounded history; active jobs are never evicted.
	if len(s.jobs) >= 160 {
		var oldestID string
		var oldest int64
		for id, existing := range s.jobs {
			state := existing.snapshot(0, false)
			if state.Done && (oldestID == "" || state.CreatedAt < oldest) {
				oldestID = id
				oldest = state.CreatedAt
			}
		}
		if oldestID != "" {
			delete(s.jobs, oldestID)
		}
	}
	s.jobs[job.state.ID] = job
	// An incomplete UI upload must not retain a private file indefinitely.
	if kind == "send" {
		go func() {
			timer := time.NewTimer(10 * time.Minute)
			defer timer.Stop()
			select {
			case <-ctx.Done():
			case <-timer.C:
				job.mu.Lock()
				uploading := job.state.Phase == "uploading"
				job.mu.Unlock()
				if uploading {
					job.cancel()
				}
			}
		}()
	}
	return job, nil
}

func (s *tailscaleServer) job(id string) (*tailscaleJob, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	job := s.jobs[id]
	if job == nil {
		return nil, errors.New("Tailscale session is unavailable")
	}
	return job, nil
}

func (s *tailscaleServer) findPeer(tag, id string) (*adapter.TailscalePeer, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	status := s.snapshots[tag]
	if status != nil {
		for _, group := range status.UserGroups {
			for _, peer := range group.Peers {
				if peer.StableID == id {
					return peer, nil
				}
			}
		}
	}
	return nil, errors.New("Peer is no longer available")
}

func (s *tailscaleServer) subscribeInbox(tag string) {
	err := s.provider(tag).SubscribeTaildropInbox(s.ctx, func(inbox *adapter.TaildropInbox) {
		s.mu.Lock()
		defer s.mu.Unlock()
		if !s.closed {
			s.inboxes[tag] = inbox
		}
	})
	if err != nil && s.ctx.Err() == nil {
		s.mu.Lock()
		if s.inboxes[tag] == nil {
			s.inboxes[tag] = &adapter.TaildropInbox{}
		}
		s.mu.Unlock()
	}
}

func (s *tailscaleServer) handleSession(request tailscaleRequest, result *tailscaleResponse) bool {
	var err error
	var job *tailscaleJob
	provider := s.provider(request.Tag)
	switch request.Action {
	case "job", "job-cancel", "job-dismiss", "ssh-input", "ssh-resize", "file-chunk", "file-commit", "file-read", "file-close":
		job, err = s.job(request.JobID)
		if err == nil && job.snapshot(0, false).Tag != request.Tag {
			err = errors.New("Session belongs to another endpoint")
		}
		if err == nil {
			err = s.handleJob(request, job, result)
		}
	case "ping-start", "ssh-start", "file-create", "file-open", "inbox", "inbox-read", "file-delete", "receive-cancel":
		if provider == nil {
			err = errors.New("Tailscale endpoint is unavailable")
			break
		}
		switch request.Action {
		case "ping-start":
			job, err = s.startPing(request, provider)
		case "ssh-start":
			job, err = s.startSSH(request)
		case "file-create":
			job, err = s.createUpload(request)
		case "file-open":
			job, err = s.openDownload(request, provider)
		case "inbox":
			s.mu.Lock()
			result.Inbox = s.inboxes[request.Tag]
			s.mu.Unlock()
		case "inbox-read":
			err = provider.MarkTaildropInboxRead()
		case "file-delete":
			err = provider.DeleteTaildropFile(request.Name)
		case "receive-cancel":
			err = provider.CancelTaildropReceiving(request.SenderID, request.Name)
		}
	default:
		return false
	}
	if job != nil {
		snapshot := job.snapshot(request.Offset, request.Action == "job")
		result.Job = &snapshot
	}
	if err != nil {
		result.Error = err.Error()
	}
	return true
}

func (s *tailscaleServer) handleJob(request tailscaleRequest, job *tailscaleJob, result *tailscaleResponse) error {
	switch request.Action {
	case "job":
		job.mu.Lock()
		job.state.LastViewedAt = time.Now().UnixMilli()
		job.mu.Unlock()
		return nil
	case "job-cancel":
		job.cancel()
	case "file-close":
		if job.snapshot(0, false).Kind != "download" {
			return errors.New("Not a download")
		}
		job.finish(nil)
		s.mu.Lock()
		delete(s.jobs, request.JobID)
		s.mu.Unlock()
	case "job-dismiss":
		if !job.snapshot(0, false).Done {
			return errors.New("Cancel the session before removing it")
		}
		s.mu.Lock()
		delete(s.jobs, request.JobID)
		s.mu.Unlock()
	case "ssh-input":
		if job.snapshot(0, false).Kind != "ssh" {
			return errors.New("Not an SSH session")
		}
		content, err := base64.StdEncoding.DecodeString(request.Data)
		if err != nil || len(content) > tailscaleChunkSize {
			return errors.New("Invalid terminal input")
		}
		// A cancelled context and a writable queue are both selectable. Reject an
		// already-ended session before select, rather than randomly enqueue input.
		if job.ctx.Err() != nil {
			return errors.New("SSH session ended")
		}
		select {
		case <-job.ctx.Done():
			return errors.New("SSH session ended")
		case job.input <- content:
		default:
			return errors.New("Terminal input is busy; retry")
		}
	case "ssh-resize":
		if job.snapshot(0, false).Kind != "ssh" {
			return errors.New("Not an SSH session")
		}
		if request.Rows < 1 || request.Rows > 1000 || request.Columns < 1 || request.Columns > 1000 {
			return errors.New("Invalid terminal size")
		}
		job.mu.Lock()
		resize := job.resize
		job.mu.Unlock()
		if resize == nil {
			return errors.New("SSH session is not ready")
		}
		return resize(request.Rows, request.Columns)
	case "file-chunk":
		return job.uploadChunk(request)
	case "file-commit":
		return s.commitUpload(job)
	case "file-read":
		return job.readChunk(request, result)
	}
	return nil
}

func (s *tailscaleServer) startPing(request tailscaleRequest, provider adapter.TailscaleEndpoint) (*tailscaleJob, error) {
	peer, err := s.findPeer(request.Tag, request.StableID)
	if err != nil {
		return nil, err
	}
	if len(peer.TailscaleIPs) == 0 {
		return nil, errors.New("Peer has no Tailscale address")
	}
	job, err := s.newJob(request, "ping")
	if err != nil {
		return nil, err
	}
	job.mu.Lock()
	job.state.Name = peer.HostName
	job.state.Phase = "running"
	job.mu.Unlock()
	go func() {
		err := provider.StartTailscalePing(job.ctx, peer.TailscaleIPs[0], func(result *adapter.TailscalePingResult) {
			job.mu.Lock()
			defer job.mu.Unlock()
			job.state.Ping = result
			if result.Error == "" {
				job.state.History = append(job.state.History, result.LatencyMs)
				if len(job.state.History) > 30 {
					job.state.History = job.state.History[len(job.state.History)-30:]
				}
			}
		})
		job.finish(err)
	}()
	return job, nil
}

func (s *tailscaleServer) createUpload(request tailscaleRequest) (*tailscaleJob, error) {
	peer, err := s.findPeer(request.Tag, request.StableID)
	if err != nil {
		return nil, err
	}
	if !peer.CanReceiveFiles || !peer.Online {
		return nil, errors.New("Peer cannot receive files")
	}
	if request.Size < 0 || filepath.Base(request.Name) != request.Name || request.Name == "." || request.Name == "" {
		return nil, errors.New("Invalid file metadata")
	}
	job, err := s.newJob(request, "send")
	if err != nil {
		return nil, err
	}
	directory := filepath.Join(s.directory, "ts-send")
	if err = os.MkdirAll(directory, 0700); err != nil {
		job.finish(err)
		return nil, err
	}
	file, err := os.CreateTemp(directory, "upload-")
	if err != nil {
		job.finish(err)
		return nil, err
	}
	job.mu.Lock()
	if job.state.Done {
		job.mu.Unlock()
		file.Close()
		os.Remove(file.Name())
		return nil, context.Canceled
	}
	job.file = file
	job.temporary = file.Name()
	job.state.Phase = "uploading"
	job.state.PeerName = peer.HostName
	job.mu.Unlock()
	return job, nil
}

func (j *tailscaleJob) uploadChunk(request tailscaleRequest) error {
	content, err := base64.StdEncoding.DecodeString(request.Data)
	if err != nil || len(content) > tailscaleChunkSize {
		return errors.New("Invalid file chunk")
	}
	j.mu.Lock()
	defer j.mu.Unlock()
	if j.state.Phase != "uploading" || j.file == nil {
		return errors.New("Upload is no longer active")
	}
	if request.Offset >= 0 && request.Offset < j.state.Progress && request.Offset+int64(len(content)) <= j.state.Progress {
		previous := make([]byte, len(content))
		n, err := j.file.ReadAt(previous, request.Offset)
		if err == nil && n == len(content) && bytes.Equal(previous, content) {
			return nil
		}
		return errors.New("Retried file chunk does not match staged content")
	}
	if request.Offset != j.state.Progress || request.Offset+int64(len(content)) > j.state.Size {
		return errors.New("File offset does not match upload")
	}
	n, err := j.file.Write(content)
	j.state.Progress += int64(n)
	return err
}

func (s *tailscaleServer) commitUpload(job *tailscaleJob) error {
	job.mu.Lock()
	if job.state.Phase == "queued" || job.state.Phase == "sending" || (job.state.Done && job.state.Error == "") {
		job.mu.Unlock()
		return nil
	}
	if job.file == nil || job.state.Phase != "uploading" || job.state.Progress != job.state.Size {
		job.mu.Unlock()
		return errors.New("File upload is incomplete")
	}
	if _, err := job.file.Seek(0, io.SeekStart); err != nil {
		job.mu.Unlock()
		return err
	}
	job.state.Phase = "queued"
	job.state.Progress = 0
	state, file := job.state, job.file
	job.mu.Unlock()
	go func() {
		select {
		case s.sendSlots <- struct{}{}:
		case <-job.ctx.Done():
			return
		}
		defer func() { <-s.sendSlots }()
		job.mu.Lock()
		if job.state.Done {
			job.mu.Unlock()
			return
		}
		job.state.Phase = "sending"
		job.mu.Unlock()
		provider := s.provider(state.Tag)
		if provider == nil {
			job.finish(errors.New("Endpoint disconnected"))
			return
		}
		err := provider.SendTaildropFile(job.ctx, state.PeerID, state.Name, state.Size, file, func(sent int64) {
			job.mu.Lock()
			job.state.Progress = sent
			job.mu.Unlock()
		})
		job.finish(err)
	}()
	return nil
}

func (s *tailscaleServer) openDownload(request tailscaleRequest, provider adapter.TailscaleEndpoint) (*tailscaleJob, error) {
	reader, size, err := provider.OpenTaildropFile(request.Name)
	if err != nil {
		return nil, err
	}
	request.Size = size
	job, err := s.newJob(request, "download")
	if err != nil {
		reader.Close()
		return nil, err
	}
	job.mu.Lock()
	if job.state.Done {
		job.mu.Unlock()
		reader.Close()
		return nil, context.Canceled
	}
	job.reader = reader
	job.state.Phase = "reading"
	job.mu.Unlock()
	return job, nil
}

func (j *tailscaleJob) readChunk(request tailscaleRequest, result *tailscaleResponse) error {
	j.readMu.Lock()
	defer j.readMu.Unlock()
	j.mu.Lock()
	if len(j.lastReadData) > 0 && request.Offset == j.lastReadOffset {
		result.Data = base64.StdEncoding.EncodeToString(j.lastReadData)
		result.Offset = request.Offset + int64(len(j.lastReadData))
		result.Size = j.state.Size
		j.mu.Unlock()
		return nil
	}
	if j.reader == nil || j.state.Done || request.Offset != j.state.Progress {
		j.mu.Unlock()
		return errors.New("Download is no longer at this offset")
	}
	reader := j.reader
	j.mu.Unlock()
	content := make([]byte, tailscaleChunkSize)
	n, err := reader.Read(content)
	if err != nil && err != io.EOF {
		return err
	}
	j.mu.Lock()
	defer j.mu.Unlock()
	if j.state.Done {
		return context.Canceled
	}
	j.lastReadOffset = request.Offset
	j.lastReadData = content[:n]
	j.state.Progress += int64(n)
	result.Data = base64.StdEncoding.EncodeToString(content[:n])
	result.Offset = j.state.Progress
	result.Size = j.state.Size
	return nil
}

func (s *tailscaleServer) startSSH(request tailscaleRequest) (*tailscaleJob, error) {
	peer, err := s.findPeer(request.Tag, request.StableID)
	if err != nil {
		return nil, err
	}
	if len(peer.SSHHostKeys) == 0 || len(peer.TailscaleIPs) == 0 {
		return nil, errors.New("Peer does not advertise Tailscale SSH")
	}
	var keys []ssh.PublicKey
	for _, line := range peer.SSHHostKeys {
		key, _, _, _, err := ssh.ParseAuthorizedKey([]byte(line))
		if err != nil {
			return nil, errors.New("Invalid peer SSH host key")
		}
		keys = append(keys, key)
	}
	if request.Username == "" {
		request.Username = "root"
	}
	if request.TerminalType == "" {
		request.TerminalType = "xterm-256color"
	}
	if request.Columns < 1 {
		request.Columns = 80
	}
	if request.Rows < 1 {
		request.Rows = 24
	}
	if request.Columns > 1000 || request.Rows > 1000 {
		return nil, errors.New("Invalid terminal size")
	}
	job, err := s.newJob(request, "ssh")
	if err != nil {
		return nil, err
	}
	job.mu.Lock()
	job.state.Name = peer.HostName
	job.state.Username = request.Username
	job.state.TerminalType = request.TerminalType
	job.mu.Unlock()
	if s.remoteClient != nil {
		go s.runRemoteSSH(job, request, peer)
	} else {
		go s.runSSH(job, request, peer, keys)
	}
	return job, nil
}

func (s *tailscaleServer) runSSH(job *tailscaleJob, request tailscaleRequest, peer *adapter.TailscalePeer, keys []ssh.PublicKey) {
	conn, err := s.dialers[request.Tag].DialContext(job.ctx, "tcp", M.ParseSocksaddrHostPort(peer.TailscaleIPs[0], 22))
	if err != nil {
		job.finish(err)
		return
	}
	job.mu.Lock()
	if job.state.Done {
		job.mu.Unlock()
		conn.Close()
		return
	}
	job.connection = conn
	job.mu.Unlock()
	// Context cancellation also interrupts an SSH handshake waiting for approval.
	go func() { <-job.ctx.Done(); conn.Close() }()
	conn.SetDeadline(time.Now().Add(10 * time.Minute))
	config := &ssh.ClientConfig{User: request.Username,
		BannerCallback: func(message string) error { job.mu.Lock(); job.state.Banner = message; job.mu.Unlock(); return nil },
		HostKeyCallback: func(_ string, _ net.Addr, key ssh.PublicKey) error {
			for _, expected := range keys {
				if bytes.Equal(expected.Marshal(), key.Marshal()) {
					return nil
				}
			}
			return errors.New("Untrusted SSH host key")
		},
	}
	clientConn, channels, requests, err := ssh.NewClientConn(conn, conn.RemoteAddr().String(), config)
	if err != nil {
		job.finish(err)
		return
	}
	conn.SetDeadline(time.Time{})
	client := ssh.NewClient(clientConn, channels, requests)
	defer client.Close()
	session, err := client.NewSession()
	if err != nil {
		job.finish(err)
		return
	}
	defer session.Close()
	input, err := session.StdinPipe()
	if err != nil {
		job.finish(err)
		return
	}
	session.Stdout = jobWriter{job}
	session.Stderr = jobWriter{job}
	if err = session.RequestPty(request.TerminalType, request.Rows, request.Columns, ssh.TerminalModes{ssh.ECHO: 1}); err != nil {
		job.finish(err)
		return
	}
	if err = session.Shell(); err != nil {
		job.finish(err)
		return
	}
	job.mu.Lock()
	if job.state.Done {
		job.mu.Unlock()
		return
	}
	job.sshSession = session
	job.resize = session.WindowChange
	job.state.Phase = "running"
	job.mu.Unlock()
	go func() {
		for {
			select {
			case <-job.ctx.Done():
				return
			case content := <-job.input:
				if _, err := input.Write(content); err != nil {
					job.finish(err)
					return
				}
			}
		}
	}()
	err = session.Wait()
	job.mu.Lock()
	if exit, ok := err.(*ssh.ExitError); ok {
		job.state.ExitCode = exit.ExitStatus()
		job.state.Signal = exit.Signal()
	}
	job.mu.Unlock()
	job.finish(err)
}

type jobWriter struct{ job *tailscaleJob }

func (w jobWriter) Write(content []byte) (int, error) {
	w.job.appendOutput(content)
	return len(content), nil
}

// Stable ordering keeps finished transfers and multiple terminals usable across refreshes.
func sortTailscaleJobs(jobs []tailscaleJobSnapshot) {
	sort.Slice(jobs, func(a, b int) bool { return jobs[a].CreatedAt < jobs[b].CreatedAt })
}

// OSC 9 and OSC 777 notifications are observed even while the Web terminal is closed.
// Output still reaches the terminal unchanged. Incomplete escape sequences are bounded.
func (j *tailscaleJob) parseNotices(content []byte) {
	pending := j.oscPending + string(content)
	j.oscPending = ""
	for {
		begin := strings.Index(pending, "\x1b]")
		if begin < 0 {
			if strings.HasSuffix(pending, "\x1b") {
				j.oscPending = "\x1b"
			}
			return
		}
		pending = pending[begin+2:]
		end := strings.IndexByte(pending, '\a')
		terminator := 1
		if st := strings.Index(pending, "\x1b\\"); st >= 0 && (end < 0 || st < end) {
			end = st
			terminator = 2
		}
		if end < 0 {
			if len(pending) <= 4096 {
				j.oscPending = "\x1b]" + pending
			}
			return
		}
		value := pending[:end]
		pending = pending[end+terminator:]
		var notice string
		if strings.HasPrefix(value, "9;") && !strings.HasPrefix(value, "9;4;") {
			notice = strings.TrimPrefix(value, "9;")
		}
		if strings.HasPrefix(value, "777;notify;") {
			notice = strings.ReplaceAll(strings.TrimPrefix(value, "777;notify;"), ";", " · ")
		}
		if len(notice) > 1024 {
			notice = notice[:1024]
		}
		if notice != "" {
			j.state.Notice = notice
			j.state.NoticeSerial++
		}
	}
}
