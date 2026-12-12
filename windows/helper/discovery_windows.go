package main

import (
	"io/fs"
	"os"
	"path/filepath"
	"strings"
	"syscall"
	"unsafe"

	"golang.org/x/sys/windows"
	"golang.org/x/sys/windows/registry"
)

func localExe(path string) string {
	path = strings.Trim(strings.TrimSpace(path), "\"")
	if expanded, err := registry.ExpandString(path); err == nil {
		path = expanded
	}
	if !filepath.IsAbs(path) || len(filepath.VolumeName(path)) != 2 || !strings.EqualFold(filepath.Ext(path), ".exe") {
		return ""
	}
	return filepath.Clean(path)
}

func discover(aliases []string) directory {
	var d directory
	for _, alias := range aliases {
		name, path := alias, ""
		key, err := registry.OpenKey(registry.LOCAL_MACHINE, applicationsKey+"\\"+alias, registry.QUERY_VALUE|registry.WOW64_64KEY)
		if err == nil {
			if s, _, e := key.GetStringValue("Name"); e == nil && s != "" {
				name = s
			}
			path, _, _ = key.GetStringValue("Path")
			key.Close()
		}
		d.add(name, localExe(path), alias)
	}
	if windows.CoInitializeEx(0, windows.COINIT_APARTMENTTHREADED) == nil {
		defer windows.CoUninitialize()
		for _, base := range []string{"APPDATA", "ProgramData"} {
			root := os.Getenv(base)
			if !filepath.IsAbs(root) || len(filepath.VolumeName(root)) != 2 {
				continue
			}
			programs := filepath.Join(root, "Microsoft", "Windows", "Start Menu", "Programs")
			_ = filepath.WalkDir(programs, func(path string, entry fs.DirEntry, err error) error {
				if len(d.items) >= maxApps {
					return fs.SkipAll
				}
				if err != nil || !entry.Type().IsRegular() || !strings.EqualFold(filepath.Ext(path), ".lnk") {
					return nil
				}
				d.add(strings.TrimSuffix(entry.Name(), filepath.Ext(path)), localExe(linkTarget(path)), "")
				return nil
			})
		}
	}
	const apps = "Software\\Microsoft\\Windows\\CurrentVersion\\App Paths"
	for _, root := range []registry.Key{registry.CURRENT_USER, registry.LOCAL_MACHINE} {
		for _, view := range []uint32{registry.WOW64_64KEY, registry.WOW64_32KEY} {
			key, err := registry.OpenKey(root, apps, registry.ENUMERATE_SUB_KEYS|view)
			if err != nil {
				continue
			}
			names, _ := key.ReadSubKeyNames(-1)
			key.Close()
			for _, name := range names {
				if len(d.items) >= maxApps {
					return d
				}
				app, err := registry.OpenKey(root, apps+"\\"+name, registry.QUERY_VALUE|view)
				if err != nil {
					continue
				}
				path, _, _ := app.GetStringValue("")
				app.Close()
				d.add(strings.TrimSuffix(name, filepath.Ext(name)), localExe(path), "")
			}
		}
	}
	return d
}

var createObject = windows.NewLazySystemDLL("ole32.dll").NewProc("CoCreateInstance")

type shellLink struct{ query, addRef, release, getPath uintptr }
type persistFile struct{ query, addRef, release, classID, isDirty, load uintptr }

// IPersistFile.Load(STGM_READ) and IShellLinkW.GetPath only. Never run or
// resolve the shortcut, or forward its command line.
func linkTarget(path string) string {
	clsid := windows.GUID{Data1: 0x21401, Data4: [8]byte{0xc0, 0, 0, 0, 0, 0, 0, 0x46}}
	iid := windows.GUID{Data1: 0x214f9, Data4: clsid.Data4}
	persist := windows.GUID{Data1: 0x10b, Data4: clsid.Data4}
	var link **shellLink
	hr, _, _ := createObject.Call(uintptr(unsafe.Pointer(&clsid)), 0, 1, uintptr(unsafe.Pointer(&iid)), uintptr(unsafe.Pointer(&link)))
	if hr != 0 || link == nil {
		return ""
	}
	defer syscall.SyscallN((*link).release, uintptr(unsafe.Pointer(link)))
	var file **persistFile
	hr, _, _ = syscall.SyscallN((*link).query, uintptr(unsafe.Pointer(link)), uintptr(unsafe.Pointer(&persist)), uintptr(unsafe.Pointer(&file)))
	if hr != 0 || file == nil {
		return ""
	}
	defer syscall.SyscallN((*file).release, uintptr(unsafe.Pointer(file)))
	name, err := windows.UTF16PtrFromString(path)
	if err != nil {
		return ""
	}
	hr, _, _ = syscall.SyscallN((*file).load, uintptr(unsafe.Pointer(file)), uintptr(unsafe.Pointer(name)), 0)
	if hr != 0 {
		return ""
	}
	var target [4096]uint16
	hr, _, _ = syscall.SyscallN((*link).getPath, uintptr(unsafe.Pointer(link)), uintptr(unsafe.Pointer(&target[0])), uintptr(len(target)), 0, 4)
	if hr != 0 {
		return ""
	}
	return windows.UTF16ToString(target[:])
}
