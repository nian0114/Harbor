package main

import (
	"bytes"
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
