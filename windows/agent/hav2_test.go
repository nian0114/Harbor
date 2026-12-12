package main

import (
	"bytes"
	"encoding/binary"
	"testing"
	"time"
)

func TestHAV2Resize(t *testing.T) {
	if markerBits(0x12345678) != 0x3a5c081234567896 {
		t.Fatal("marker vector")
	}
	var wire bytes.Buffer
	var enc encoder
	stream := hav2{origin: time.Now()}
	for i, h := range []int{720, 720, 1080, 720} {
		w := h * 16 / 9
		frame := make([]byte, w*h*4)
		stamp(frame, w*4, uint32(i+1))
		wire.Reset()
		if err := enc.sendRaw(&wire, frame, w, h, &stream); err != nil {
			t.Fatal(err)
		}
		p := wire.Bytes()
		if len(p) < 56 || string(p[:4]) != "HAV2" || p[4] != 48 || p[6] != []byte{1, 0, 3, 3}[i] ||
			binary.LittleEndian.Uint64(p[16:]) != uint64(i+1) ||
			int(binary.LittleEndian.Uint32(p[40:])) != len(p)-48 ||
			int(binary.LittleEndian.Uint16(p[10:])) != w ||
			int(binary.LittleEndian.Uint16(p[12:])) != h {
			t.Fatal("header", i)
		}
		if i != 1 && len(p) != 56+len(frame) {
			t.Fatal("missing full image", i)
		}
		if i == 1 && len(p) > 56+128*32*4 {
			t.Fatal("marker damage")
		}
		wire.Reset()
		if err := enc.sendRaw(&wire, frame, w, h, &stream); err != nil || wire.Len() != 0 {
			t.Fatal("duplicate")
		}
	}
}
