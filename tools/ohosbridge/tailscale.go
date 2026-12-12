package main

import (
	"bufio"
	"context"
	"crypto/rand"
	"encoding/binary"
	"encoding/json"
	"errors"
	"fmt"
	"net"
	"os"
	"path/filepath"
	"sync"
	"time"

	box "github.com/sagernet/sing-box"
	"github.com/sagernet/sing-box/adapter"
	"github.com/sagernet/sing-box/daemon"
	"google.golang.org/grpc"
)

// The server lives in the process owning Box, including VpnExtensionAbility.
// A private Unix socket allows the UI process to use the same protocol.
type tailscaleEndpointSnapshot struct {
	Tag                    string
	SupportsReauthenticate bool
	*adapter.TailscaleEndpointStatus
}
type tailscaleResponse struct {
	Generation uint64
	Ready      bool
	Busy       bool
	Endpoints  []tailscaleEndpointSnapshot `json:",omitempty"`
	Error      string
	Jobs       []tailscaleJobSnapshot `json:",omitempty"`
	Job        *tailscaleJobSnapshot  `json:",omitempty"`
	Inbox      *adapter.TaildropInbox `json:",omitempty"`
	Data       string
	Size       int64
	Offset     int64
}
type tailscaleRequest struct {
	Action       string
	Generation   uint64
	Tag          string
	StableID     string
	JobID        string
	Name         string
	SenderID     string
	Data         string
	Offset       int64
	Size         int64
	Username     string
	TerminalType string
	Columns      int
	Rows         int
	GroupID      string
}
type tailscaleServer struct {
	mu                sync.Mutex
	generation        uint64
	ready             bool
	tags              []string
	snapshots         map[string]*adapter.TailscaleEndpointStatus
	providers         map[string]adapter.TailscaleEndpoint
	ctx               context.Context
	cancel            context.CancelFunc
	listener          net.Listener
	clients           map[net.Conn]struct{}
	closed            bool
	subscriptionError string
	jobs              map[string]*tailscaleJob
	sendSlots         chan struct{}
	inboxes           map[string]*adapter.TaildropInbox
	dialers           map[string]adapter.Endpoint
	directory         string
	remoteClient      daemon.StartedServiceClient
	remoteConnection  *grpc.ClientConn
}

func newTailscaleServer(parent context.Context, inst *box.Box, dir string, _ uint64) (*tailscaleServer, error) {
	if inst == nil {
		return newTailscaleControl(parent, nil, dir, true)
	}
	return newTailscaleControl(parent, inst.Endpoint().Endpoints(), dir, false)
}

func newTailscaleControl(parent context.Context, endpoints []adapter.Endpoint, dir string, allowEmpty bool) (*tailscaleServer, error) {
	providers := make(map[string]adapter.TailscaleEndpoint)
	for _, endpoint := range endpoints {
		if endpoint.Type() == "tailscale" {
			if provider, ok := endpoint.(adapter.TailscaleEndpoint); ok {
				providers[endpoint.Tag()] = provider
			}
		}
	}
	// Ordinary VPNs never touch ts.sock, not even a stale or unwritable path.
	if len(providers) == 0 && !allowEmpty {
		return nil, nil
	}
	generation, err := newControlGeneration()
	if err != nil {
		return nil, err
	}
	path := filepath.Join(dir, "ts.sock")
	// Never unlink another live core's socket (local fallback and VPN can race).
	if conn, err := net.DialTimeout("unix", path, 200*time.Millisecond); err == nil {
		conn.Close()
		return nil, errors.New("Tailscale control socket is already in use")
	}
	if err := os.Remove(path); err != nil && !os.IsNotExist(err) {
		return nil, err
	}
	listener, err := net.Listen("unix", path)
	if err != nil {
		return nil, err
	}
	if err = os.Chmod(path, 0600); err != nil {
		listener.Close()
		return nil, err
	}
	// A previous process may have died during staging. No live socket owns this directory.
	leftovers, _ := filepath.Glob(filepath.Join(dir, "ts-send", "upload-*"))
	for _, path := range leftovers {
		_ = os.Remove(path)
	}
	ctx, cancel := context.WithCancel(parent)
	server := &tailscaleServer{
		generation: generation, snapshots: make(map[string]*adapter.TailscaleEndpointStatus),
		providers: make(map[string]adapter.TailscaleEndpoint), ctx: ctx, cancel: cancel,
		listener: listener, clients: make(map[net.Conn]struct{}),
		jobs: make(map[string]*tailscaleJob), inboxes: make(map[string]*adapter.TaildropInbox),
		dialers: make(map[string]adapter.Endpoint), directory: dir,
	}
	for _, endpoint := range endpoints {
		if provider := providers[endpoint.Tag()]; provider != nil {
			server.tags = append(server.tags, endpoint.Tag())
			server.providers[endpoint.Tag()] = provider
			server.dialers[endpoint.Tag()] = endpoint
		}
	}

	for _, tag := range server.tags {
		go server.subscribe(tag)
		go server.subscribeInbox(tag)
	}
	go server.serve()
	return server, nil
}

func (s *tailscaleServer) subscribe(tag string) {
	err := s.providers[tag].SubscribeTailscaleStatus(s.ctx, func(status *adapter.TailscaleEndpointStatus) {
		s.mu.Lock()
		defer s.mu.Unlock()
		if s.closed {
			return
		}
		s.snapshots[tag] = status
		s.ready = len(s.snapshots) == len(s.tags)
	})
	if err != nil && s.ctx.Err() == nil {
		s.mu.Lock()
		s.subscriptionError = "Cannot read Tailscale endpoint " + tag + ": " + err.Error()
		s.mu.Unlock()
	}
}

func (s *tailscaleServer) close() {
	s.mu.Lock()
	s.closed = true
	s.cancel()
	s.listener.Close()
	if s.remoteConnection != nil {
		s.remoteConnection.Close()
	}
	for _, job := range s.jobs {
		job.cancel()
	}
	for conn := range s.clients {
		conn.Close()
	}
	s.mu.Unlock()
}

func (s *tailscaleServer) serve() {
	for {
		conn, err := s.listener.Accept()
		if err != nil {
			return
		}
		s.mu.Lock()
		if s.closed {
			s.mu.Unlock()
			conn.Close()
			return
		}
		s.clients[conn] = struct{}{}
		s.mu.Unlock()
		go func() {
			defer func() {
				conn.Close()
				s.mu.Lock()
				delete(s.clients, conn)
				s.mu.Unlock()
			}()
			_ = conn.SetDeadline(time.Now().Add(15 * time.Second))
			scanner := bufio.NewScanner(conn)
			scanner.Buffer(make([]byte, 4096), 256*1024)
			if !scanner.Scan() {
				return
			}
			var request tailscaleRequest
			var response tailscaleResponse
			if err := json.Unmarshal(scanner.Bytes(), &request); err != nil {
				response.Error = "Invalid Tailscale request"
			} else {
				response = s.handle(request)
			}
			_ = json.NewEncoder(conn).Encode(response)
		}()
	}
}

func (s *tailscaleServer) handle(request tailscaleRequest) (result tailscaleResponse) {
	defer func() { result.Busy = s.busy() }()
	s.mu.Lock()
	result = tailscaleResponse{Generation: s.generation, Ready: s.ready}
	if request.Action == "status" {
		result.Endpoints = make([]tailscaleEndpointSnapshot, 0)
		for _, tag := range s.tags {
			if status := s.snapshots[tag]; status != nil {
				result.Endpoints = append(result.Endpoints, tailscaleEndpointSnapshot{Tag: tag, TailscaleEndpointStatus: status, SupportsReauthenticate: supportsReauthenticate(s.providers[tag])})
			}
		}
		result.Error = s.subscriptionError
		for _, job := range s.jobs {
			result.Jobs = append(result.Jobs, job.snapshot(0, false))
		}
		sortTailscaleJobs(result.Jobs)
	}
	closed := s.closed
	s.mu.Unlock()
	if closed {
		result.Error = "Tailscale service stopped"
		return result
	}
	if request.Action == "status" {
		return result
	}
	if request.Generation != result.Generation {
		result.Error = "Service changed; refresh and try again"
		return result
	}
	if handled := s.handleSession(request, &result); handled {
		return result
	}
	provider := s.provider(request.Tag)
	if provider == nil {
		result.Error = "Tailscale endpoint is unavailable"
		return result
	}
	ctx, cancel := context.WithTimeout(s.ctx, 10*time.Second)
	defer cancel()
	var err error
	switch request.Action {
	case "exit":
		err = provider.SetTailscaleExitNode(ctx, request.StableID)
	case "logout":
		err = provider.Logout(ctx)
	case "reauthenticate":
		reauth, ok := any(provider).(interface{ Reauthenticate(context.Context) error })
		if !ok || !supportsReauthenticate(provider) {
			err = errors.New("This core does not support reauthentication")
		} else {
			err = reauth.Reauthenticate(ctx)
		}
	default:
		err = fmt.Errorf("Unknown Tailscale action: %s", request.Action)
	}
	if err != nil {
		result.Error = err.Error()
	}
	return result
}

func (s *tailscaleServer) busy() bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	for _, job := range s.jobs {
		job.mu.Lock()
		active := !job.state.Done && (job.state.Kind == "ssh" || job.state.Kind == "send")
		job.mu.Unlock()
		if active {
			return true
		}
	}
	return false
}

func supportsReauthenticate(provider adapter.TailscaleEndpoint) bool {
	if capability, ok := provider.(interface{ SupportsTailscaleReauthenticate() bool }); ok {
		return capability.SupportsTailscaleReauthenticate()
	}
	_, ok := any(provider).(interface{ Reauthenticate(context.Context) error })
	return ok
}

func (s *tailscaleServer) provider(tag string) adapter.TailscaleEndpoint {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.providers[tag]
}

// Stay exactly representable by ArkTS numbers and unique across VPN process restarts.
func newControlGeneration() (uint64, error) {
	var value [8]byte
	if _, err := rand.Read(value[:]); err != nil {
		return 0, err
	}
	return (binary.LittleEndian.Uint64(value[:]) & ((1 << 52) - 1)) + 1, nil
}
