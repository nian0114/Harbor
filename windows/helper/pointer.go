package main

import (
	"errors"
	"net/url"
	"strings"
	"unicode/utf8"
)

var noFolder = errors.New("Cannot identify a single local Explorer folder. Use Ctrl+V in the intended folder.")

func explorerFolder(locations []string) (string, error) {
	if len(locations) != 1 || !strings.HasPrefix(locations[0], "file:///") || strings.ContainsAny(locations[0], "?#") {
		return "", noFolder
	}
	u, err := url.Parse(locations[0])
	if err != nil || strings.Contains(strings.ToLower(u.RawPath), "%2f") {
		return "", noFolder
	}
	p := u.Path
	if len(p) < 4 || p[0] != '/' || !((p[1] >= 'A' && p[1] <= 'Z') || (p[1] >= 'a' && p[1] <= 'z')) ||
		p[2:4] != ":/" || !utf8.ValidString(p) {
		return "", noFolder
	}
	if len(p) > 4 {
		for _, component := range strings.Split(strings.TrimSuffix(p[4:], "/"), "/") {
			if !validComponent(component) {
				return "", noFolder
			}
		}
	}
	return strings.ReplaceAll(p[1:], "/", "\\"), nil
}
