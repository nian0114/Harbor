package main

import (
	"slices"
	"strings"
	"testing"
)

func TestPublicationCandidates(t *testing.T) {
	all := []systemApp{{"Harbor.Notepad", "notepad.exe"}, {"Harbor.Paint", "mspaint.exe"}, {"Harbor.Calculator", "calc.exe"}}
	if !slices.Equal(candidates(nil), all) {
		t.Fatal("unexpected publication candidates")
	}
	existing := []string{"Other", "harbor.paint", "HARBOR.CALCULATOR"}
	if !slices.Equal(candidates(existing), all[:1]) {
		t.Fatal("existing aliases must be preserved regardless of case")
	}
	if len(candidates(append(existing, "Harbor.Notepad"))) != 0 {
		t.Fatal("repeat publication should offer nothing")
	}
}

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
