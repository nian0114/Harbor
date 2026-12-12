package main

import (
	"bytes"
	"encoding/binary"
	"io"
	"testing"
	"time"
)

func TestSceneActivity(t *testing.T) {
	for _, scene := range []string{"static", "drag", "scroll", "motion"} {
		var generator sceneGenerator
		var e encoder
		stream := hav2{origin: time.Now()}
		pixels := make([]byte, 1920*1080*4)
		for n := 0; n < 4; n++ {
			generator.paint(scene, pixels, 1920, 1080, n, n == 0)
			if err := e.sendRaw(io.Discard, pixels, 1920, 1080, &stream); err != nil {
				t.Fatal(err)
			}
			if !bytes.Equal(pixels, e.previous) {
				t.Fatal("scene reconstruction", scene, n)
			}
		}
		if scene == "static" && e.serial != 1 || scene != "static" && e.serial != 4 {
			t.Fatal(scene, e.serial)
		}
	}
}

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

func TestDistantDamageAndFragmentation(t *testing.T) {
	const w, h = 1920, 1080
	var e encoder
	stream := hav2{origin: time.Now()}
	var wire bytes.Buffer
	frame, decoded := make([]byte, w*h*4), make([]byte, w*h*4)
	for i, want := range []int{1, 2, 1, 2} {
		switch i {
		case 1, 3:
			for y := 0; y < 4; y++ {
				frame[y*w*4]++
				frame[(y+1)*w*4-1]++
			}
		case 2:
			for n := 0; n < 65; n++ {
				frame[(n+10)*2*w*4]++
			}
		}
		wire.Reset()
		if err := e.sendRaw(&wire, frame, w, h, &stream); err != nil {
			t.Fatal(err)
		}
		p := wire.Bytes()
		field := func(k int) int { return int(binary.LittleEndian.Uint16(p[k:])) }
		if field(14) != want {
			t.Fatalf("frame %d: %d regions", i, field(14))
		}
		if want == 2 && len(p) != 48+2*(8+16*4*4) {
			t.Fatal("unnecessary payload")
		}
		pos := 48
		for j := 0; j < want; j++ {
			x, y, rw, rh := field(pos), field(pos+2), field(pos+4), field(pos+6)
			pos += 8
			for row := y; row < y+rh; row++ {
				start := (row*w + x) * 4
				copy(decoded[start:start+rw*4], p[pos:pos+rw*4])
				pos += rw * 4
			}
		}
		if pos != len(p) || !bytes.Equal(frame, decoded) {
			t.Fatalf("frame %d mismatch", i)
		}
	}
}
