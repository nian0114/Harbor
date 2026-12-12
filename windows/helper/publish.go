package main

import "strings"

type systemApp struct {
	alias string
	file  string
}

func candidates(existing []string) []systemApp {
	var result []systemApp
	for _, app := range []systemApp{
		{"Harbor.Notepad", "notepad.exe"},
		{"Harbor.Paint", "mspaint.exe"},
		{"Harbor.Calculator", "calc.exe"},
	} {
		found := false
		for _, alias := range existing {
			if strings.EqualFold(alias, app.alias) {
				found = true
				break
			}
		}
		if !found {
			result = append(result, app)
		}
	}
	return result
}
