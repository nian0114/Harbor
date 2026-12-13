package main

import (
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"io"
	"os"
	"path/filepath"
	"strings"
)

func offerAgent(root, digest string, existing []string, confirm func(string, string) bool, install func(systemApp, string) error) error {
	app := systemApp{"Harbor.Agent", "HarborAgent.exe"}
	if len(existing) >= maxApps {
		return errors.New("the catalog is full")
	}
	for _, alias := range existing {
		if strings.EqualFold(alias, app.alias) {
			return errors.New("Harbor.Agent already exists and was preserved")
		}
	}
	expected, err := hex.DecodeString(digest)
	if err != nil || len(expected) != sha256.Size {
		return errors.New("expected the SHA-256 digest for HarborAgent.exe")
	}
	dir := filepath.Join(root, "Harbor")
	path := filepath.Join(dir, app.file)
	verify := func() error {
		folder, err := os.Lstat(dir)
		if err != nil || !folder.IsDir() || folder.Mode()&os.ModeSymlink != 0 {
			return errors.New("invalid Harbor installation directory")
		}
		info, err := os.Lstat(path)
		if err != nil || !info.Mode().IsRegular() || info.Size() == 0 {
			return errors.New("missing or invalid HarborAgent.exe")
		}
		file, err := os.Open(path)
		if err != nil {
			return err
		}
		defer file.Close()
		hash := sha256.New()
		if _, err := io.Copy(hash, file); err != nil {
			return err
		}
		if !strings.EqualFold(hex.EncodeToString(hash.Sum(nil)), digest) {
			return errors.New("HarborAgent.exe does not match the supplied SHA-256 digest")
		}
		return nil
	}
	if err := verify(); err != nil {
		return err
	}
	if !confirm(app.alias, path) {
		return nil
	}
	if err := verify(); err != nil {
		return err
	}
	return install(app, path)
}
