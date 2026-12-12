package main

import (
	"bytes"
	"image"
	"image/png"
	"unsafe"

	"golang.org/x/sys/windows"
)

var user32 = windows.NewLazySystemDLL("user32.dll")
var gdi32 = windows.NewLazySystemDLL("gdi32.dll")
var extractIcon = user32.NewProc("PrivateExtractIconsW")
var destroyIcon = user32.NewProc("DestroyIcon")
var drawIcon = user32.NewProc("DrawIconEx")
var createDC = gdi32.NewProc("CreateCompatibleDC")
var deleteDC = gdi32.NewProc("DeleteDC")
var createBitmap = gdi32.NewProc("CreateDIBSection")
var selectBitmap = gdi32.NewProc("SelectObject")
var deleteBitmap = gdi32.NewProc("DeleteObject")
var flushGDI = gdi32.NewProc("GdiFlush")

func applicationIcon(path string) []byte {
	if localExe(path) == "" {
		return nil
	}
	name, err := windows.UTF16PtrFromString(path)
	if err != nil {
		return nil
	}
	const side = 256
	var icon uintptr
	n, _, _ := extractIcon.Call(uintptr(unsafe.Pointer(name)), 0, side, side, uintptr(unsafe.Pointer(&icon)), 0, 1, 0)
	if n != 1 || icon == 0 {
		return nil
	}
	defer destroyIcon.Call(icon)
	dc, _, _ := createDC.Call(0)
	if dc == 0 {
		return nil
	}
	defer deleteDC.Call(dc)
	// Top-down, 32-bit BI_RGB BITMAPINFOHEADER.
	info := [11]int32{40, side, -side, 32<<16 | 1}
	var pixels *byte
	bitmap, _, _ := createBitmap.Call(dc, uintptr(unsafe.Pointer(&info)), 0, uintptr(unsafe.Pointer(&pixels)), 0, 0)
	if bitmap == 0 {
		return nil
	}
	defer deleteBitmap.Call(bitmap)
	old, _, _ := selectBitmap.Call(dc, bitmap)
	if old == 0 || pixels == nil {
		return nil
	}
	defer selectBitmap.Call(dc, old)
	bgra := unsafe.Slice(pixels, side*side*4)
	clear(bgra)
	ok, _, _ := drawIcon.Call(dc, 0, 0, icon, side, side, 0, 0, 3)
	if ok == 0 {
		return nil
	}
	flushGDI.Call()
	rgba := image.NewRGBA(image.Rect(0, 0, side, side))
	visible := false
	for i := 0; i < len(bgra); i += 4 {
		a := bgra[i+3]
		if a != 0 {
			visible = true
		}
		rgba.Pix[i], rgba.Pix[i+1], rgba.Pix[i+2], rgba.Pix[i+3] = min(bgra[i+2], a), min(bgra[i+1], a), min(bgra[i], a), a
	}
	if !visible {
		return nil
	}
	var out bytes.Buffer
	if png.Encode(&out, rgba) != nil {
		return nil
	}
	return out.Bytes()
}
