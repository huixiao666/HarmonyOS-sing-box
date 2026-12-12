package main

import (
	"crypto/sha256"
	"encoding/hex"
	"path/filepath"
	"strconv"

	"github.com/sagernet/sing-box/option"
)

// Match Box.New's effective tag for unnamed endpoints. Explicit same-tag paths
// keep their identity across profile updates; explicit directories are untouched.
func prepareTailscaleDirectories(endpoints []option.Endpoint) {
	for i := range endpoints {
		endpoint := &endpoints[i]
		ts, ok := endpoint.Options.(*option.TailscaleEndpointOptions)
		if !ok {
			continue
		}
		tag := endpoint.Tag
		if tag == "" {
			tag = strconv.Itoa(i)
		}
		digest := sha256.Sum256([]byte(tag))
		key := hex.EncodeToString(digest[:])
		if ts.StateDirectory == "" {
			ts.StateDirectory = filepath.Join("tailscale", key)
		}
		if ts.TaildropDirectory == "" {
			ts.TaildropDirectory = filepath.Join("Taildrop", key)
		}
	}
}
