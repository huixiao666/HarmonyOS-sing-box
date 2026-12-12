//go:build linux && arm64 && cgo

// This file is added to runtime only by the OHOS build overlay.
package runtime

import "unsafe"

//go:cgo_import_static sb_ohos_load_g
//go:linkname ohosLoadSymbol sb_ohos_load_g
var ohosLoadSymbol byte

//go:cgo_import_static sb_ohos_save_g
//go:linkname ohosSaveSymbol sb_ohos_save_g
var ohosSaveSymbol byte

var ohosLoadG = unsafe.Pointer(&ohosLoadSymbol)
var ohosSaveG = unsafe.Pointer(&ohosSaveSymbol)
