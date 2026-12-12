//go:build linux && cgo

package main

/*
#include <stdlib.h>
extern char **environ;
static char **sb_process_environment(void) { return environ; }
*/
import "C"

import (
	"os"
	"strings"
	"sync"
	"unsafe"
)

var processEnvironmentOnce sync.Once

// The OHOS library bootstrap supplies a safe empty argv/envp. Restore the
// process environment before starting a core or remote client; never log it.
func restoreProcessEnvironment() {
	processEnvironmentOnce.Do(func() {
		pointer := C.sb_process_environment()
		if pointer == nil {
			return
		}
		var values []string
		for index := uintptr(0); index < 65536; index++ {
			value := *(**C.char)(unsafe.Add(unsafe.Pointer(pointer), index*unsafe.Sizeof(pointer)))
			if value == nil {
				break
			}
			values = append(values, C.GoString(value))
		}
		for _, value := range values {
			if key, content, ok := strings.Cut(value, "="); ok {
				_ = os.Setenv(key, content)
			}
		}
	})
}
