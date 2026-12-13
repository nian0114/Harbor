package main

import (
	"bytes"
	"fmt"
	"image"
	"image/png"
	"os"
	"strings"
	"testing"
)

func TestExportListingFixture(t *testing.T) {
	path := os.Getenv("HARBOR_HELPER_FIXTURE")
	if path == "" {
		t.Skip("optional Swift interop fixture")
	}
	var d directory
	d.add("Paint", "C:\\Windows\\mspaint.exe", "paint")
	d.add("Editor", "C:\\Editor.exe", "")
	var icon bytes.Buffer
	if err := png.Encode(&icon, image.NewRGBA(image.Rect(0, 0, 256, 256))); err != nil {
		t.Fatal(err)
	}
	text, err := d.encode(func(string) []byte { return icon.Bytes() })
	if err != nil {
		t.Fatal(err)
	}
	out, err := os.OpenFile(path, os.O_CREATE|os.O_EXCL|os.O_WRONLY, 0600)
	if err != nil {
		t.Fatal(err)
	}
	defer out.Close()
	if _, err := out.WriteString(text); err != nil {
		t.Fatal(err)
	}
}

func TestListings(t *testing.T) {
	var d directory
	d.add("Paint", "C:\\Paint.exe", "Paint")
	d.add("Duplicate alias", "C:\\Other.exe", "paint")
	d.add("Duplicate", "c:\\paint.exe", "")
	d.add("Other", "C:\\Other.exe", "")
	d.add("Bad", "C:\\Bad.exe", "||Bad")
	if len(d.items) != 2 || d.items[0].Alias != "Paint" || d.items[1].Alias != "" {
		t.Fatal(d.items)
	}
	var refreshed directory
	refreshed.add("New title", "C:\\Elsewhere.exe", "paint")
	if d.items[0].ID != refreshed.items[0].ID {
		t.Fatal("unstable alias id")
	}
	for i := 0; i < 300; i++ {
		d.add("App", fmt.Sprintf("C:\\App%d.exe", i), "")
	}
	if len(d.items) != maxApps {
		t.Fatal("bad count")
	}
	text, err := d.encode(func(string) []byte { return make([]byte, 262144) })
	if err != nil || len(text) > catalogMax || len(text) < 7000000 || !strings.HasPrefix(text, "HarborRemoteApps/2 ") {
		t.Fatal(err, len(text))
	}
}
