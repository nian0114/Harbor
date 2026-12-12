package main

import (
	"bytes"
	"encoding/binary"
	"testing"
)

func TestReconstruction(t *testing.T) {
	var e encoder
	frame := make([]byte, stride*height)
	decoded := make([]byte, len(frame))
	for i := 0; i < 7; i++ {
		switch i {
		case 0:
			pattern(frame, 0)
		case 1:
			pattern(frame, 1)
		case 2:
			frame[0] = 1
			frame[len(frame)-1] = 2
		case 3:
			frame[stride+128] = 17
		case 4:
			frame[4*stride+512] = 2
			frame[6*stride+64] = 9
		case 5:
			frame[len(frame)-7] = 10
		}
		var out bytes.Buffer
		if err := e.send(&out, frame); err != nil {
			t.Fatal(err)
		}
		if i == 6 {
			if out.Len() != 0 || e.serial != 6 {
				t.Fatal("duplicate transmitted")
			}
			continue
		}
		p := out.Bytes()
		if string(p[:4]) != "HAV1" || binary.LittleEndian.Uint64(p[4:]) != uint64(i+1) {
			t.Fatal("header")
		}
		field := func(k int) int { return int(binary.LittleEndian.Uint16(p[k:])) }
		x, y, w, h := field(12), field(14), field(16), field(18)
		if len(p) != 20+w*h*4 || i == 3 && w*h != 16 {
			t.Fatal("invalid payload length")
		}
		for row := 0; row < h; row++ {
			start := (y+row)*stride + x*4
			copy(decoded[start:start+w*4], p[20+row*w*4:])
		}
		if !bytes.Equal(decoded, frame) {
			t.Fatalf("frame %d", i)
		}
	}
}
