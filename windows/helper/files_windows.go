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

// IProgressDialog (shlobj.h), Windows x64.
type progressDialog struct {
	query, addRef, release, start, stop, title, animation, cancelled, progress, progress64 uintptr
}

func startFileProgress(total int64) (**progressDialog, error) {
	clsid := windows.GUID{Data1: 0xf8383852, Data2: 0xfcd3, Data3: 0x11d1, Data4: [8]byte{0xa6, 0xb9, 0, 0x60, 0x97, 0xdf, 0x5b, 0xd4}}
	iid := windows.GUID{Data1: 0xebbc7c04, Data2: 0x315e, Data3: 0x11d2, Data4: [8]byte{0xb6, 0x2f, 0, 0x60, 0x97, 0xdf, 0x5b, 0xd4}}
	var dialog **progressDialog
	hr, _, _ := createObject.Call(uintptr(unsafe.Pointer(&clsid)), 0, 1, uintptr(unsafe.Pointer(&iid)), uintptr(unsafe.Pointer(&dialog)))
	if hr != 0 || dialog == nil {
		return nil, errors.New("cannot create file progress dialog")
	}
	title, _ := windows.UTF16PtrFromString("Harbor - Receiving clipboard files")
	syscall.SyscallN((*dialog).title, uintptr(unsafe.Pointer(dialog)), uintptr(unsafe.Pointer(title)))
	hr, _, _ = syscall.SyscallN((*dialog).start, uintptr(unsafe.Pointer(dialog)), 0, 0, 0, 0)
	if hr != 0 {
		syscall.SyscallN((*dialog).release, uintptr(unsafe.Pointer(dialog)))
		return nil, errors.New("cannot start file progress dialog")
	}
	syscall.SyscallN((*dialog).progress64, uintptr(unsafe.Pointer(dialog)), 0, uintptr(max(total, 1)))
	return dialog, nil
}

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

func streamFile(obj **dataObject, index int, size int64, dst io.Writer, check func() error, advance func(int)) error {
	m, err := clipboardData(obj, "FileContents", int32(index), 4)
	if err != nil {
		return err
	}
	defer m.release()
	stream := (**inputStream)(m.handle)
	return copyClipboardStream(dst, size, func(buf []byte) (int, error) {
		var got uint32
		hr, _, _ := syscall.SyscallN((*stream).read, uintptr(m.handle), uintptr(unsafe.Pointer(&buf[0])), uintptr(len(buf)), uintptr(unsafe.Pointer(&got)))
		if hr > 1 {
			return 0, io.ErrUnexpectedEOF
		}
		return int(got), nil
	}, check, advance)
}

func moveExclusive(src, dst string) error {
	a, err := windows.UTF16PtrFromString(movePath(src))
	if err != nil {
		return err
	}
	b, err := windows.UTF16PtrFromString(movePath(dst))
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
	sequence := func() uintptr {
		n, _, _ := seq.Call()
		return n
	}
	var obj **dataObject
	release := func() {
		if obj != nil {
			syscall.SyscallN((*obj).release, uintptr(unsafe.Pointer(obj)))
			obj = nil
		}
	}
	defer release()
	entries, before, err := stableClipboard(sequence, func() ([]fileEntry, error) {
		release()
		hr, _, _ := ole.NewProc("OleGetClipboard").Call(uintptr(unsafe.Pointer(&obj)))
		if hr != 0 || obj == nil {
			return nil, errors.New("file clipboard unavailable")
		}
		return descriptors(obj)
	})
	if err != nil {
		return err
	}
	folder, err := snapshotFolder(target)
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
	if sequence() != before {
		return clipboardChanged
	}
	dialog, err := startFileProgress(total)
	if err != nil {
		if message("The progress dialog is unavailable. Continue receiving files without a Cancel button?", 0x134) != 6 {
			return nil
		}
	} else {
		defer syscall.SyscallN((*dialog).release, uintptr(unsafe.Pointer(dialog)))
	}
	cancelled := errors.New("file transfer cancelled")
	check := func() error {
		if dialog != nil {
			if stop, _, _ := syscall.SyscallN((*dialog).cancelled, uintptr(unsafe.Pointer(dialog))); stop != 0 {
				return cancelled
			}
		}
		if sequence() != before {
			return clipboardChanged
		}
		return nil
	}
	var done int64
	advance := func(n int) {
		done += int64(n)
		if dialog != nil {
			syscall.SyscallN((*dialog).progress64, uintptr(unsafe.Pointer(dialog)), uintptr(done), uintptr(total))
		}
	}
	read := func(index int, size int64, dst io.Writer) error {
		if err := check(); err != nil {
			return err
		}
		return streamFile(obj, index, size, dst, check, advance)
	}
	err = folder.deliver(entries, read, moveExclusive, check)
	if dialog != nil {
		syscall.SyscallN((*dialog).stop, uintptr(unsafe.Pointer(dialog)))
	}
	if err == cancelled {
		return nil
	}
	if errors.Is(err, cancelled) {
		message(err.Error(), 0x30)
		return nil
	}
	if err != nil {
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
