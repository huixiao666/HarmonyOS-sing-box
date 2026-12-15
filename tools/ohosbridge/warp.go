package main

/*
#include <stdlib.h>
*/
import "C"

import (
	"context"
	"encoding/base64"
	"encoding/json"
	"sync"
	"time"
)

var warpJob struct {
	sync.Mutex
	result warpResult
}

type warpResult struct {
	State int    `json:"state"`
	Kind  string `json:"kind,omitempty"`
	Error string `json:"error,omitempty"`
	*warpIdentity
}

//export SBWarpGenerateMasque
func SBWarpGenerateMasque() *C.char {
	warpJob.Lock()
	if warpJob.result.State == 1 {
		warpJob.Unlock()
		return C.CString("WARP registration is already running")
	}
	warpJob.result = warpResult{State: 1, Kind: "generate-masque"}
	warpJob.Unlock()
	go func() {
		ctx, cancel := context.WithTimeout(context.Background(), 75*time.Second)
		defer cancel()
		var identity *warpIdentity
		err := prepareWarpNetwork()
		if err == nil {
			client := newWarpHTTPClient()
			defer client.CloseIdleConnections()
			identity, err = enrollWarpMasque(ctx, client, warpRegistrationURL)
			if err == nil {
				peerDER, _ := base64.StdEncoding.DecodeString(identity.PeerPublicKey)
				identity.Endpoint = pickWarpEndpoint(ctx, peerDER, identity.SNI)
			}
		}
		result := warpResult{State: 2, Kind: "generate-masque", warpIdentity: identity}
		if err != nil {
			result.State = 3
			result.Error = err.Error()
		}
		warpJob.Lock()
		warpJob.result = result
		warpJob.Unlock()
	}()
	return C.CString("")
}

//export SBWarpPoll
func SBWarpPoll() *C.char {
	warpJob.Lock()
	defer warpJob.Unlock()
	content, err := json.Marshal(warpJob.result)
	if err != nil {
		return C.CString(`{"state":3,"error":"Cannot encode WARP result"}`)
	}
	return C.CString(string(content))
}

//export SBWarpReset
func SBWarpReset() *C.char {
	warpJob.Lock()
	defer warpJob.Unlock()
	if warpJob.result.State == 1 {
		return C.CString("WARP registration is still running")
	}
	warpJob.result = warpResult{}
	return C.CString("")
}
