package main

import (
	"encoding/hex"
	"encoding/json"
)

type publication struct {
	Alias string
	Path  string
	Token string
}

func (p publication) matches(receipt string, args uint64, values, children uint32) bool {
	if p.Alias == "" || p.Path == "" || len(p.Token) != 32 || args != 0 || values != 4 || children != 0 {
		return false
	}
	if _, err := hex.DecodeString(p.Token); err != nil {
		return false
	}
	expected, err := json.Marshal(p)
	return err == nil && string(expected) == receipt
}
