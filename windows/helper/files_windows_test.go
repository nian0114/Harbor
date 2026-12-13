package main

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestMoveExclusiveLongPath(t *testing.T) {
	base := t.TempDir()
	for i := 0; i < 3; i++ {
		base = filepath.Join(base, strings.Repeat("d", 90))
	}
	stage := filepath.Join(base, ".harbor-partial-test")
	if err := os.MkdirAll(stage, 0700); err != nil {
		t.Fatal(err)
	}
	src := filepath.Join(stage, "item.txt")
	dst := filepath.Join(base, "item.txt")
	if err := os.WriteFile(src, []byte("original"), 0600); err != nil {
		t.Fatal(err)
	}
	if err := moveExclusive(src, dst); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(src, []byte("next"), 0600); err != nil {
		t.Fatal(err)
	}
	if err := moveExclusive(src, dst); err == nil {
		t.Fatal("overwrote destination")
	}
	for path, want := range map[string]string{src: "next", dst: "original"} {
		if got, err := os.ReadFile(path); err != nil || string(got) != want {
			t.Fatal(path, string(got), err)
		}
	}
}
