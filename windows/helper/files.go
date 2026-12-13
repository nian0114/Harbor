package main

import (
	"encoding/binary"
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"slices"
	"sort"
	"strings"
	"unicode"
	"unicode/utf16"
)

var invalidFiles = errors.New("invalid clipboard file list")
var clipboardChanged = errors.New("clipboard changed or is unavailable")

type fileEntry struct {
	index     int
	parts     []string
	directory bool
	size      int64
}

func receivePrompt(entries []fileEntry, total int64, target string) string {
	var names strings.Builder
	roots := 0
	for _, e := range entries {
		if len(e.parts) != 1 {
			continue
		}
		roots++
		if roots > 6 {
			continue
		}
		kind := "File"
		if e.directory {
			kind = "Folder"
		}
		fmt.Fprintf(&names, "%s  %q\n", kind, e.parts[0])
	}
	if roots > 6 {
		fmt.Fprintf(&names, "and %d more top-level items\n", roots-6)
	}
	return fmt.Sprintf("Receive %d clipboard entries (%d bytes) in this folder?\n\n%s\n\n%s\nExisting files will be preserved.", len(entries), total, target, names.String())
}

// Delayed rendering can change the sequence during the first descriptor read.
func stableClipboard(sequence func() uintptr, read func() ([]fileEntry, error)) ([]fileEntry, uintptr, error) {
	for attempt := 0; attempt < 2; attempt++ {
		before := sequence()
		if before == 0 {
			break
		}
		entries, err := read()
		if sequence() == before {
			return entries, before, err
		}
	}
	return nil, 0, clipboardChanged
}

func validComponent(s string) bool {
	if s == "" || strings.HasSuffix(s, ".") || strings.HasSuffix(s, " ") ||
		strings.ContainsAny(s, "\\/:*?\"<>|") || strings.IndexFunc(s, unicode.IsControl) >= 0 {
		return false
	}
	base, _, _ := strings.Cut(s, ".")
	base = strings.ToUpper(strings.TrimRight(base, " "))
	switch base {
	case "CON", "PRN", "AUX", "NUL", "CLOCK$", "CONIN$", "CONOUT$":
		return false
	}
	if strings.HasPrefix(base, "COM") || strings.HasPrefix(base, "LPT") {
		r := []rune(base[3:])
		if len(r) == 1 && strings.ContainsRune("0123456789\u00b9\u00b2\u00b3", r[0]) {
			return false
		}
	}
	return true
}

func parseFiles(data []byte) ([]fileEntry, error) {
	le := binary.LittleEndian
	if len(data) < 4 {
		return nil, invalidFiles
	}
	count := int(le.Uint32(data))
	if count < 1 || count > 64 || len(data) != 4+592*count {
		return nil, invalidFiles
	}
	entries := make([]fileEntry, 0, count)
	seen := map[string]bool{}
	for i := 0; i < count; i++ {
		d := data[4+i*592 : 4+(i+1)*592]
		flags, attrs := le.Uint32(d), le.Uint32(d[36:])
		dir := attrs&16 != 0
		size := uint64(le.Uint32(d[64:]))<<32 | uint64(le.Uint32(d[68:]))
		if flags&4 == 0 || attrs&0x400 != 0 || (!dir && flags&64 == 0) || size > 1<<40 || (dir && size != 0) {
			return nil, invalidFiles
		}
		var units []uint16
		for j := 72; j < len(d); j += 2 {
			u := le.Uint16(d[j:])
			if u == 0 {
				break
			}
			units = append(units, u)
		}
		if len(units) > 259 {
			return nil, invalidFiles
		}
		decoded := utf16.Decode(units)
		// Decode also emits U+FFFD for unpaired surrogates. Preserve literal U+FFFD.
		if slices.Contains(decoded, unicode.ReplacementChar) && !slices.Equal(utf16.Encode(decoded), units) {
			return nil, invalidFiles
		}
		name := string(decoded)
		parts := strings.Split(name, "\\")
		if len(parts) > 16 {
			return nil, invalidFiles
		}
		for _, s := range parts {
			if !validComponent(s) {
				return nil, invalidFiles
			}
		}
		key := strings.ToUpper(name)
		if _, ok := seen[key]; ok {
			return nil, invalidFiles
		}
		seen[key] = dir
		entries = append(entries, fileEntry{i, parts, dir, int64(size)})
	}
	for _, e := range entries {
		if len(e.parts) > 1 && !seen[strings.ToUpper(strings.Join(e.parts[:len(e.parts)-1], "\\"))] {
			return nil, invalidFiles
		}
	}
	sort.SliceStable(entries, func(i, j int) bool { return len(entries[i].parts) < len(entries[j].parts) })
	return entries, nil
}

type fileReader func(index int, size int64, dst io.Writer) error

// MoveFileW receives absolute paths from filepath.Join, outside Go's long path handling.
func movePath(path string) string {
	if len(path) < 260 || len(utf16.Encode([]rune(path))) < 260 ||
		strings.HasPrefix(path, "\\\\?\\") || strings.HasPrefix(path, "\\\\.\\") {
		return path
	}
	if strings.HasPrefix(path, "\\\\") {
		return "\\\\?\\UNC\\" + path[2:]
	}
	if path[1:3] == ":\\" {
		return "\\\\?\\" + path
	}
	return path
}

func copyClipboardStream(dst io.Writer, size int64, read func([]byte) (int, error), check func() error, advance func(int)) error {
	buf := make([]byte, min(size, 1<<20))
	for size > 0 {
		if err := check(); err != nil {
			return err
		}
		chunk := buf[:min(int64(len(buf)), size)]
		got, err := read(chunk)
		if err != nil {
			return err
		}
		if got <= 0 || got > len(chunk) {
			return io.ErrUnexpectedEOF
		}
		if err := check(); err != nil {
			return err
		}
		n, err := dst.Write(chunk[:got])
		if err != nil {
			return err
		}
		if n != got {
			return io.ErrShortWrite
		}
		size -= int64(n)
		advance(n)
	}
	return nil
}

type receiveFolder struct {
	path string
	info os.FileInfo
}

func snapshotFolder(path string) (receiveFolder, error) {
	info, err := os.Lstat(path)
	if err != nil || !info.IsDir() || info.Mode()&os.ModeSymlink != 0 {
		return receiveFolder{}, fmt.Errorf("Invalid receive folder %s", path)
	}
	// On Windows Lstat may resolve the file ID lazily. Capture it from a handle now.
	dir, err := os.Open(path)
	if err != nil {
		return receiveFolder{}, err
	}
	defer dir.Close()
	id, err := dir.Stat()
	if err != nil || !id.IsDir() || !os.SameFile(info, id) {
		return receiveFolder{}, fmt.Errorf("Cannot identify receive folder %s", path)
	}
	return receiveFolder{path, id}, nil
}

func (folder receiveFolder) check() error {
	current, err := os.Lstat(folder.path)
	if err != nil || !current.IsDir() || !os.SameFile(folder.info, current) {
		return fmt.Errorf("Receive folder changed or is unavailable: %s", folder.path)
	}
	return nil
}

func (folder receiveFolder) deliver(entries []fileEntry, read fileReader, publish func(string, string) error, active func() error) (result error) {
	target := folder.path
	if err := active(); err != nil {
		return err
	}
	if err := folder.check(); err != nil {
		return err
	}
	var roots []string
	for _, e := range entries {
		if len(e.parts) == 1 {
			name := e.parts[0]
			dst := filepath.Join(target, name)
			if _, err := os.Lstat(dst); err == nil {
				return fmt.Errorf("Cannot receive %s without overwriting it: %w", dst, os.ErrExist)
			} else if !os.IsNotExist(err) {
				return err
			}
			roots = append(roots, name)
		}
	}
	stage, err := os.MkdirTemp(target, ".harbor-partial-")
	if err != nil {
		return err
	}
	staging, err := snapshotFolder(stage)
	if err != nil {
		return err
	}
	check := func() error {
		if err := folder.check(); err != nil {
			return err
		}
		return staging.check()
	}
	defer func() {
		if err := check(); err != nil {
			result = errors.Join(result, fmt.Errorf("Skipped cleanup of %s: %w", stage, err))
			return
		}
		if cleanup := os.RemoveAll(stage); cleanup != nil {
			result = errors.Join(result, fmt.Errorf("Could not remove temporary files in %s: %w", stage, cleanup))
		}
	}()
	for _, e := range entries {
		if err := active(); err != nil {
			return err
		}
		if err := check(); err != nil {
			return err
		}
		path := filepath.Join(stage, filepath.Join(e.parts...))
		if e.directory {
			if err := os.Mkdir(path, 0700); err != nil {
				return err
			}
			continue
		}
		f, err := os.OpenFile(path, os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0600)
		if err != nil {
			return err
		}
		if e.size > 0 {
			err = read(e.index, e.size, f)
		}
		if err == nil {
			var info os.FileInfo
			info, err = f.Stat()
			if err == nil && info.Size() != e.size {
				err = io.ErrUnexpectedEOF
			}
		}
		if closeErr := f.Close(); err == nil {
			err = closeErr
		}
		if err != nil {
			return err
		}
	}
	for completed, name := range roots {
		err := active()
		if err == nil {
			err = check()
		}
		if err == nil {
			err = publish(filepath.Join(stage, name), filepath.Join(target, name))
		}
		if err != nil {
			if completed > 0 {
				return fmt.Errorf("Kept %d of %d top-level items in %s. Stopped at %s: %w", completed, len(roots), target, name, err)
			}
			if errors.Is(err, os.ErrExist) {
				return fmt.Errorf("Cannot receive %s without overwriting it: %w", filepath.Join(target, name), err)
			}
			return err
		}
	}
	return nil
}
