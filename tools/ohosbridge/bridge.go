package main

/*
#include <stdlib.h>
*/
import "C"

import (
	"context"
	"fmt"
	"os"
	"path/filepath"
	"runtime"
	"sync"
	"syscall"
	"unsafe"

	box "github.com/sagernet/sing-box"
	"github.com/sagernet/sing-box/adapter"
	"github.com/sagernet/sing-box/constant"
	"github.com/sagernet/sing-box/include"
	"github.com/sagernet/sing-box/log"
	"github.com/sagernet/sing-box/option"
	"github.com/sagernet/sing-box/route"
	"github.com/sagernet/sing/service"
	singjson "github.com/sagernet/sing/common/json"
)

type platformWriter struct{}

func (platformWriter) WriteMessage(level log.Level, message string) {
	mu.Lock()
	lastLog = fmt.Sprintf("[%v] %s", level, message)
	if len(lastLog) > 4000 {
		lastLog = lastLog[:4000]
	}
	mu.Unlock()
}

const (
	stateStopped  = 0
	stateStarting = 1
	stateRunning  = 2
	stateFailed   = 3
)

var (
	mu       sync.Mutex
	instance *box.Box
	lastErr  string
	lastLog  string
	logDir   string
	state    = stateStopped
)

func setState(s int, msg string) {
	mu.Lock()
	state = s
	if msg != "" {
		lastErr = msg
	}
	mu.Unlock()
}

func redirectStderr() {
	if logDir == "" {
		return
	}
	f, err := os.OpenFile(filepath.Join(logDir, "go-stderr.log"), os.O_CREATE|os.O_WRONLY|os.O_APPEND, 0600)
	if err != nil {
		return
	}
	_ = syscall.Dup3(int(f.Fd()), 2, 0)
	_ = syscall.Dup3(int(f.Fd()), 1, 0)
}

//export SBSetLogDir
func SBSetLogDir(dir *C.char) {
	logDir = C.GoString(dir)
	redirectStderr()
}

//export SBReadLog
func SBReadLog() *C.char {
	if logDir == "" {
		return C.CString("(log dir not set)")
	}
	content, err := os.ReadFile(filepath.Join(logDir, "go-stderr.log"))
	if err != nil {
		return C.CString("read log: " + err.Error())
	}
	text := string(content)
	if len(text) > 12000 {
		text = text[len(text)-12000:]
	}
	return C.CString(text)
}

// SBStart 只做参数拷贝，真正的启动放到 goroutine 里，避免阻塞调用线程。
//
//export SBStart
func SBStart(configJSON *C.char) *C.char {
	route.DisableNetworkMonitor = true
	redirectStderr()
	content := C.GoString(configJSON)

	mu.Lock()
	if state == stateStarting || state == stateRunning {
		mu.Unlock()
		return C.CString("")
	}
	state = stateStarting
	lastErr = ""
	mu.Unlock()

	go func() {
		defer func() {
			if r := recover(); r != nil {
				setState(stateFailed, fmt.Sprintf("panic: %v", r))
			}
		}()
		ctx := include.Context(context.Background())
	service.MustRegister[adapter.PlatformInterface](ctx, ohosPlatform{})
		options, err := singjson.UnmarshalExtendedContext[option.Options](ctx, []byte(content))
		if err != nil {
			setState(stateFailed, "parse config: "+err.Error())
			return
		}
		inst, err := box.New(box.Options{
			Context:           ctx,
			Options:           options,
			PlatformLogWriter: platformWriter{},
		})
		if err != nil {
			setState(stateFailed, "create instance: "+err.Error())
			return
		}
		if err = inst.Start(); err != nil {
			_ = inst.Close()
			setState(stateFailed, "start: "+err.Error())
			return
		}
		mu.Lock()
		instance = inst
		state = stateRunning
		mu.Unlock()
	}()
	return C.CString("")
}

//export SBStop
func SBStop() *C.char {
	mu.Lock()
	inst := instance
	instance = nil
	state = stateStopped
	mu.Unlock()
	if inst == nil {
		return C.CString("")
	}
	if err := inst.Close(); err != nil {
		setState(stateStopped, "stop: "+err.Error())
		return C.CString(lastErr)
	}
	return C.CString("")
}

//export SBState
func SBState() C.int {
	mu.Lock()
	defer mu.Unlock()
	return C.int(state)
}

//export SBIsRunning
func SBIsRunning() C.int {
	mu.Lock()
	defer mu.Unlock()
	if state == stateRunning {
		return 1
	}
	return 0
}

//export SBLastLog
func SBLastLog() *C.char {
	mu.Lock()
	defer mu.Unlock()
	return C.CString(lastLog)
}

//export SBLastError
func SBLastError() *C.char {
	mu.Lock()
	defer mu.Unlock()
	return C.CString(lastErr)
}

//export SBStats
func SBStats() *C.char {
	var m runtime.MemStats
	runtime.ReadMemStats(&m)
	return C.CString(fmt.Sprintf("{\"mem\":%d,\"goroutines\":%d}", m.Sys/1024/1024, runtime.NumGoroutine()))
}

//export SBVersion
func SBVersion() *C.char {
	return C.CString(constant.Version)
}

//export GoFree
func GoFree(p unsafe.Pointer) {
	C.free(p)
}

func main() {}
