package main

import (
	"strings"
	"testing"
)

func TestCatalog(t *testing.T) {
	got, err := catalog([]string{"Editor", "Calc"})
	if err != nil || got != "HarborRemoteApps/1 WyJDYWxjIiwiRWRpdG9yIl0=" {
		t.Fatalf("unexpected catalog %q %v", got, err)
	}
	for _, aliases := range [][]string{nil, {"Editor", "editor"}, {"||app"}, {"C:\\app.exe"}, {"bad\nname"}, {strings.Repeat("a", 256)}, make([]string, 257)} {
		if _, err := catalog(aliases); err == nil {
			t.Fatal("accepted invalid alias list")
		}
	}
}
