package main

import (
	"bytes"
	"encoding/binary"
	"fmt"
	"io"
	"time"
)

type hav2 struct {
	origin time.Time
	w, h   int
}

func hello(fps int) []byte {
	p := []byte{'H', 'A', 'V', '2', 16, 0, 0, 1}
	for _, v := range []int{1920, 1080, fps, 0} {
		p = binary.LittleEndian.AppendUint16(p, uint16(v))
	}
	return p
}

type rect struct{ x, y, right, bottom int }

// Zero means the enclosing rectangle is cheaper or the list is too long.
func splitDamage(out []rect, current, previous []byte, stride, x, y, right, bottom int) int {
	n, cost := 0, 0
	single := 8 + (right-x)*(bottom-y)*4
	for row := y; row < bottom; row++ {
		base := row * stride
		left := -1
		for col := x; col <= right; col += 16 {
			offset := base + col*4
			if col < right && !bytes.Equal(current[offset:offset+64], previous[offset:offset+64]) {
				if left < 0 {
					left = col
				}
				continue
			}
			if left < 0 {
				continue
			}
			cost += (col - left) * 4
			i := n - 1
			for ; i >= 0; i-- {
				if out[i].bottom == row && out[i].x == left && out[i].right == col {
					break
				}
			}
			if i < 0 {
				if n == len(out) {
					return 0
				}
				out[n] = rect{left, row, col, row + 1}
				n++
				cost += 8
			} else {
				out[i].bottom++
			}
			if cost >= single {
				return 0
			}
			left = -1
		}
	}
	return n
}

func (s *hav2) frame(p []byte, w, h int, key bool, seq uint64, capture time.Time, count int) []byte {
	flags := byte(0)
	if key {
		flags = 1
		if s.w != 0 {
			flags |= 2
		}
	}
	s.w, s.h = w, h
	p = append(p, 'H', 'A', 'V', '2', 48, 0, flags, 0, 0, 1)
	for _, v := range []int{w, h, count} {
		p = binary.LittleEndian.AppendUint16(p, uint16(v))
	}
	p = binary.LittleEndian.AppendUint64(p, seq)
	p = binary.LittleEndian.AppendUint64(p, uint64(capture.Sub(s.origin)))
	p = binary.LittleEndian.AppendUint64(p, 0)
	return binary.LittleEndian.AppendUint64(p, 0)
}

func markerBits(n uint32) uint64 {
	var crc byte
	for i := 0; i < 4; i++ {
		crc ^= byte(n >> (8 * i))
		for bit := 0; bit < 8; bit++ {
			if crc&128 != 0 {
				crc = crc<<1 ^ 7
			} else {
				crc <<= 1
			}
		}
	}
	return uint64(n)<<8 | uint64(crc)<<40 | 0x3a5c000000000096
}

func stamp(p []byte, stride int, n uint32) {
	bits := markerBits(n)
	for y := 0; y < 32; y++ {
		for x := 0; x < 128; x++ {
			color := uint32(0xff101010)
			if bits>>(16*(y/8)+x/8)&1 != 0 {
				color = 0xffebebeb
			}
			binary.LittleEndian.PutUint32(p[(64+y)*stride+(64+x)*4:], color)
		}
	}
}

func patternV2(p []byte, w int, n int, initial bool) {
	if initial {
		for i := 0; i < len(p); i += 4 {
			binary.LittleEndian.PutUint32(p[i:], 0xff172332)
		}
	}
	left := w/2 - 64 + absOffset(n)
	for y := 100; y < 220; y++ {
		for x := -4; x < 132; x++ {
			color := uint32(0xff172332)
			if x >= 0 && x < 128 {
				color = 0xff38bda4
			}
			binary.LittleEndian.PutUint32(p[(y*w+left+x)*4:], color)
		}
	}
	stamp(p, w*4, uint32(n+1))
}

func runV2(in io.Reader, out io.Writer, source string, h, fps, seconds, resize int, scene string) error {
	if h == 0 {
		h = 1080
	}
	switch scene {
	case "static", "scroll", "motion":
		if source != "pattern" || scene == "static" && resize != 0 {
			return fmt.Errorf("scene requires pattern input and static cannot resize")
		}
	case "drag":
	default:
		return fmt.Errorf("unknown scene %q", scene)
	}
	if (source != "pattern" && source != "bgra") || (h != 720 && h != 1080) || fps < 1 || fps > 240 || seconds < 1 || seconds > 3601 ||
		(resize != 0 && (source != "pattern" || resize < 2 || resize > fps*seconds)) {
		return fmt.Errorf("invalid HAV2 source, dimensions, timing or resize")
	}
	if n, err := out.Write(hello(fps)); err != nil {
		return err
	} else if n != 16 {
		return io.ErrShortWrite
	}
	stream := hav2{origin: time.Now()}
	var e encoder
	var pixels []byte
	var generator sceneGenerator
	for n := 0; ; n++ {
		if source == "pattern" && n >= fps*seconds {
			break
		}
		if n+1 == resize {
			h = 1800 - h
		}
		w := h * 16 / 9
		initial := len(pixels) != w*h*4
		if initial {
			pixels = make([]byte, w*h*4)
		}
		if source == "pattern" {
			time.Sleep(time.Until(stream.origin.Add(time.Duration(n) * time.Second / time.Duration(fps))))
			generator.paint(scene, pixels, w, h, n, initial)
		} else {
			_, err := io.ReadFull(in, pixels)
			if err == io.EOF {
				break
			}
			if err != nil {
				return err
			}
		}
		if err := e.sendRaw(out, pixels, w, h, &stream); err != nil {
			return err
		}
	}
	return e.report(stream.origin, 16)
}
