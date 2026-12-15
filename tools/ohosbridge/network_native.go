//go:build linux && cgo

package main

/*
#include <stdlib.h>
extern char* ohos_network_snapshot(void);
*/
import "C"
import (
	"fmt"
	"unsafe"
)

func readPlatformNetworks() (platformNetworkState, error) {
	value := C.ohos_network_snapshot()
	if value == nil {
		return platformNetworkState{}, fmt.Errorf("cannot allocate OHOS network snapshot")
	}
	defer C.free(unsafe.Pointer(value))
	return decodePlatformNetworks([]byte(C.GoString(value)))
}
