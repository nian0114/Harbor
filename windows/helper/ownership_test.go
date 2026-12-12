package main

import (
	"encoding/json"
	"testing"
)

func TestRevokeOnlyUnchangedPublication(t *testing.T) {
	p := publication{"Harbor.Paint", "C:\\Windows\\System32\\mspaint.exe", "0123456789abcdef0123456789abcdef"}
	encoded, _ := json.Marshal(p)
	receipt := string(encoded)
	if !p.matches(receipt, 0, 4, 0) {
		t.Fatal("rejects owned publication")
	}
	if p.matches("", 0, 4, 0) || p.matches(receipt, 1, 4, 0) || p.matches(receipt, 0, 5, 0) ||
		p.matches(receipt, 0, 3, 0) || p.matches(receipt, 0, 4, 1) {
		t.Fatal("accepted unowned or modified entry")
	}
	for _, other := range []publication{{"Other", p.Path, p.Token}, {p.Alias, "C:\\changed.exe", p.Token},
		{p.Alias, p.Path, "0123456789abcdef0123456789abcde0"}, {p.Alias, p.Path, ""}} {
		if other.matches(receipt, 0, 4, 0) {
			t.Fatal("accepted replacement")
		}
	}
}
