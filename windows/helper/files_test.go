package main

import (
	"bytes"
	"crypto/sha256"
	"encoding/binary"
	"errors"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
	"unicode/utf16"
)

func TestStableClipboard(t *testing.T) {
	for _, tc := range []struct {
		name     string
		versions []uintptr
		want     uintptr
		reads    int
	}{
		{"stable", []uintptr{4, 4}, 4, 1},
		{"rendered", []uintptr{4, 5, 5, 5}, 5, 2},
		{"changing", []uintptr{4, 5, 6, 7}, 0, 2},
		{"unavailable", []uintptr{0}, 0, 0},
	} {
		t.Run(tc.name, func(t *testing.T) {
			reads := 0
			versions := tc.versions
			items, version, err := stableClipboard(func() uintptr {
				n := versions[0]
				versions = versions[1:]
				return n
			}, func() ([]fileEntry, error) {
				reads++
				return []fileEntry{{index: reads}}, nil
			})
			if version != tc.want || reads != tc.reads || len(versions) != 0 {
				t.Fatal(version, reads, versions)
			}
			if tc.want == 0 {
				if err != clipboardChanged || items != nil {
					t.Fatal(items, err)
				}
			} else if err != nil || len(items) != 1 || items[0].index != reads {
				t.Fatal(items, err)
			}
		})
	}
	_, _, err := stableClipboard(func() uintptr { return 1 }, func() ([]fileEntry, error) { return nil, invalidFiles })
	if err != invalidFiles {
		t.Fatal(err)
	}
}

func TestReceivePromptListsOnlyRoots(t *testing.T) {
	entries := []fileEntry{{parts: []string{"\u6587 folder"}, directory: true}, {parts: []string{"\u6587 folder", "child"}}}
	for _, name := range []string{"one", "two", "three", "four", "five", "six", "seven"} {
		entries = append(entries, fileEntry{parts: []string{name}})
	}
	prompt := receivePrompt(entries, 1<<32+4, "target")
	for _, value := range []string{"9 clipboard entries", "4294967300 bytes", "target", "Folder  \"\u6587 folder\"", "File  \"five\"", "2 more top-level items"} {
		if !strings.Contains(prompt, value) {
			t.Fatal(prompt)
		}
	}
	if strings.Contains(prompt, "child") || strings.Contains(prompt, "six") {
		t.Fatal(prompt)
	}
}

func listFixture(names ...string) []byte {
	b := make([]byte, 4+592*len(names))
	le := binary.LittleEndian
	le.PutUint32(b, uint32(len(names)))
	for i, name := range names {
		d := b[4+592*i:]
		if name[0] == '/' {
			name = name[1:]
			le.PutUint32(d, 4)
			le.PutUint32(d[36:], 16)
		} else {
			le.PutUint32(d, 68)
			le.PutUint32(d[68:], 3)
		}
		for j, u := range utf16.Encode([]rune(name)) {
			le.PutUint16(d[72+j*2:], u)
		}
	}
	return b
}

func TestFileListDistinguishesLiteralReplacementFromInvalidUTF16(t *testing.T) {
	name := "\u6587 \ufffd\U0001f4c4.txt"
	entries, err := parseFiles(listFixture(name))
	if err != nil || len(entries) != 1 || entries[0].parts[0] != name {
		t.Fatalf("literal filename changed: %v, %v", entries, err)
	}
	for _, unit := range []uint16{0xd800, 0xdfff} {
		data := listFixture(name)
		binary.LittleEndian.PutUint16(data[4+72:], unit)
		if _, err := parseFiles(data); !errors.Is(err, invalidFiles) {
			t.Fatalf("accepted unpaired surrogate %04x", unit)
		}
	}
}

func TestLargeCoreClipboardStream(t *testing.T) {
	tool := os.Getenv("HARBOR_RD_FILE_LOOPBACK")
	if tool == "" || os.Getenv("HARBOR_RD_LARGE_FILE") != "1" {
		t.Skip("requires HARBOR_RD_FILE_LOOPBACK and HARBOR_RD_LARGE_FILE=1")
	}
	source := filepath.Join(t.TempDir(), "large.bin")
	f, err := os.Create(source)
	if err != nil {
		t.Fatal(err)
	}
	defer f.Close()
	const size = 1<<32 + 4
	for offset, marker := range map[int64]string{0: "head", 1 << 31: "middle", 1 << 32: "tail"} {
		if _, err := f.WriteAt([]byte(marker), offset); err != nil {
			t.Fatal(err)
		}
	}
	cmd := exec.Command(tool, source, "export")
	stream, err := cmd.StdoutPipe()
	if err != nil {
		t.Fatal(err)
	}
	if err := cmd.Start(); err != nil {
		t.Fatal(err)
	}
	defer func() {
		if cmd.ProcessState == nil {
			cmd.Process.Kill()
			cmd.Wait()
		}
	}()
	header := make([]byte, 4+592)
	if _, err := io.ReadFull(stream, header); err != nil {
		t.Fatal(err)
	}
	entries, err := parseFiles(header)
	if err != nil || len(entries) != 1 || entries[0].size != size {
		t.Fatalf("unexpected large descriptor: %v %v", entries, err)
	}
	var progress int64
	target := t.TempDir()
	read := func(index int, length int64, dst io.Writer) error {
		return copyClipboardStream(dst, length, stream.Read, func() error { return nil },
			func(n int) { progress += int64(n) })
	}
	if err := deliverFiles(target, entries, read, os.Rename); err != nil {
		t.Fatal(err)
	}
	if n, err := io.Copy(io.Discard, stream); n != 0 || err != nil {
		t.Fatalf("trailing bytes: %d, %v", n, err)
	}
	if err := cmd.Wait(); err != nil {
		t.Fatal(err)
	}
	if progress != size {
		t.Fatalf("progress = %d, want %d", progress, size)
	}
	hash := func(path string) []byte {
		file, err := os.Open(path)
		if err != nil {
			t.Fatal(err)
		}
		defer file.Close()
		h := sha256.New()
		if n, err := io.Copy(h, file); err != nil || n != size {
			t.Fatalf("hashed %d bytes: %v", n, err)
		}
		return h.Sum(nil)
	}
	if !bytes.Equal(hash(source), hash(filepath.Join(target, "large.bin"))) {
		t.Fatal("large file SHA-256 mismatch")
	}
}

func TestCoreClipboardOffer(t *testing.T) {
	tool := os.Getenv("HARBOR_RD_FILE_LOOPBACK")
	if tool == "" {
		t.Skip("set HARBOR_RD_FILE_LOOPBACK to the built rd_file_loopback")
	}
	source := filepath.Join(t.TempDir(), "tree")
	if err := os.MkdirAll(filepath.Join(source, "a", "empty"), 0700); err != nil {
		t.Fatal(err)
	}
	files := map[string][]byte{
		"a/\u6587 \ufffd\U0001f4c4.bin": bytes.Repeat([]byte("abc"), 400000),
		"zero.txt":                      {},
		"z.txt":                         []byte("last"),
	}
	for name, data := range files {
		if err := os.WriteFile(filepath.Join(source, name), data, 0600); err != nil {
			t.Fatal(err)
		}
	}
	raw, err := exec.Command(tool, source, "export").Output()
	if err != nil || len(raw) < 4 {
		t.Fatalf("Core export failed: %v", err)
	}
	count := int(binary.LittleEndian.Uint32(raw))
	header := 4 + count*592
	if count != 6 || len(raw) < header {
		t.Fatalf("unexpected descriptor count %d", count)
	}
	entries, err := parseFiles(raw[:header])
	if err != nil {
		t.Fatal(err)
	}
	// The Helper sorts by depth. FileContents still uses the original wire index.
	payload := raw[header:]
	contents := make([][]byte, count)
	for i := range contents {
		size := binary.LittleEndian.Uint32(raw[4+i*592+68:])
		if uint64(size) > uint64(len(payload)) {
			t.Fatal("short Core stream")
		}
		contents[i], payload = payload[:size], payload[size:]
	}
	if len(payload) != 0 {
		t.Fatal("trailing Core bytes")
	}
	target := t.TempDir()
	read := func(index int, size int64, dst io.Writer) error {
		_, err := io.Copy(dst, bytes.NewReader(contents[index]))
		return err
	}
	if err := deliverFiles(target, entries, read, os.Rename); err != nil {
		t.Fatal(err)
	}
	for name, want := range files {
		got, err := os.ReadFile(filepath.Join(target, "tree", name))
		if err != nil || !bytes.Equal(got, want) {
			t.Fatalf("content mismatch %q: %v", name, err)
		}
	}
	if items, err := os.ReadDir(filepath.Join(target, "tree", "a", "empty")); err != nil || len(items) != 0 {
		t.Fatalf("empty directory mismatch: %v", err)
	}
}

func TestFileListLimits(t *testing.T) {
	for _, name := range []string{"COM0.log", "lpt0", "Clock$ .txt", "bad\u0085name"} {
		if _, err := parseFiles(listFixture(name)); err == nil {
			t.Fatal(name)
		}
	}
	for _, names := range [][]string{{"..\\bad"}, {"A", "a"}, {"CON.txt"}, {"name."}, {"x:bad"}, {"C:\\foo"}, {"dir\\orphan"}, {"a", "a\\child"}, {"a\\..\\b"}, {"/dir", "dir\\foo/bar"}} {
		if _, err := parseFiles(listFixture(names...)); err == nil {
			t.Fatal(names)
		}
	}
	b := listFixture("wide.bin")
	binary.LittleEndian.PutUint32(b[68:], 1)
	files, err := parseFiles(b)
	if err != nil || files[0].size != 1<<32+3 {
		t.Fatal(files, err)
	}
	if _, err := parseFiles(b[:len(b)-1]); err == nil {
		t.Fatal("short input")
	}
}

func TestCancelDuringClipboardReadCleansStage(t *testing.T) {
	base := t.TempDir()
	entries := []fileEntry{{parts: []string{"large.bin"}, size: 1<<20 + 7}}
	stop := errors.New("cancelled")
	reads, written := 0, 0
	read := func(index int, size int64, dst io.Writer) error {
		return copyClipboardStream(dst, size, func(buf []byte) (int, error) {
			reads++
			return len(buf), nil
		}, func() error {
			if reads == 2 {
				return stop
			}
			return nil
		}, func(n int) { written += n })
	}
	err := deliverFiles(base, entries, read, os.Rename)
	if err != stop || reads != 2 || written != 1<<20 {
		t.Fatal(err, reads, written)
	}
	if files, err := os.ReadDir(base); err != nil || len(files) != 0 {
		t.Fatal(files, err)
	}
}

func deliverFiles(target string, entries []fileEntry, read fileReader, publish func(string, string) error) error {
	folder, err := snapshotFolder(target)
	if err != nil {
		return err
	}
	return folder.deliver(entries, read, publish, func() error { return nil })
}

func TestMovePath(t *testing.T) {
	short := "C:\\root\\" + strings.Repeat("界", 251)
	long := short + "x"
	supplementary := "D:\\root\\" + strings.Repeat("\U00020000", 126)
	unc := "\\\\server\\share\\" + strings.Repeat("a", 245)
	for input, want := range map[string]string{
		short:         short,
		long:          "\\\\?\\" + long,
		supplementary: "\\\\?\\" + supplementary,
		unc:           "\\\\?\\UNC\\" + unc[2:],
	} {
		if got := movePath(input); got != want || movePath(got) != want {
			t.Errorf("movePath(%q) = %q, want %q", input, got, want)
		}
	}
}

func TestStopWhileStagingEmptyItems(t *testing.T) {
	for _, reason := range []error{errors.New("cancelled"), errors.New("clipboard changed")} {
		t.Run(reason.Error(), func(t *testing.T) {
			base := t.TempDir()
			folder, err := snapshotFolder(base)
			if err != nil {
				t.Fatal(err)
			}
			entries := []fileEntry{
				{parts: []string{"root"}, directory: true},
				{parts: []string{"root", "empty"}},
				{parts: []string{"root", "later"}, directory: true},
			}
			check := func() error {
				files, err := os.ReadDir(base)
				if err != nil {
					t.Fatal(err)
				}
				if len(files) == 0 {
					return nil
				}
				root := filepath.Join(base, files[0].Name(), "root")
				if _, err := os.Stat(filepath.Join(root, "later")); err == nil {
					t.Fatal("created another item after cancellation")
				}
				if _, err := os.Stat(filepath.Join(root, "empty")); err == nil {
					return reason
				}
				return nil
			}
			if err := folder.deliver(entries, nil, os.Rename, check); err != reason {
				t.Fatal(err)
			}
			if files, err := os.ReadDir(base); err != nil || len(files) != 0 {
				t.Fatal(files, err)
			}
		})
	}
}

func TestDirectoryReplacementBeforeConfirmation(t *testing.T) {
	base := t.TempDir()
	target := filepath.Join(base, "destination")
	if err := os.Mkdir(target, 0700); err != nil {
		t.Fatal(err)
	}
	folder, err := snapshotFolder(target)
	if err != nil {
		t.Fatal(err)
	}
	if err := os.Rename(target, filepath.Join(base, "moved")); err != nil {
		t.Fatal(err)
	}
	if err := os.Mkdir(target, 0700); err != nil {
		t.Fatal(err)
	}
	if err := folder.deliver([]fileEntry{{parts: []string{"folder"}, directory: true}}, nil, os.Rename, func() error { return nil }); err == nil {
		t.Fatal("accepted replacement folder")
	}
	if files, err := os.ReadDir(target); err != nil || len(files) != 0 {
		t.Fatal(files, err)
	}
}

func TestDirectoryReplacementDuringPublication(t *testing.T) {
	for _, replace := range []string{"target", "stage"} {
		t.Run(replace, func(t *testing.T) {
			base := t.TempDir()
			target := filepath.Join(base, "destination")
			if err := os.Mkdir(target, 0700); err != nil {
				t.Fatal(err)
			}
			entries, err := parseFiles(listFixture("/first", "/second"))
			if err != nil {
				t.Fatal(err)
			}
			var stage string
			calls := 0
			err = deliverFiles(target, entries, nil, func(src, dst string) error {
				calls++
				if err := os.Rename(src, dst); err != nil || calls != 1 {
					return err
				}
				stage = filepath.Dir(src)
				move := stage
				if replace == "target" {
					move = target
				}
				if err := os.Rename(move, filepath.Join(base, "moved")); err != nil {
					t.Fatal(err)
				}
				if err := os.MkdirAll(stage, 0700); err != nil {
					t.Fatal(err)
				}
				return os.WriteFile(filepath.Join(stage, "second"), []byte("unrelated"), 0600)
			})
			if err == nil || !strings.Contains(err.Error(), "Kept 1 of 2") || calls != 1 {
				t.Errorf("unexpected publication: calls=%d err=%v", calls, err)
			}
			if data, err := os.ReadFile(filepath.Join(stage, "second")); err != nil || string(data) != "unrelated" {
				t.Errorf("replacement changed: %q %v", data, err)
			}
		})
	}
}

func TestInterruptedPublicationReportsCompletedRoots(t *testing.T) {
	entries, err := parseFiles(listFixture("/first", "first\\child", "second", "/third"))
	if err != nil {
		t.Fatal(err)
	}
	for _, stop := range []error{errors.New("cancelled"), os.ErrExist, io.ErrClosedPipe} {
		t.Run(stop.Error(), func(t *testing.T) {
			base := t.TempDir()
			read := func(index int, size int64, dst io.Writer) error {
				_, err := io.WriteString(dst, "abc")
				return err
			}
			err := deliverFiles(base, entries, read, func(src, dst string) error {
				switch filepath.Base(dst) {
				case "first":
					return os.Rename(src, dst)
				case "second":
					if stop == os.ErrExist {
						if err := os.WriteFile(dst, []byte("existing"), 0600); err != nil {
							t.Fatal(err)
						}
					}
					return stop
				default:
					t.Fatal("published after interruption")
					return nil
				}
			})
			if !errors.Is(err, stop) || err == stop || !strings.Contains(err.Error(), "Kept 1 of 3") {
				t.Fatal(err)
			}
			if data, err := os.ReadFile(filepath.Join(base, "first", "child")); err != nil || string(data) != "abc" {
				t.Fatal(data, err)
			}
			want := 1
			if stop == os.ErrExist {
				want++
				if data, err := os.ReadFile(filepath.Join(base, "second")); err != nil || string(data) != "existing" {
					t.Fatal(data, err)
				}
			}
			if files, err := os.ReadDir(base); err != nil || len(files) != want {
				t.Fatal(files, err)
			}
		})
	}
}

func TestClipboardStreamPartialReads(t *testing.T) {
	for _, content := range []string{"abc", "ab"} {
		var out bytes.Buffer
		src := bytes.NewBufferString(content)
		progress := 0
		err := copyClipboardStream(&out, 3, func(buf []byte) (int, error) {
			return src.Read(buf[:1])
		}, func() error { return nil }, func(n int) { progress += n })
		if (err == nil) != (len(content) == 3) || progress != len(content) || out.String() != content {
			t.Fatal(content, err, progress, out.String())
		}
	}
}

func TestFirstRootConflict(t *testing.T) {
	for _, late := range []bool{false, true} {
		base := t.TempDir()
		name := "报告 ①"
		target := filepath.Join(base, name)
		create := func() {
			if err := os.WriteFile(target, []byte("existing"), 0600); err != nil {
				t.Fatal(err)
			}
		}
		if !late {
			create()
		}
		err := deliverFiles(base, []fileEntry{{parts: []string{name}, directory: true}}, nil, func(src, dst string) error {
			if !late || dst != target {
				t.Fatal("unexpected publish", dst)
			}
			create()
			return os.ErrExist
		})
		if !errors.Is(err, os.ErrExist) || !strings.Contains(err.Error(), target) {
			t.Fatal(err)
		}
		if data, err := os.ReadFile(target); err != nil || string(data) != "existing" {
			t.Fatal(data, err)
		}
		if files, err := os.ReadDir(base); err != nil || len(files) != 1 {
			t.Fatal(files, err)
		}
	}
}

func TestReceiveFiles(t *testing.T) {
	entries, err := parseFiles(listFixture("root\\a b.txt", "/root\\empty", "/root"))
	if err != nil {
		t.Fatal(err)
	}
	base := t.TempDir()
	target := filepath.Join(base, "root")
	for _, mode := range []string{"short", "cancel", "ok", "conflict"} {
		read := func(index int, size int64, out io.Writer) error {
			if mode == "conflict" || index != 0 || size != 3 {
				t.Fatal(mode, index, size)
			}
			if _, err := os.Stat(target); !os.IsNotExist(err) {
				t.Fatal("premature publication")
			}
			if mode == "short" {
				return nil
			}
			if mode == "cancel" {
				return io.ErrClosedPipe
			}
			_, err := out.Write([]byte("abc"))
			return err
		}
		err := deliverFiles(base, entries, read, os.Rename)
		if mode == "ok" && err != nil {
			t.Fatal(err)
		}
		if mode == "conflict" && !errors.Is(err, os.ErrExist) {
			t.Fatal("conflict")
		}
		if mode == "short" || mode == "cancel" {
			files, e := os.ReadDir(base)
			if err == nil || e != nil || len(files) != 0 {
				t.Fatal(mode, err, files)
			}
		}
	}
	b, err := os.ReadFile(filepath.Join(target, "a b.txt"))
	if err != nil || string(b) != "abc" {
		t.Fatal("wrong file")
	}
	if empty, err := os.ReadDir(filepath.Join(target, "empty")); err != nil || len(empty) > 0 {
		t.Fatal("empty folder")
	}
}
