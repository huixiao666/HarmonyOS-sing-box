package main

import (
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/x509"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func TestWarpMasqueEnrollment(t *testing.T) {
	peer, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	peerDER, _ := x509.MarshalPKIXPublicKey(&peer.PublicKey)
	var registeredKey string
	calls := 0
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		calls++
		if r.Header.Get("CF-Client-Version") == "" {
			t.Error("missing client version")
		}
		var fields map[string]any
		if err := json.NewDecoder(r.Body).Decode(&fields); err != nil {
			t.Error(err)
		}
		switch r.Method {
		case http.MethodPost:
			if fields["key_type"] != "curve25519" {
				t.Error("initial enrollment key type")
			}
			fmt.Fprint(w, `{"id":"device","token":"secret-token"}`)
		case http.MethodPatch:
			if r.URL.Path != "/device" || r.Header.Get("Authorization") != "Bearer secret-token" {
				t.Error("invalid device credentials")
			}
			if fields["key_type"] != "secp256r1" || fields["tunnel_type"] != "masque" || fields["warp_enabled"] != true {
				t.Error("invalid MASQUE upgrade")
			}
			registeredKey, _ = fields["key"].(string)
			fmt.Fprintf(w, `{"config":{"peers":[{"public_key":%q}],"interface":{"addresses":{"v4":"172.16.0.2","v6":"fd00::2"}}}}`, base64.StdEncoding.EncodeToString(peerDER))
		default:
			t.Error("unexpected request")
		}
	}))
	defer server.Close()
	identity, err := enrollWarpMasque(context.Background(), server.Client(), server.URL)
	if err != nil {
		t.Fatal(err)
	}
	privateDER, _ := base64.StdEncoding.DecodeString(identity.PrivateKey)
	key, err := x509.ParseECPrivateKey(privateDER)
	if err != nil {
		t.Fatal(err)
	}
	publicDER, _ := x509.MarshalPKIXPublicKey(&key.PublicKey)
	if registeredKey != base64.StdEncoding.EncodeToString(publicDER) || calls != 2 {
		t.Fatal("returned key does not match enrollment")
	}
	if identity.PeerPublicKey != base64.StdEncoding.EncodeToString(peerDER) || identity.IPv4 != "172.16.0.2" {
		t.Fatal("invalid runtime identity")
	}
}

func TestWarpRegistrationDoesNotExposeServerSecrets(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusForbidden)
		fmt.Fprint(w, "private registration response")
	}))
	defer server.Close()
	_, err := enrollWarpMasque(context.Background(), server.Client(), server.URL)
	if err == nil || !strings.Contains(err.Error(), "403") || strings.Contains(err.Error(), "private") {
		t.Fatalf("unexpected error: %v", err)
	}
}
