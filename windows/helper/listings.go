package main

import (
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"strings"
	"unicode"
)

type listing struct {
	ID    string `json:"id"`
	Name  string `json:"name"`
	Path  string `json:"path"`
	Alias string `json:"alias,omitempty"`
	Icon  []byte `json:"icon,omitempty"`
}

type directory struct {
	items []listing
	seen  map[string]bool
}

// Add published aliases before shortcuts and registered applications.
func (d *directory) add(name, path, alias string) {
	name = strings.TrimSpace(name)
	if len(d.items) >= maxApps || name == "" || len(name) > 255 || len(path) > 4096 ||
		strings.IndexFunc(name+path, unicode.IsControl) >= 0 || (alias == "" && path == "") {
		return
	}
	if d.seen == nil {
		d.seen = make(map[string]bool)
	}
	pathKey := "path:" + strings.ToLower(path)
	key := pathKey
	if alias != "" {
		if _, err := catalog([]string{alias}); err != nil {
			return
		}
		key = "alias:" + strings.ToLower(alias)
	}
	if d.seen[key] {
		return
	}
	d.seen[key] = true
	if alias != "" && path != "" {
		d.seen[pathKey] = true
	}
	d.items = append(d.items, listing{ID: fmt.Sprintf("%x", sha256.Sum256([]byte(key))), Name: name, Path: path, Alias: alias})
}

func (d directory) encode(icon func(string) []byte) (string, error) {
	if len(d.items) == 0 {
		return "", errors.New("empty directory")
	}
	const prefix = "HarborRemoteApps/2 "
	items := append([]listing(nil), d.items...)
	payload, err := json.Marshal(items)
	if err != nil {
		return "", err
	}
	budget := (catalogMax-len(prefix))/4*3 - len(payload)
	for i, item := range items {
		if budget < 16 {
			break
		}
		if item.Path == "" {
			continue
		}
		png := icon(item.Path)
		size := base64.StdEncoding.EncodedLen(len(png)) + 10
		if len(png) > 0 && len(png) <= 262144 && size <= budget {
			items[i].Icon = png
			budget -= size
		}
	}
	payload, err = json.Marshal(items)
	if err != nil {
		return "", err
	}
	if len(prefix)+base64.StdEncoding.EncodedLen(len(payload)) > catalogMax {
		return "", errors.New("directory too large")
	}
	return prefix + base64.StdEncoding.EncodeToString(payload), nil
}
