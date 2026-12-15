package main

import (
	"bytes"
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/sha256"
	"crypto/tls"
	"crypto/x509"
	"encoding/base64"
	"encoding/json"
	"encoding/pem"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/netip"
	"net/url"
	"sync"
	"time"
)

// Protocol follows docs/warp-masque.md from the author's 1.0.4 patch kit.
const warpRegistrationURL = "https://api.devices.cloudflare.com/v0a4471/reg"

type warpIdentity struct {
	PrivateKey    string `json:"private_key"`
	PeerPublicKey string `json:"peer_public_key"`
	IPv4          string `json:"ipv4"`
	IPv6          string `json:"ipv6"`
	Endpoint      string `json:"endpoint"`
	SNI           string `json:"sni"`
	MTU           int    `json:"mtu"`
}
type warpEnrollment struct {
	ID     string `json:"id"`
	Token  string `json:"token"`
	Config struct {
		Peers []struct {
			PublicKey string `json:"public_key"`
		} `json:"peers"`
		Interface struct {
			Addresses struct {
				V4 string `json:"v4"`
				V6 string `json:"v6"`
			} `json:"addresses"`
		} `json:"interface"`
	} `json:"config"`
}

func newWarpHTTPClient() *http.Client {
	resolverDialer := &net.Dialer{Timeout: 10 * time.Second, Control: warpSocketControl}
	resolver := &net.Resolver{PreferGo: true, Dial: func(ctx context.Context, network, address string) (net.Conn, error) {
		return resolverDialer.DialContext(ctx, "udp", "223.5.5.5:53")
	}}
	dialer := &net.Dialer{Timeout: 12 * time.Second, Resolver: resolver, Control: warpSocketControl}
	return &http.Client{
		Timeout:       30 * time.Second,
		Transport:     &http.Transport{DialContext: dialer.DialContext, ForceAttemptHTTP2: true, TLSHandshakeTimeout: 12 * time.Second},
		CheckRedirect: func(_ *http.Request, _ []*http.Request) error { return http.ErrUseLastResponse },
	}
}

func warpAPI(ctx context.Context, client *http.Client, method, address, token string, body any) (*warpEnrollment, error) {
	content, err := json.Marshal(body)
	if err != nil {
		return nil, err
	}
	request, err := http.NewRequestWithContext(ctx, method, address, bytes.NewReader(content))
	if err != nil {
		return nil, err
	}
	request.Header.Set("Content-Type", "application/json")
	request.Header.Set("User-Agent", "WARP for Android")
	request.Header.Set("CF-Client-Version", "a-6.35-4471")
	if token != "" {
		request.Header.Set("Authorization", "Bearer "+token)
	}
	response, err := client.Do(request)
	if err != nil {
		return nil, fmt.Errorf("WARP registration request failed: %w", err)
	}
	defer response.Body.Close()
	if response.StatusCode < 200 || response.StatusCode >= 300 {
		return nil, fmt.Errorf("WARP registration HTTP %d", response.StatusCode)
	}
	data, err := io.ReadAll(io.LimitReader(response.Body, 1024*1024+1))
	if err != nil {
		return nil, err
	}
	if len(data) > 1024*1024 {
		return nil, errors.New("WARP registration response is too large")
	}
	var enrollment warpEnrollment
	if err = json.Unmarshal(data, &enrollment); err != nil {
		return nil, fmt.Errorf("Invalid WARP registration response: %w", err)
	}
	return &enrollment, nil
}

func enrollWarpMasque(ctx context.Context, client *http.Client, address string) (*warpIdentity, error) {
	privateKey, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		return nil, err
	}
	publicDER, err := x509.MarshalPKIXPublicKey(&privateKey.PublicKey)
	if err != nil {
		return nil, err
	}
	privateDER, err := x509.MarshalECPrivateKey(privateKey)
	if err != nil {
		return nil, err
	}
	placeholder := make([]byte, 32)
	if _, err = rand.Read(placeholder); err != nil {
		return nil, err
	}
	first, err := warpAPI(ctx, client, http.MethodPost, address, "", map[string]any{
		"key": base64.StdEncoding.EncodeToString(placeholder), "install_id": "", "fcm_token": "",
		"tos": time.Now().UTC().Format(time.RFC3339Nano), "model": "PC", "locale": "en_US",
		"os_version": "10", "key_type": "curve25519", "tunnel_type": "wireguard",
	})
	if err != nil {
		return nil, err
	}
	if first.ID == "" || first.Token == "" {
		return nil, errors.New("WARP registration did not return a device and token")
	}
	enrolled, err := warpAPI(ctx, client, http.MethodPatch, address+"/"+url.PathEscape(first.ID), first.Token, map[string]any{
		"key": base64.StdEncoding.EncodeToString(publicDER), "key_type": "secp256r1", "tunnel_type": "masque",
		"name": "HarmonyOS sing-box", "warp_enabled": true,
	})
	if err != nil {
		return nil, err
	}
	if len(enrolled.Config.Peers) == 0 {
		return nil, errors.New("WARP response has no peer public key")
	}
	peerKey := enrolled.Config.Peers[0].PublicKey
	if block, _ := pem.Decode([]byte(peerKey)); block != nil {
		peerKey = base64.StdEncoding.EncodeToString(block.Bytes)
	}
	peerDER, err := base64.StdEncoding.DecodeString(peerKey)
	if err != nil {
		return nil, errors.New("WARP peer public key is invalid")
	}
	if _, err = x509.ParsePKIXPublicKey(peerDER); err != nil {
		return nil, errors.New("WARP peer public key is invalid")
	}
	addresses := enrolled.Config.Interface.Addresses
	if addresses.V4 == "" && addresses.V6 == "" {
		return nil, errors.New("WARP response has no interface address")
	}
	for _, address := range []string{addresses.V4, addresses.V6} {
		if address != "" {
			if _, err = netip.ParseAddr(address); err != nil {
				return nil, errors.New("WARP response has an invalid interface address")
			}
		}
	}
	identity := &warpIdentity{
		PrivateKey: base64.StdEncoding.EncodeToString(privateDER), PeerPublicKey: peerKey,
		IPv4: addresses.V4, IPv6: addresses.V6, Endpoint: "162.159.198.1:443", SNI: "cloudflareclient.com", MTU: 1200,
	}
	return identity, nil
}

func pickWarpEndpoint(ctx context.Context, peerDER []byte, sni string) string {
	results := make(chan string, 2)
	var workers sync.WaitGroup
	for _, address := range []string{"162.159.198.1:443", "162.159.198.2:443"} {
		workers.Add(1)
		go func(address string) {
			defer workers.Done()
			dialer := &net.Dialer{Timeout: 3 * time.Second, Control: warpSocketControl}
			expected := sha256.Sum256(peerDER)
			config := &tls.Config{ServerName: sni, MinVersion: tls.VersionTLS13, InsecureSkipVerify: true,
				VerifyConnection: func(state tls.ConnectionState) error {
					if len(state.PeerCertificates) == 0 {
						return errors.New("Missing WARP peer certificate")
					}
					actual := sha256.Sum256(state.PeerCertificates[0].RawSubjectPublicKeyInfo)
					if actual != expected {
						return errors.New("WARP peer key mismatch")
					}
					return nil
				}}
			tlsDialer := &tls.Dialer{NetDialer: dialer, Config: config}
			connection, err := tlsDialer.DialContext(ctx, "tcp", address)
			if err == nil {
				connection.Close()
				results <- address
			}
		}(address)
	}
	go func() { workers.Wait(); close(results) }()
	address, ok := <-results
	if ok {
		return address
	}
	return "162.159.198.1:443"
}
