package main

import (
	"crypto/sha256"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestAgentPublication(t *testing.T) {
	root := t.TempDir()
	dir := filepath.Join(root, "Harbor")
	path := filepath.Join(dir, "HarborAgent.exe")
	if err := os.Mkdir(dir, 0700); err != nil {
		t.Fatal(err)
	}
	data := []byte("test agent")
	digest := fmt.Sprintf("%X", sha256.Sum256(data))
	for _, mode := range []string{"missing", "mismatch", "invalid", "conflict", "cancel", "changed", "publish"} {
		t.Run(mode, func(t *testing.T) {
			if mode != "missing" {
				if err := os.WriteFile(path, data, 0600); err != nil {
					t.Fatal(err)
				}
			}
			hash := digest
			existing := []string{"Harbor.Paint"}
			switch mode {
			case "mismatch":
				hash = strings.Repeat("0", 64)
			case "invalid":
				hash = "invalid"
			case "conflict":
				existing = append(existing, "harbor.AGENT")
			}
			asked, installed := false, false
			err := offerAgent(root, hash, existing, func(alias, file string) bool {
				if alias != "Harbor.Agent" || file != path {
					t.Fatal(alias, file)
				}
				asked = true
				if mode == "changed" {
					if err := os.WriteFile(path, []byte("replacement"), 0600); err != nil {
						t.Fatal(err)
					}
				}
				return mode != "cancel"
			}, func(app systemApp, file string) error {
				if !asked || app.alias != "Harbor.Agent" || file != path {
					t.Fatal(app, file)
				}
				installed = true
				return nil
			})
			ok := mode == "publish" || mode == "cancel"
			if (err == nil) != ok || asked != (ok || mode == "changed") || installed != (mode == "publish") {
				t.Fatal(err, asked, installed)
			}
		})
	}
}
