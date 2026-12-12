package main

import (
	"bytes"
	"encoding/binary"
	"encoding/hex"
	"io"
	"os"
	"strings"
	"testing"
	"testing/iotest"
)

type duplex struct {
	io.Reader
	io.Writer
}

func TestCatalogFragments(t *testing.T) {
	text := "HarborRemoteApps/2 " + strings.Repeat("a", 65536)
	var wire bytes.Buffer
	accept, _ := helperFrame(2, nil)
	ack, _ := helperFrame(3, nil)
	if err := sendCatalog(duplex{bytes.NewReader(append(accept, ack...)), &wire}, text); err != nil {
		t.Fatal(err)
	}
	wire.Next(12)
	for start := 0; start < len(text); start += dvcMax - 8 {
		header := wire.Next(12)
		if len(header) != 12 || header[6] != 17 {
			t.Fatal("missing part")
		}
		n := int(binary.LittleEndian.Uint32(header[8:]))
		data := wire.Next(n)
		if n > 65536 || len(data) != n || int(binary.LittleEndian.Uint32(data)) != len(text) ||
			int(binary.LittleEndian.Uint32(data[4:])) != start || string(data[8:]) != text[start:start+n-8] {
			t.Fatal("bad fragment")
		}
	}
	if wire.Len() != 0 {
		t.Fatal("trailing data")
	}
}

func TestWTSReply(t *testing.T) {
	reply, _ := helperFrame(3, nil)
	pdu := append([]byte{12, 0, 0, 0, 3, 0, 0, 0}, reply...)
	buf := make([]byte, 12)
	if n, err := copyReply(buf, pdu); err != nil || n != 12 || !bytes.Equal(buf, reply) {
		t.Fatal("bad WTS reply")
	}
	for _, bad := range [][]byte{nil, pdu[:19], append(pdu, 0)} {
		if _, err := copyReply(buf, bad); err == nil {
			t.Fatal("bad WTS size accepted")
		}
	}
	pdu[4] = 1
	if _, err := copyReply(buf, pdu); err == nil {
		t.Fatal("accepted incomplete reply")
	}
}

func TestDVCExchange(t *testing.T) {
	data, err := os.ReadFile("../../docs/api/dvc-v1.txt")
	if err != nil {
		t.Fatal(err)
	}
	var v [][]byte
	for _, s := range strings.Fields(string(data)) {
		b, err := hex.DecodeString(s)
		if err != nil {
			t.Fatal(err)
		}
		v = append(v, b)
	}
	var output bytes.Buffer
	replies := append(v[1], v[3]...)
	if err := sendCatalog(duplex{iotest.OneByteReader(bytes.NewReader(replies)), &output}, "abc"); err != nil {
		t.Fatal(err)
	}
	if !bytes.Equal(output.Bytes(), append(v[0], v[2]...)) {
		t.Fatal("wire mismatch")
	}
	for _, bad := range [][]byte{v[5], v[3], v[1], replies[:23], append(v[1], v[7]...)} {
		output.Reset()
		if sendCatalog(duplex{bytes.NewReader(bad), &output}, "abc") == nil {
			t.Fatal("accepted invalid reply")
		}
		if !bytes.HasPrefix(bad, v[1]) && output.Len() != 12 {
			t.Fatal("sent aliases before accept")
		}
	}
	for _, n := range []int{0, 65537} {
		output.Reset()
		if sendCatalog(&output, strings.Repeat("x", n)) == nil || output.Len() != 0 {
			t.Fatal("invalid size")
		}
	}
}
