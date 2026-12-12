package main

import (
	"errors"
	"fmt"
	"syscall"
	"unsafe"

	"golang.org/x/sys/windows"
	"golang.org/x/sys/windows/registry"
)

var changed = errors.New("publication missing or changed")

func readKey(tx uintptr, path string) (registry.Key, error) {
	if tx == 0 {
		return registry.OpenKey(registry.LOCAL_MACHINE, path, registry.READ|registry.WOW64_64KEY)
	}
	name, err := windows.UTF16PtrFromString(path)
	if err != nil {
		return 0, err
	}
	var key registry.Key
	rc, _, _ := advapi.NewProc("RegOpenKeyTransactedW").Call(uintptr(registry.LOCAL_MACHINE),
		uintptr(unsafe.Pointer(name)), 0, registry.READ|registry.WOW64_64KEY, uintptr(unsafe.Pointer(&key)), tx, 0)
	if rc != 0 {
		return 0, syscall.Errno(rc)
	}
	return key, nil
}

func ownedPublication(tx uintptr, alias string) (publication, error) {
	var p publication
	receipt, err := readKey(tx, recordsKey+"\\"+alias)
	if err != nil {
		return p, err
	}
	defer receipt.Close()
	meta, err := receipt.Stat()
	if err != nil || meta.SubKeyCount != 0 || meta.ValueCount != 1 {
		return p, changed
	}
	record, kind, err := receipt.GetStringValue("Record")
	if err != nil || kind != registry.SZ {
		return p, changed
	}
	key, err := readKey(tx, applicationsKey+"\\"+alias)
	if err != nil {
		return p, err
	}
	defer key.Close()
	meta, err = key.Stat()
	if err != nil {
		return p, err
	}
	p.Alias, kind, err = key.GetStringValue("Name")
	if err != nil || kind != registry.SZ || p.Alias != alias {
		return p, changed
	}
	p.Path, kind, err = key.GetStringValue("Path")
	if err != nil || kind != registry.SZ {
		return p, changed
	}
	p.Token, kind, err = key.GetStringValue("HarborPublication")
	if err != nil || kind != registry.SZ {
		return p, changed
	}
	args, kind, err := key.GetIntegerValue("CommandLineSetting")
	if err != nil || kind != registry.DWORD || !p.matches(record, args, meta.ValueCount, meta.SubKeyCount) {
		return p, changed
	}
	return p, nil
}

func revoke(p publication) error {
	return transaction(func(tx uintptr) error {
		current, err := ownedPublication(tx, p.Alias)
		if err != nil {
			return err
		}
		if current != p {
			return changed
		}
		for _, root := range []string{applicationsKey, recordsKey} {
			name, err := windows.UTF16PtrFromString(root + "\\" + p.Alias)
			if err != nil {
				return err
			}
			rc, _, _ := advapi.NewProc("RegDeleteKeyTransactedW").Call(uintptr(registry.LOCAL_MACHINE),
				uintptr(unsafe.Pointer(name)), registry.WOW64_64KEY, 0, tx, 0)
			if rc != 0 {
				return syscall.Errno(rc)
			}
		}
		return nil
	})
}

func offerRemoval() {
	key, err := readKey(0, recordsKey)
	if errors.Is(err, windows.ERROR_FILE_NOT_FOUND) {
		message("No Helper publication records found. Existing aliases were preserved. Exit and delete the standalone Helper executable to remove it.", 0x40)
		return
	}
	if err != nil {
		message(err.Error(), 0x10)
		return
	}
	aliases, err := key.ReadSubKeyNames(-1)
	key.Close()
	if err != nil {
		message(err.Error(), 0x10)
		return
	}
	removed := 0
	for _, alias := range aliases {
		p, err := ownedPublication(0, alias)
		if err != nil {
			continue
		}
		switch message(fmt.Sprintf("Remove the machine-wide RemoteApp publication %s?\n\n%s\n\nThis will not delete the application.", p.Alias, p.Path), 0x123) {
		case 6:
			if err := revoke(p); err != nil {
				message(err.Error(), 0x10)
				return
			}
			removed++
		case 7:
		default:
			return
		}
	}
	message(fmt.Sprintf("Removed %d publications. Preserved %d skipped or changed records. Exit and delete the standalone Helper executable to remove it.", removed, len(aliases)-removed), 0x40)
}
