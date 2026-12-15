package main

/*
#include <stdlib.h>
*/
import "C"

//export SBTailscaleRemoteStart
func SBTailscaleRemoteStart(directory, url, secret *C.char) *C.char {
	restoreProcessEnvironment()
	if err := startRemoteControl(C.GoString(directory), C.GoString(url), C.GoString(secret)); err != nil {
		return C.CString(err.Error())
	}
	return C.CString("")
}

//export SBTailscaleRemoteStop
func SBTailscaleRemoteStop() { stopRemoteControl() }
