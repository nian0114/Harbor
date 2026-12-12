package main

import (
	"encoding/binary"
	"errors"
	"io"
	"os"
	"path/filepath"
	"testing"
	"unicode/utf16"
)

func listFixture(names ...string) []byte {
	b := make([]byte, 4+592*len(names))
	le := binary.LittleEndian
	le.PutUint32(b, uint32(len(names)))
	for i, name := range names {
		d := b[4+592*i:]
		if name[0] == '/' {
			name = name[1:]
			le.PutUint32(d, 4)
			le.PutUint32(d[36:], 16)
		} else {
			le.PutUint32(d, 68)
			le.PutUint32(d[68:], 3)
		}
		for j, u := range utf16.Encode([]rune(name)) {
			le.PutUint16(d[72+j*2:], u)
		}
	}
	return b
}

func TestFileListLimits(t *testing.T) {
	for _, names := range [][]string{{"..\\bad"}, {"A", "a"}, {"CON.txt"}, {"name."}, {"x:bad"}, {"C:\\foo"}, {"dir\\orphan"}, {"a", "a\\child"}, {"a\\..\\b"}, {"/dir", "dir\\foo/bar"}} {
		if _, err := parseFiles(listFixture(names...)); err == nil {
			t.Fatal(names)
		}
	}
	b := listFixture("wide.bin")
	binary.LittleEndian.PutUint32(b[68:], 1)
	files, err := parseFiles(b)
	if err != nil || files[0].size != 1<<32+3 {
		t.Fatal(files, err)
	}
	if _, err := parseFiles(b[:len(b)-1]); err == nil {
		t.Fatal("short input")
	}
}

func TestReceiveFiles(t *testing.T) {
	entries, err := parseFiles(listFixture("root\\a b.txt", "/root\\empty", "/root"))
	if err != nil {
		t.Fatal(err)
	}
	base := t.TempDir()
	target := filepath.Join(base, "root")
	for _, mode := range []string{"short", "cancel", "ok", "conflict"} {
		read := func(index int, size int64, out io.Writer) error {
			if mode == "conflict" || index != 0 || size != 3 {
				t.Fatal(mode, index, size)
			}
			if _, err := os.Stat(target); !os.IsNotExist(err) {
				t.Fatal("premature publication")
			}
			if mode == "short" {
				return nil
			}
			if mode == "cancel" {
				return io.ErrClosedPipe
			}
			_, err := out.Write([]byte("abc"))
			return err
		}
		err := deliverFiles(base, entries, read, os.Rename)
		if mode == "ok" && err != nil {
			t.Fatal(err)
		}
		if mode == "conflict" && !errors.Is(err, os.ErrExist) {
			t.Fatal("conflict")
		}
		if mode == "short" || mode == "cancel" {
			files, e := os.ReadDir(base)
			if err == nil || e != nil || len(files) != 0 {
				t.Fatal(mode, err, files)
			}
		}
	}
	b, err := os.ReadFile(filepath.Join(target, "a b.txt"))
	if err != nil || string(b) != "abc" {
		t.Fatal("wrong file")
	}
	if empty, err := os.ReadDir(filepath.Join(target, "empty")); err != nil || len(empty) > 0 {
		t.Fatal("empty folder")
	}
}
