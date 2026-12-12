package main

import "encoding/binary"

// Fixed-width hex dump. The source pixels repeat after 64 lines, avoiding
// differences in font rasterizers and installed system fonts across machines.
var glyphs = [...]uint16{
	0o75557, 0o26227, 0o71747, 0o71717, 0o55711, 0o74717, 0o74757, 0o71111,
	0o75757, 0o75717, 0o25755, 0o65656, 0o74447, 0o65556, 0o74647, 0o74644,
}

const textWidth = 640
const textHeight = 64 * 16

type sceneGenerator struct {
	text []byte
	tile []byte
}

func (g *sceneGenerator) makeText() {
	g.text = make([]byte, textWidth*textHeight*4)
	for y := 0; y < textHeight; y++ {
		for x := 0; x < textWidth; x++ {
			line, col := y/16, x/10
			digit := ((line*17 + col*23) ^ (line * col)) & 15
			color := uint32(0xff172332)
			if x%10 < 6 && y%16 < 10 && glyphs[digit]>>(14-(y%16)/2*3-(x%10)/2)&1 != 0 {
				color = 0xffe2ebfa
				if col < 8 {
					color = 0xff38bda4
				}
			}
			binary.LittleEndian.PutUint32(g.text[(y*textWidth+x)*4:], color)
		}
	}
}

func (g *sceneGenerator) paint(scene string, p []byte, w, h, n int, initial bool) {
	switch scene {
	case "drag":
		patternV2(p, w, n, initial)
		return
	case "scroll", "static":
		if scene == "static" && !initial {
			return
		}
		if initial {
			for i := 0; i < len(p); i += 4 {
				binary.LittleEndian.PutUint32(p[i:], 0xff101a25)
			}
		}
		if g.text == nil {
			g.makeText()
		}
		for row := 0; row < 320; row++ {
			src := ((row + n*3) % textHeight) * textWidth * 4
			dst := ((row+128)*w + 64) * 4
			copy(p[dst:dst+textWidth*4], g.text[src:src+textWidth*4])
		}
	case "motion":
		if g.tile == nil {
			g.tile = make([]byte, 4096*4)
			for i := 0; i < 4096; i++ {
				color := uint32(i*0x153749)&0xffffff | 0xff000000
				binary.LittleEndian.PutUint32(g.tile[i*4:], color)
			}
		}
		for y := 0; y < h; y++ {
			src := ((y*11 + n*(y/32+3)) % 2048) * 4
			copy(p[y*w*4:(y+1)*w*4], g.tile[src:src+w*4])
		}
	}
	stamp(p, w*4, uint32(n+1))
}
