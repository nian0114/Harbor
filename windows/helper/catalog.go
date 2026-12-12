package main

import (
	"encoding/base64"
	"encoding/json"
	"errors"
	"sort"
	"strings"
	"unicode"
)

const maxApps = 256

// The envelope stays ASCII across clipboard code pages.
func catalog(aliases []string) (string, error) {
	if len(aliases) == 0 || len(aliases) > maxApps {
		return "", errors.New("invalid application count")
	}
	seen := make(map[string]bool)
	for _, alias := range aliases {
		key := strings.ToLower(alias)
		if alias == "" || len(alias) > 255 || strings.TrimSpace(alias) != alias ||
			strings.ContainsAny(alias, "\\/:|") || strings.IndexFunc(alias, func(r rune) bool {
				return unicode.IsControl(r) || unicode.Is(unicode.Cf, r)
			}) >= 0 || seen[key] {
			return "", errors.New("invalid published alias")
		}
		seen[key] = true
	}
	sort.Strings(aliases)
	data, err := json.Marshal(aliases)
	if err != nil {
		return "", err
	}
	return "HarborRemoteApps/1 " + base64.StdEncoding.EncodeToString(data), nil
}
