package main

import (
	"encoding/binary"
	"errors"
	"fmt"
	"io"
	"syscall"
	"unsafe"

	"golang.org/x/sys/windows"
)

var ole = windows.NewLazySystemDLL("ole32.dll")
var kernel = windows.NewLazySystemDLL("kernel32.dll")

type formatEtc struct {
	format uint16
	device uintptr
	aspect uint32
	index  int32
	medium uint32
}

type storageMedium struct {
	kind   uint32
	handle unsafe.Pointer
	owner  uintptr
}

type dataObject struct{ query, addRef, release, getData uintptr }
type inputStream struct{ query, addRef, release, read uintptr }

func clipboardData(obj **dataObject, name string, index int32, kind uint32) (*storageMedium, error) {
	label, err := windows.UTF16PtrFromString(name)
	if err != nil {
		return nil, err
	}
	format, _, _ := user32.NewProc("RegisterClipboardFormatW").Call(uintptr(unsafe.Pointer(label)))
	if format == 0 {
		return nil, invalidFiles
	}
	spec := formatEtc{format: uint16(format), aspect: 1, index: index, medium: kind}
	medium := new(storageMedium)
	hr, _, _ := syscall.SyscallN((*obj).getData, uintptr(unsafe.Pointer(obj)), uintptr(unsafe.Pointer(&spec)), uintptr(unsafe.Pointer(medium)))
	if hr != 0 {
		return nil, fmt.Errorf("cannot read %s (0x%08x)", name, uint32(hr))
	}
	if medium.kind != kind || medium.handle == nil {
		medium.release()
		return nil, invalidFiles
	}
	return medium, nil
}

func (m *storageMedium) release() {
	ole.NewProc("ReleaseStgMedium").Call(uintptr(unsafe.Pointer(m)))
}

func descriptors(obj **dataObject) ([]fileEntry, error) {
	m, err := clipboardData(obj, "FileGroupDescriptorW", -1, 1)
	if err != nil {
		return nil, err
	}
	defer m.release()
	size, _, _ := kernel.NewProc("GlobalSize").Call(uintptr(m.handle))
	if size < 4 {
		return nil, invalidFiles
	}
	ptr, _, _ := kernel.NewProc("GlobalLock").Call(uintptr(m.handle))
	if ptr == 0 {
		return nil, invalidFiles
	}
	defer kernel.NewProc("GlobalUnlock").Call(uintptr(m.handle))
	data := make([]byte, min(size, 4+64*592))
	kernel.NewProc("RtlMoveMemory").Call(uintptr(unsafe.Pointer(&data[0])), ptr, uintptr(len(data)))
	needed := 4 + 592*int(binary.LittleEndian.Uint32(data))
	if needed > len(data) {
		return nil, invalidFiles
	}
	return parseFiles(data[:needed])
}

func streamFile(obj **dataObject, index int, size int64, dst io.Writer) error {
	m, err := clipboardData(obj, "FileContents", int32(index), 4)
	if err != nil {
		return err
	}
	defer m.release()
	stream := (**inputStream)(m.handle)
	buf := make([]byte, 1024*1024)
	for size > 0 {
		var got uint32
		count := min(int64(len(buf)), size)
		hr, _, _ := syscall.SyscallN((*stream).read, uintptr(m.handle), uintptr(unsafe.Pointer(&buf[0])), uintptr(count), uintptr(unsafe.Pointer(&got)))
		if hr > 1 || got == 0 || int64(got) > count {
			return io.ErrUnexpectedEOF
		}
		n, err := dst.Write(buf[:got])
		if err != nil {
			return err
		}
		if n != int(got) {
			return io.ErrShortWrite
		}
		size -= int64(got)
	}
	return nil
}

func moveExclusive(src, dst string) error {
	a, err := windows.UTF16PtrFromString(src)
	if err != nil {
		return err
	}
	b, err := windows.UTF16PtrFromString(dst)
	if err != nil {
		return err
	}
	return windows.MoveFile(a, b)
}

func pasteFiles(target string) error {
	hr, _, _ := ole.NewProc("OleInitialize").Call(0)
	if hr > 1 {
		return errors.New("cannot initialize OLE")
	}
	defer ole.NewProc("OleUninitialize").Call()
	seq := user32.NewProc("GetClipboardSequenceNumber")
	before, _, _ := seq.Call()
	var obj **dataObject
	hr, _, _ = ole.NewProc("OleGetClipboard").Call(uintptr(unsafe.Pointer(&obj)))
	if hr != 0 || obj == nil {
		return errors.New("file clipboard unavailable")
	}
	defer syscall.SyscallN((*obj).release, uintptr(unsafe.Pointer(obj)))
	entries, err := descriptors(obj)
	if err != nil {
		return err
	}
	var total int64
	for _, e := range entries {
		total += e.size
	}
	if message(fmt.Sprintf("Receive %d clipboard entries (%d bytes) in this folder?\n\n%s\n\nExisting files will be preserved.", len(entries), total, target), 0x124) != 6 {
		return nil
	}
	read := func(index int, size int64, dst io.Writer) error {
		if current, _, _ := seq.Call(); current != before {
			return errors.New("clipboard changed")
		}
		return streamFile(obj, index, size, dst)
	}
	publish := func(src, dst string) error {
		if current, _, _ := seq.Call(); current != before {
			return errors.New("clipboard changed")
		}
		return moveExclusive(src, dst)
	}
	if err := deliverFiles(target, entries, read, publish); err != nil {
		return err
	}
	message("Clipboard files received.", 0x40)
	return nil
}

func pasteDesktop() error {
	target, err := windows.KnownFolderPath(windows.FOLDERID_Desktop, 0)
	if err != nil {
		return err
	}
	return pasteFiles(target)
}
