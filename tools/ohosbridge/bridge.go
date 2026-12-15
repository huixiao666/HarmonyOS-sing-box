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
	"time"
	"unsafe"

	box "github.com/sagernet/sing-box"
	"github.com/sagernet/sing-box/adapter"
	"github.com/sagernet/sing-box/constant"
	"github.com/sagernet/sing-box/include"
	"github.com/sagernet/sing-box/log"
	"github.com/sagernet/sing-box/option"
	"github.com/sagernet/sing-box/route"
	singjson "github.com/sagernet/sing/common/json"
	"github.com/sagernet/sing/service"
	"github.com/sagernet/sing/service/filemanager"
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
	stateStopping = 4
)

var (
	mu               sync.Mutex
	instance         *box.Box
	lastErr          string
	lastLog          string
	logDir           string
	state                   = stateStopped
	generation       uint64 = uint64(time.Now().UnixMilli())
	startAccess      sync.Mutex
	runCancel        context.CancelFunc
	tailscaleControl *tailscaleServer
)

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
	restoreProcessEnvironment()
	route.DisableNetworkMonitor = false
	redirectStderr()
	content := C.GoString(configJSON)

	mu.Lock()
	if state == stateStarting || state == stateRunning || state == stateStopping {
		mu.Unlock()
		return C.CString("")
	}
	generation++
	session := generation
	runContext, cancel := context.WithCancel(context.Background())
	runCancel = cancel
	workDir := logDir
	state = stateStarting
	lastErr = ""
	mu.Unlock()

	go func() {
		startAccess.Lock()
		defer startAccess.Unlock()
		// runCancel owns the context until SBStop.
		fail := func(message string) {
			mu.Lock()
			defer mu.Unlock()
			if generation == session {
				state = stateFailed
				lastErr = message
			}
		}
		if runContext.Err() != nil {
			return
		}
		defer func() {
			if r := recover(); r != nil {
				fail(fmt.Sprintf("panic: %v", r))
			}
		}()
		ctx := include.Context(runContext)
		ctx = filemanager.WithDefault(ctx, workDir, workDir, os.Getuid(), os.Getgid())
		service.MustRegister[adapter.PlatformInterface](ctx, &ohosPlatform{})
		options, err := singjson.UnmarshalExtendedContext[option.Options](ctx, []byte(content))
		if err != nil {
			fail("parse config: " + err.Error())
			cancel()
			return
		}
		prepareTailscaleDirectories(options.Endpoints)
		inst, err := box.New(box.Options{
			Context:           ctx,
			Options:           options,
			PlatformLogWriter: platformWriter{},
		})
		if err != nil {
			fail("create instance: " + err.Error())
			cancel()
			return
		}
		if err = inst.Start(); err != nil {
			_ = inst.Close()
			fail("start: " + err.Error())
			cancel()
			return
		}
		if runContext.Err() != nil {
			_ = inst.Close()
			return
		}
		control, err := newTailscaleServer(runContext, inst, workDir, session)
		if err != nil {
			_ = inst.Close()
			fail("tailscale control: " + err.Error())
			cancel()
			return
		}
		mu.Lock()
		if generation != session {
			mu.Unlock()
			if control != nil {
				control.close()
			}
			_ = inst.Close()
			return
		}
		tailscaleControl = control
		instance = inst
		state = stateRunning
		mu.Unlock()
	}()
	return C.CString("")
}

//export SBStop
func SBStop() *C.char {
	mu.Lock()
	if state == stateStopping {
		mu.Unlock()
		return C.CString("")
	}
	generation++
	if runCancel != nil {
		runCancel()
		runCancel = nil
	}
	control := tailscaleControl
	tailscaleControl = nil
	inst := instance
	instance = nil
	state = stateStopped
	if inst != nil {
		state = stateStopping
	}
	stopSession := generation
	mu.Unlock()
	if control != nil {
		control.close()
	}
	if inst == nil {
		return C.CString("")
	}
	err := inst.Close()
	mu.Lock()
	if generation == stopSession {
		state = stateStopped
		if err != nil {
			lastErr = "stop: " + err.Error()
		}
	}
	mu.Unlock()
	if err != nil {
		return C.CString("stop: " + err.Error())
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
