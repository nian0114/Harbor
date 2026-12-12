// Harbor Agent video sender. The caller owns the source and transport.
package main

import (
	"bytes"
	"encoding/binary"
	"flag"
	"fmt"
	"io"
	"os"
	"time"
)

const width, height = 1280, 720
const stride = width * 4

type encoder struct {
	previous, packet []byte
	serial           uint64
	wire             int64
}

func (e *encoder) send(out io.Writer, pixels []byte) error {
	x, y, right, bottom := 0, 0, width, height
	if e.previous != nil {
		x, y, right, bottom = width, height, 0, 0
		for row := 0; row < height; row++ {
			start := row * stride
			a, b := pixels[start:start+stride], e.previous[start:start+stride]
			if bytes.Equal(a, b) {
				continue
			}
			y = min(y, row)
			bottom = row + 1
			// Compare 16-pixel groups on changed rows only.
			for l := 0; l < x; l += 16 {
				if !bytes.Equal(a[l*4:l*4+64], b[l*4:l*4+64]) {
					x = l
					break
				}
			}
			for r := width; r > right; r -= 16 {
				if !bytes.Equal(a[r*4-64:r*4], b[r*4-64:r*4]) {
					right = r
					break
				}
			}
		}
		if bottom == 0 {
			return nil
		}
	} else {
		e.previous = make([]byte, stride*height)
		e.packet = make([]byte, 0, 20+stride*height)
	}
	p := append(e.packet[:0], "HAV1"...)
	p = binary.LittleEndian.AppendUint64(p, e.serial+1)
	for _, v := range []int{x, y, right - x, bottom - y} {
		p = binary.LittleEndian.AppendUint16(p, uint16(v))
	}
	for row := y; row < bottom; row++ {
		start, end := row*stride+x*4, row*stride+right*4
		p = append(p, pixels[start:end]...)
	}
	n, err := out.Write(p)
	if err != nil {
		return err
	}
	if n != len(p) {
		return io.ErrShortWrite
	}
	for row := y; row < bottom; row++ {
		start, end := row*stride+x*4, row*stride+right*4
		copy(e.previous[start:end], pixels[start:end])
	}
	e.serial++
	e.wire += int64(n)
	return nil
}

func pattern(p []byte, n int) {
	if n == 0 {
		for i := 0; i < len(p); i += 4 {
			binary.LittleEndian.PutUint32(p[i:], 0xff172332)
		}
	}
	// Moving block with a binary frame number inside it.
	x := width/2 - 64 + absOffset(n)
	for row := 300; row < 420; row++ {
		for col := -4; col < 132; col++ {
			color := uint32(0xff172332)
			if col >= 0 && col < 128 {
				color = 0xff38bda4
				if row >= 340 && row < 380 && (n+1)>>(col/8)&1 != 0 {
					color = 0xfff6dd96
				}
			}
			binary.LittleEndian.PutUint32(p[row*stride+(x+col)*4:], color)
		}
	}
}

func absOffset(n int) int {
	phase := n % 512
	return 4 * (min(phase, 512-phase) - 128)
}

func run() error {
	source := flag.String("source", "", "pattern or bgra (1280x720 stdin)")
	fps := flag.Int("fps", 120, "pattern frames per second")
	seconds := flag.Int("seconds", 9, "pattern duration")
	flag.Parse()
	if (*source != "pattern" && *source != "bgra") || *fps < 1 || *fps > 240 || *seconds < 1 || *seconds > 120 {
		return fmt.Errorf("expected -source pattern|bgra, fps 1..240, seconds 1..120")
	}
	var e encoder
	pixels := make([]byte, stride*height)
	start := time.Now()
	for n := 0; ; n++ {
		if *source == "pattern" {
			if n >= *fps**seconds {
				break
			}
			time.Sleep(time.Until(start.Add(time.Duration(n) * time.Second / time.Duration(*fps))))
			pattern(pixels, n)
		} else {
			_, err := io.ReadFull(os.Stdin, pixels)
			if err == io.EOF {
				break
			}
			if err != nil {
				return err
			}
		}
		if err := e.send(os.Stdout, pixels); err != nil {
			return err
		}
	}
	fmt.Fprintf(os.Stderr, "Agent frames=%d bytes=%d elapsed=%.3f\n", e.serial, e.wire, time.Since(start).Seconds())
	return nil
}
func main() {
	if err := run(); err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
}
