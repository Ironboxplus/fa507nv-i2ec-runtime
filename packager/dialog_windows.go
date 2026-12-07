//go:build windows

package main

import (
	"syscall"
	"unsafe"
)

func showErrorDialog(title, msg string) {
	u32 := syscall.NewLazyDLL("user32.dll")
	mb := u32.NewProc("MessageBoxW")
	tPtr, _ := syscall.UTF16PtrFromString(title)
	mPtr, _ := syscall.UTF16PtrFromString(msg)
	const mbOK = 0x00000000
	const mbIconError = 0x00000010
	_, _, _ = mb.Call(0, uintptr(unsafe.Pointer(mPtr)), uintptr(unsafe.Pointer(tPtr)), mbOK|mbIconError)
}
