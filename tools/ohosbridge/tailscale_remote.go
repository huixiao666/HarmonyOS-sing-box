package main

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"

	"github.com/sagernet/sing-box/adapter"
	"github.com/sagernet/sing-box/daemon"
	"google.golang.org/protobuf/types/known/emptypb"
)

// Remote targets use the same authenticated daemon API as the Android client.
// The local control socket remains private to this app, independent of local Box.
func newRemoteTailscaleServer(dir, url, secret string) (*tailscaleServer, error) {
	if err := os.MkdirAll(dir, 0700); err != nil {
		return nil, err
	}
	connection, err := daemon.NewRemoteClient(daemon.RemoteClientOptions{ServerURL: url, Secret: secret})
	if err != nil {
		return nil, err
	}
	s, err := newTailscaleServer(context.Background(), nil, dir, uint64(time.Now().UnixMilli()))
	if err != nil {
		connection.Close()
		return nil, err
	}
	s.remoteConnection = connection
	s.remoteClient = daemon.NewStartedServiceClient(connection)
	go s.subscribeRemote()
	return s, nil
}

func (s *tailscaleServer) invalidateRemote(message string) {
	s.mu.Lock()
	s.ready = false
	s.subscriptionError = message
	s.generation++
	s.snapshots = make(map[string]*adapter.TailscaleEndpointStatus)
	s.providers = make(map[string]adapter.TailscaleEndpoint)
	s.inboxes = make(map[string]*adapter.TaildropInbox)
	s.tags = nil
	for _, job := range s.jobs {
		job.cancel()
	}
	s.mu.Unlock()
}

func (s *tailscaleServer) subscribeRemote() {
	for s.ctx.Err() == nil {
		ctx, cancel := context.WithCancel(s.ctx)
		err := s.remoteStatus(ctx, cancel)
		cancel()
		if s.ctx.Err() != nil {
			return
		}
		message := "Remote service disconnected"
		if err != nil {
			message += ": " + err.Error()
		}
		s.invalidateRemote(message)
		select {
		case <-s.ctx.Done():
			return
		case <-time.After(2 * time.Second):
		}
	}
}
func (s *tailscaleServer) remoteStatus(ctx context.Context, cancel context.CancelFunc) error {
	callCtx, callCancel := context.WithTimeout(ctx, 10*time.Second)
	version, err := s.remoteClient.GetVersion(callCtx, &emptypb.Empty{})
	callCancel()
	if err != nil {
		return err
	}
	if version.ApiVersion < 4 {
		return errors.New("Remote daemon API 4 or later is required")
	}
	status, err := s.remoteClient.SubscribeTailscaleStatus(ctx, &emptypb.Empty{})
	if err != nil {
		return err
	}
	go func() {
		stream, e := s.remoteClient.SubscribeServiceStatus(ctx, &emptypb.Empty{})
		if e != nil {
			return
		}
		for {
			state, e := stream.Recv()
			if e != nil {
				return
			}
			if state.Status != daemon.ServiceStatus_STARTED {
				s.invalidateRemote("Remote service is not running")
				cancel()
				return
			}
		}
	}()
	inboxStarted := make(map[string]bool)
	for {
		update, err := status.Recv()
		if err != nil {
			return err
		}
		s.mu.Lock()
		s.tags = nil
		s.snapshots = make(map[string]*adapter.TailscaleEndpointStatus)
		s.providers = make(map[string]adapter.TailscaleEndpoint)
		for _, endpoint := range update.Endpoints {
			tag := endpoint.EndpointTag
			s.tags = append(s.tags, tag)
			s.snapshots[tag] = remoteConvert[adapter.TailscaleEndpointStatus](endpoint)
			reauth := version.ApiVersion >= 5
			if strings.Contains(strings.ToLower(version.Version), "ref1nd") {
				reauth = version.ApiVersion >= 7
			}
			s.providers[tag] = &remoteTailscaleEndpoint{server: s, ctx: ctx, tag: tag, reauth: reauth}
		}
		s.ready = true
		s.subscriptionError = ""
		tags := append([]string(nil), s.tags...)
		s.mu.Unlock()
		for _, tag := range tags {
			if !inboxStarted[tag] {
				inboxStarted[tag] = true
				go s.remoteInbox(ctx, tag)
			}
		}
	}
}

// Generated protobuf fields and adapter fields deliberately share their wire names.
func remoteConvert[T any](input any) *T {
	data, _ := json.Marshal(input)
	result := new(T)
	_ = json.Unmarshal(data, result)
	return result
}
func (s *tailscaleServer) remoteInbox(ctx context.Context, tag string) {
	stream, err := s.remoteClient.SubscribeTaildropInbox(ctx, &daemon.SubscribeTaildropInboxRequest{EndpointTag: tag})
	if err != nil {
		return
	}
	for {
		value, err := stream.Recv()
		if err != nil {
			return
		}
		s.mu.Lock()
		if ctx.Err() == nil {
			s.inboxes[tag] = remoteConvert[adapter.TaildropInbox](value)
		}
		s.mu.Unlock()
	}
}

type remoteTailscaleEndpoint struct {
	server *tailscaleServer
	ctx    context.Context
	tag    string
	reauth bool
}

func (p *remoteTailscaleEndpoint) SupportsTailscaleReauthenticate() bool { return p.reauth }
func (p *remoteTailscaleEndpoint) SubscribeTailscaleStatus(context.Context, func(*adapter.TailscaleEndpointStatus)) error {
	return errors.New("Remote status is multiplexed")
}
func (p *remoteTailscaleEndpoint) SubscribeTaildropInbox(context.Context, func(*adapter.TaildropInbox)) error {
	return errors.New("Remote inbox is multiplexed")
}
func (p *remoteTailscaleEndpoint) StartTailscalePing(ctx context.Context, ip string, fn func(*adapter.TailscalePingResult)) error {
	stream, err := p.server.remoteClient.StartTailscalePing(ctx, &daemon.TailscalePingRequest{EndpointTag: p.tag, PeerIP: ip})
	if err != nil {
		return err
	}
	for {
		value, err := stream.Recv()
		if err == io.EOF {
			return nil
		}
		if err != nil {
			return err
		}
		fn(remoteConvert[adapter.TailscalePingResult](value))
	}
}
func (p *remoteTailscaleEndpoint) SetTailscaleExitNode(ctx context.Context, id string) error {
	_, err := p.server.remoteClient.SetTailscaleExitNode(ctx, &daemon.SetTailscaleExitNodeRequest{EndpointTag: p.tag, StableID: id})
	return err
}
func (p *remoteTailscaleEndpoint) Logout(ctx context.Context) error {
	_, err := p.server.remoteClient.TailscaleLogout(ctx, &daemon.TailscaleLogoutRequest{EndpointTag: p.tag})
	return err
}
func (p *remoteTailscaleEndpoint) Reauthenticate(ctx context.Context) error {
	// daemon.TailscaleReauthenticate 是 sing-box alpha.17 才加入的 RPC；本工程锁定
	// alpha.16，该客户端方法与其请求类型都不存在。这里返回明确的「不支持」错误，
	// 而不是让整个 ohosbridge 编译失败。升级到 alpha.17+ 后可恢复原实现：
	//   _, err := p.server.remoteClient.TailscaleReauthenticate(ctx,
	//       &daemon.TailscaleReauthenticateRequest{EndpointTag: p.tag})
	//   return err
	_ = ctx
	return errors.New("tailscale reauthenticate requires sing-box alpha.17 or newer")
}
func (p *remoteTailscaleEndpoint) GetTailscaleCertificate(ctx context.Context, domain string, validity time.Duration) ([]byte, []byte, error) {
	result, err := p.server.remoteClient.GetTailscaleCertificate(ctx, &daemon.TailscaleCertificateRequest{EndpointTag: p.tag, Domain: domain, MinValiditySeconds: int64(validity / time.Second)})
	if err != nil {
		return nil, nil, err
	}
	return result.CertificatePEM, result.PrivateKeyPEM, nil
}
func (p *remoteTailscaleEndpoint) MarkTaildropInboxRead() error {
	ctx, cancel := context.WithTimeout(p.ctx, 10*time.Second)
	defer cancel()
	_, err := p.server.remoteClient.MarkTaildropInboxRead(ctx, &daemon.MarkTaildropInboxReadRequest{EndpointTag: p.tag})
	return err
}
func (p *remoteTailscaleEndpoint) DeleteTaildropFile(name string) error {
	ctx, cancel := context.WithTimeout(p.ctx, 10*time.Second)
	defer cancel()
	_, err := p.server.remoteClient.DeleteTaildropFile(ctx, &daemon.DeleteTaildropFileRequest{EndpointTag: p.tag, Name: name})
	return err
}
func (p *remoteTailscaleEndpoint) CancelTaildropReceiving(sender, name string) error {
	ctx, cancel := context.WithTimeout(p.ctx, 10*time.Second)
	defer cancel()
	_, err := p.server.remoteClient.CancelTaildropReceiving(ctx, &daemon.CancelTaildropReceivingRequest{EndpointTag: p.tag, SenderID: sender, Name: name})
	return err
}
func (p *remoteTailscaleEndpoint) OpenTaildropFile(name string) (io.ReadCloser, int64, error) {
	ctx, cancel := context.WithCancel(p.ctx)
	stream, err := p.server.remoteClient.DownloadTaildropFile(ctx, &daemon.DownloadTaildropFileRequest{EndpointTag: p.tag, Name: name})
	if err != nil {
		cancel()
		return nil, 0, err
	}
	first, err := stream.Recv()
	if err != nil {
		cancel()
		return nil, 0, err
	}
	reader, writer := io.Pipe()
	go func() {
		defer cancel()
		_, err := writer.Write(first.Data)
		for err == nil {
			var chunk *daemon.DownloadTaildropFileChunk
			chunk, err = stream.Recv()
			if err != nil {
				break
			}
			_, err = writer.Write(chunk.Data)
		}
		if err == io.EOF {
			err = nil
		}
		writer.CloseWithError(err)
	}()
	return &remoteFileReader{PipeReader: reader, cancel: cancel}, first.Size, nil
}

type remoteFileReader struct {
	*io.PipeReader
	cancel context.CancelFunc
}

func (r *remoteFileReader) Close() error { r.cancel(); return r.PipeReader.Close() }
func (p *remoteTailscaleEndpoint) SendTaildropFile(ctx context.Context, id, name string, size int64, content io.Reader, progress func(int64)) error {
	ctx, cancel := context.WithCancel(ctx)
	defer cancel()
	stream, err := p.server.remoteClient.SendTaildropFiles(ctx)
	if err != nil {
		return err
	}
	err = stream.Send(&daemon.TaildropSendClientMessage{Message: &daemon.TaildropSendClientMessage_Start{Start: &daemon.TaildropSendStart{EndpointTag: p.tag, PeerStableID: id, Files: []*daemon.TaildropOutgoingFile{{Name: name, Size: size}}}}})
	if err != nil {
		return err
	}
	sent := make(chan error, 1)
	go func() {
		chunk := make([]byte, tailscaleChunkSize)
		for {
			n, e := content.Read(chunk)
			if n > 0 {
				err := stream.Send(&daemon.TaildropSendClientMessage{Message: &daemon.TaildropSendClientMessage_Chunk{Chunk: &daemon.TaildropFileChunk{Data: chunk[:n]}}})
				if err != nil {
					sent <- err
					return
				}
			}
			if e == io.EOF {
				break
			}
			if e != nil {
				sent <- e
				cancel()
				return
			}
		}
		err := stream.Send(&daemon.TaildropSendClientMessage{Message: &daemon.TaildropSendClientMessage_FileDone{FileDone: &daemon.TaildropFileDone{}}})
		if err == nil {
			err = stream.CloseSend()
		}
		sent <- err
	}()
	for {
		message, err := stream.Recv()
		if err == io.EOF {
			select {
			case e := <-sent:
				return e
			case <-ctx.Done():
				return ctx.Err()
			}
		}
		if err != nil {
			return err
		}
		if value := message.GetProgress(); value != nil {
			progress(value.SentBytes)
		}
	}
}

func (s *tailscaleServer) runRemoteSSH(job *tailscaleJob, request tailscaleRequest, peer *adapter.TailscalePeer) {
	stream, err := s.remoteClient.StartTailscaleSSHSession(job.ctx)
	if err != nil {
		job.finish(err)
		return
	}
	var sendMu sync.Mutex
	send := func(message *daemon.TailscaleSSHClientMessage) error {
		sendMu.Lock()
		defer sendMu.Unlock()
		return stream.Send(message)
	}
	err = send(&daemon.TailscaleSSHClientMessage{Message: &daemon.TailscaleSSHClientMessage_Start{Start: &daemon.TailscaleSSHStart{EndpointTag: request.Tag, PeerAddress: peer.TailscaleIPs[0], Username: request.Username, TerminalType: request.TerminalType, Columns: int32(request.Columns), Rows: int32(request.Rows), HostKeys: peer.SSHHostKeys}}})
	if err != nil {
		job.finish(err)
		return
	}
	go func() {
		for {
			select {
			case <-job.ctx.Done():
				return
			case data := <-job.input:
				if err := send(&daemon.TailscaleSSHClientMessage{Message: &daemon.TailscaleSSHClientMessage_Input{Input: &daemon.TailscaleSSHInput{Data: data}}}); err != nil {
					job.finish(err)
					return
				}
			}
		}
	}()
	for {
		message, err := stream.Recv()
		if err != nil {
			if err == io.EOF {
				err = io.ErrUnexpectedEOF
			}
			job.finish(err)
			return
		}
		if banner := message.GetAuthBanner(); banner != nil {
			job.mu.Lock()
			job.state.Banner = banner.Message
			job.mu.Unlock()
		}
		if message.GetReady() != nil {
			job.mu.Lock()
			if !job.state.Done {
				job.state.Phase = "running"
				job.resize = func(rows, cols int) error {
					return send(&daemon.TailscaleSSHClientMessage{Message: &daemon.TailscaleSSHClientMessage_Resize{Resize: &daemon.TailscaleSSHResize{Rows: int32(rows), Columns: int32(cols)}}})
				}
			}
			job.mu.Unlock()
		}
		if output := message.GetOutput(); output != nil {
			job.appendOutput(output.Data)
		}
		if exit := message.GetExit(); exit != nil {
			job.mu.Lock()
			job.state.ExitCode = int(exit.ExitCode)
			job.state.Signal = exit.Signal
			job.mu.Unlock()
			var err error
			if exit.ErrorMessage != "" {
				err = errors.New(exit.ErrorMessage)
			}
			job.finish(err)
			return
		}
		if failure := message.GetError(); failure != nil {
			job.finish(errors.New(failure.Message))
			return
		}
	}
}

// Each kernel has an independent remote controller in the UI process.
var remoteControl struct {
	sync.Mutex
	server    *tailscaleServer
	directory string
	url       string
	secret    string
}

func startRemoteControl(directory, url, secret string) error {
	remoteControl.Lock()
	defer remoteControl.Unlock()
	if remoteControl.server != nil && remoteControl.directory == directory && remoteControl.url == url && remoteControl.secret == secret {
		return nil
	}
	if remoteControl.server != nil {
		remoteControl.server.close()
		remoteControl.server = nil
	}
	server, err := newRemoteTailscaleServer(filepath.Join(directory, "remote-control"), url, secret)
	if err == nil {
		remoteControl.server = server
		remoteControl.directory = directory
		remoteControl.url = url
		remoteControl.secret = secret
	}
	return err
}
func stopRemoteControl() {
	remoteControl.Lock()
	defer remoteControl.Unlock()
	remoteControl.secret = ""
	remoteControl.url = ""
	remoteControl.directory = ""
	if remoteControl.server != nil {
		remoteControl.server.close()
		remoteControl.server = nil
	}
}
