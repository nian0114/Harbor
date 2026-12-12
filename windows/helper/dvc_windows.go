package main

import (
	"unsafe"

	"golang.org/x/sys/windows"
)

var wts = windows.NewLazySystemDLL("wtsapi32.dll")
var openChannel = wts.NewProc("WTSVirtualChannelOpenEx")
var closeChannel = wts.NewProc("WTSVirtualChannelClose")
var readChannel = wts.NewProc("WTSVirtualChannelRead")
var writeChannel = wts.NewProc("WTSVirtualChannelWrite")

type helperChannel struct{ handle uintptr }

func (c helperChannel) Write(p []byte) (int, error) {
	if len(p) == 0 {
		return 0, nil
	}
	var n uint32
	ok, _, err := writeChannel.Call(c.handle, uintptr(unsafe.Pointer(&p[0])), uintptr(len(p)), uintptr(unsafe.Pointer(&n)))
	if ok == 0 {
		return 0, err
	}
	return int(n), nil
}

func (c helperChannel) Read(p []byte) (int, error) {
	// ACCEPT and ACK each fit in a single WTS CHANNEL_PDU_HEADER packet.
	var buf [1608]byte
	var n uint32
	ok, _, err := readChannel.Call(c.handle, 5000, uintptr(unsafe.Pointer(&buf[0])), uintptr(len(buf)), uintptr(unsafe.Pointer(&n)))
	if ok == 0 {
		return 0, err
	}
	return copyReply(p, buf[:n])
}

func exportChannel(text string) error {
	name := []byte("HarborHelper\x00")
	handle, _, err := openChannel.Call(0xffffffff, uintptr(unsafe.Pointer(&name[0])), 1)
	if handle == 0 {
		return err
	}
	defer closeChannel.Call(handle)
	return sendCatalog(helperChannel{handle}, text)
}
