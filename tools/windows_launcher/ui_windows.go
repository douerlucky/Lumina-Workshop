package main

import (
	"fmt"
	"runtime"
	"syscall"
	"unsafe"
)

var user32 = syscall.NewLazyDLL("user32.dll")

func wide(text string) *uint16 {
	p, _ := syscall.UTF16PtrFromString(text)
	return p
}

func showError(message string) {
	const mbIconError = 0x10
	user32.NewProc("MessageBoxW").Call(0, uintptr(unsafe.Pointer(wide(message))),
		uintptr(unsafe.Pointer(wide("The Prompt Game"))), mbIconError)
}

// A system STATIC control keeps startup feedback visible without a console,
// additional GUI libraries, or a permanent installer.
func startProgress(headless bool) (update func(int), closeWindow func()) {
	if headless {
		return func(int) {}, func() {}
	}
	runtime.LockOSThread()
	const (
		style      = 0x80000000 | 0x10000000 | 0x00800000 | 0x201 // popup, visible, border, centered
		toolWindow = 0x80
		width      = 360
		height     = 64
	)
	metrics := user32.NewProc("GetSystemMetrics")
	w, _, _ := metrics.Call(0)
	h, _, _ := metrics.Call(1)
	window, _, _ := user32.NewProc("CreateWindowExW").Call(toolWindow,
		uintptr(unsafe.Pointer(wide("STATIC"))), 0, style, (w-width)/2, (h-height)/2,
		width, height, 0, 0, 0, 0)
	if window == 0 {
		runtime.UnlockOSThread()
		return func(int) {}, func() {}
	}
	font, _, _ := syscall.NewLazyDLL("gdi32.dll").NewProc("GetStockObject").Call(17) // DEFAULT_GUI_FONT
	user32.NewProc("SendMessageW").Call(window, 0x30, font, 1)                       // WM_SETFONT

	setText := user32.NewProc("SetWindowTextW")
	repaint := user32.NewProc("UpdateWindow")
	peek := user32.NewProc("PeekMessageW")
	dispatch := user32.NewProc("DispatchMessageW")
	last := -1
	update = func(percent int) {
		if percent != last {
			label := wide(fmt.Sprintf("The Prompt Game    正在准备游戏…  %d%%", percent))
			setText.Call(window, uintptr(unsafe.Pointer(label)))
			repaint.Call(window)
			last = percent
		}
		var msg [8]uintptr // storage for a Win32 MSG
		for {
			ok, _, _ := peek.Call(uintptr(unsafe.Pointer(&msg)), window, 0, 0, 1)
			if ok == 0 {
				break
			}
			dispatch.Call(uintptr(unsafe.Pointer(&msg)))
		}
	}
	update(0)
	return update, func() {
		user32.NewProc("DestroyWindow").Call(window)
		runtime.UnlockOSThread()
	}
}
