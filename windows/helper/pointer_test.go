package main

import "testing"

func TestExplorerFolder(t *testing.T) {
	for input, want := range map[string]string{
		"file:///C:/": "C:\\",
		"file:///d:/My%20Files/%E6%96%87%E4%BB%B6": "d:\\My Files\\文件",
		"file:///E:/a%23b/%252F":                   "E:\\a#b\\%2F",
	} {
		got, err := explorerFolder([]string{input})
		if err != nil || got != want {
			t.Errorf("%q got %q, %v", input, got, err)
		}
	}
}

func TestExplorerFolderRejectsAmbiguity(t *testing.T) {
	for _, input := range [][]string{
		nil, {""}, {"file:///C:/a", "file:///C:/b"}, {"file:///C:/a", ""},
		{"file://server/share"}, {"file:////server/share"}, {"https://example.org"},
		{"file:///C:/a?"}, {"file:///C:/a#"}, {"file:///C:/a%2Fb"},
		{"file:///C:/a%5cb"}, {"file:///C:/%2e%2e"}, {"file:///C:/aux.txt"},
		{"file:///C:/a//b"}, {"file:///C:/%ff"}, {"file:///C:/%00"}, {"file:///C:/%"},
	} {
		if got, err := explorerFolder(input); err != noFolder || got != "" {
			t.Errorf("%q got %q, %v", input, got, err)
		}
	}
}
