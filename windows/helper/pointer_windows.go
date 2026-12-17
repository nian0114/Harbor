package main

import (
	"syscall"
	"time"
	"unsafe"

	"golang.org/x/sys/windows"
)

// IShellWindows and IWebBrowser2 vtable offsets from exdisp.h (Windows x64).
type shellWindows struct {
	dispatch    [7]uintptr
	count, item uintptr
}
type browser struct {
	dispatch [30]uintptr
	location uintptr
	unused   [6]uintptr
	hwnd     uintptr
}

func browserLocation(item **dataObject, root uintptr) (string, bool) {
	defer syscall.SyscallN((*item).release, uintptr(unsafe.Pointer(item)))
	iid := windows.GUID{Data1: 0xd30c1661, Data2: 0xcdaf, Data3: 0x11d0, Data4: [8]byte{0x8a, 0x3e, 0, 0xc0, 0x4f, 0xc9, 0xe2, 0x6e}}
	var view **browser
	hr, _, _ := syscall.SyscallN((*item).query, uintptr(unsafe.Pointer(item)), uintptr(unsafe.Pointer(&iid)), uintptr(unsafe.Pointer(&view)))
	if hr != 0 || view == nil {
		return "", false
	}
	defer syscall.SyscallN((*view).dispatch[2], uintptr(unsafe.Pointer(view)))
	var hwnd uintptr
	hr, _, _ = syscall.SyscallN((*view).hwnd, uintptr(unsafe.Pointer(view)), uintptr(unsafe.Pointer(&hwnd)))
	if hr != 0 || hwnd != root {
		return "", false
	}
	var location *uint16
	hr, _, _ = syscall.SyscallN((*view).location, uintptr(unsafe.Pointer(view)), uintptr(unsafe.Pointer(&location)))
	if hr != 0 || location == nil {
		return "", true
	}
	defer windows.NewLazySystemDLL("oleaut32.dll").NewProc("SysFreeString").Call(uintptr(unsafe.Pointer(location)))
	return windows.UTF16PtrToString(location), true
}

func pointerRoot() uintptr {
	var point [2]int32
	ok, _, _ := user32.NewProc("GetCursorPos").Call(uintptr(unsafe.Pointer(&point[0])))
	if ok == 0 {
		return 0
	}
	packed := uint64(uint32(point[0])) | uint64(uint32(point[1]))<<32
	child, _, _ := user32.NewProc("WindowFromPoint").Call(uintptr(packed))
	root, _, _ := user32.NewProc("GetAncestor").Call(child, 2)
	return root
}

func pastePointer() error {
	// A console allocated by Explorer can cover the folder during hit testing.
	// Detach only this GUI operation, leaving CLI output (e.g. --version) intact.
	kernel.NewProc("FreeConsole").Call()
	if message("Receive clipboard files in an Explorer folder?\n\nAfter OK, move the pointer over the open destination window within three seconds.", 0x41) != 1 {
		return nil
	}
	time.Sleep(3 * time.Second)
	root := pointerRoot()
	if root == 0 {
		return noFolder
	}
	hr, _, _ := ole.NewProc("OleInitialize").Call(0)
	if hr > 1 {
		return noFolder
	}
	defer ole.NewProc("OleUninitialize").Call()
	clsid := windows.GUID{Data1: 0x9ba05972, Data2: 0xf6a8, Data3: 0x11cf, Data4: [8]byte{0xa4, 0x42, 0, 0xa0, 0xc9, 0x0a, 0x8f, 0x39}}
	iid := windows.GUID{Data1: 0x85cb6900, Data2: 0x4d95, Data3: 0x11cf, Data4: [8]byte{0x96, 0x0c, 0, 0x80, 0xc7, 0xf4, 0xee, 0x85}}
	var shell **shellWindows
	hr, _, _ = createObject.Call(uintptr(unsafe.Pointer(&clsid)), 0, 4, uintptr(unsafe.Pointer(&iid)), uintptr(unsafe.Pointer(&shell)))
	if hr != 0 || shell == nil {
		return noFolder
	}
	defer syscall.SyscallN((*shell).dispatch[2], uintptr(unsafe.Pointer(shell)))
	var count int32
	hr, _, _ = syscall.SyscallN((*shell).count, uintptr(unsafe.Pointer(shell)), uintptr(unsafe.Pointer(&count)))
	if hr != 0 || count < 1 || count > 1024 {
		return noFolder
	}
	var locations []string
	for i := int32(0); i < count; i++ {
		// VARIANT by value is passed indirectly on x64. VT_I4 selects the index.
		index := [3]uint64{3, uint64(i), 0}
		var item **dataObject
		hr, _, _ = syscall.SyscallN((*shell).item, uintptr(unsafe.Pointer(shell)), uintptr(unsafe.Pointer(&index)), uintptr(unsafe.Pointer(&item)))
		if hr != 0 || item == nil {
			continue
		}
		if location, match := browserLocation(item, root); match {
			locations = append(locations, location)
		}
	}
	target, err := explorerFolder(locations)
	if err != nil || pointerRoot() != root {
		return noFolder
	}
	drive, err := windows.UTF16PtrFromString(target[:3])
	if err != nil {
		return noFolder
	}
	switch windows.GetDriveType(drive) {
	case windows.DRIVE_FIXED, windows.DRIVE_REMOVABLE, windows.DRIVE_RAMDISK:
		return pasteFiles(target)
	default:
		return noFolder
	}
}
