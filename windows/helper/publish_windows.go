package main

import (
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"syscall"
	"unsafe"

	"golang.org/x/sys/windows"
	"golang.org/x/sys/windows/registry"
)

const applicationsKey = "SOFTWARE\\Microsoft\\Windows NT\\CurrentVersion\\Terminal Server\\TSAppAllowList\\Applications"

var ktm = windows.NewLazySystemDLL("ktmw32.dll")
var advapi = windows.NewLazySystemDLL("advapi32.dll")

func transaction(change func(uintptr) error) error {
	tx, _, err := ktm.NewProc("CreateTransaction").Call(0, 0, 0, 0, 0, 0, 0)
	if windows.Handle(tx) == windows.InvalidHandle {
		return err
	}
	// Closing an uncommitted transaction rolls back all its changes.
	defer windows.CloseHandle(windows.Handle(tx))
	if err := change(tx); err != nil {
		return err
	}
	if ok, _, err := ktm.NewProc("CommitTransaction").Call(tx); ok == 0 {
		return err
	}
	return nil
}

const recordsKey = "SOFTWARE\\Harbor\\RemoteAppPublications"

func newKey(tx uintptr, subkey string, write func(registry.Key) error) error {
	name, err := windows.UTF16PtrFromString(subkey)
	if err != nil {
		return err
	}
	var key registry.Key
	var disposition uint32
	rc, _, _ := advapi.NewProc("RegCreateKeyTransactedW").Call(uintptr(registry.LOCAL_MACHINE),
		uintptr(unsafe.Pointer(name)), 0, 0, 0, registry.SET_VALUE|registry.WOW64_64KEY, 0,
		uintptr(unsafe.Pointer(&key)), uintptr(unsafe.Pointer(&disposition)), tx, 0)
	if rc != 0 {
		return syscall.Errno(rc)
	}
	defer key.Close()
	if disposition != 1 {
		return errors.New("alias already exists")
	}
	return write(key)
}

func publish(app systemApp, path string) error {
	var random [16]byte
	if _, err := rand.Read(random[:]); err != nil {
		return err
	}
	p := publication{app.alias, path, hex.EncodeToString(random[:])}
	record, err := json.Marshal(p)
	if err != nil {
		return err
	}
	return transaction(func(tx uintptr) error {
		err := newKey(tx, applicationsKey+"\\"+app.alias, func(key registry.Key) error {
			if err := key.SetDWordValue("CommandLineSetting", 0); err != nil {
				return err
			}
			if err := key.SetStringValue("Name", p.Alias); err != nil {
				return err
			}
			if err := key.SetStringValue("Path", p.Path); err != nil {
				return err
			}
			return key.SetStringValue("HarborPublication", p.Token)
		})
		if err != nil {
			return err
		}
		return newKey(tx, recordsKey+"\\"+app.alias, func(key registry.Key) error {
			return key.SetStringValue("Record", string(record))
		})
	})
}

func publishAgent(digest string) error {
	root, err := windows.KnownFolderPath(windows.FOLDERID_ProgramFilesX64, 0)
	if err != nil {
		return err
	}
	existing, err := publishedApps()
	if err != nil {
		return err
	}
	return offerAgent(root, digest, existing, func(alias, path string) bool {
		return message(fmt.Sprintf("Publish %s for remote users on this PC?\n\n%s\nSHA-256: %s\n\nCommand-line arguments are disabled. Sharing still requires separate confirmation.", alias, path, digest), 0x124) == 6
	}, func(app systemApp, path string) error {
		if err := publish(app, path); err != nil {
			return fmt.Errorf("Could not publish Harbor.Agent. Administrator access is required.\n%w", err)
		}
		message("Harbor.Agent published.", 0x40)
		return nil
	})
}

func offerPublication(existing []string) {
	dir, err := windows.GetSystemDirectory()
	if err != nil {
		message(err.Error(), 0x10)
		return
	}
	for _, app := range candidates(existing) {
		if len(existing) >= maxApps {
			message("The catalog is full.", 0x40)
			return
		}
		path := filepath.Join(dir, app.file)
		info, err := os.Lstat(path)
		if err != nil || !info.Mode().IsRegular() {
			continue
		}
		answer := message(fmt.Sprintf("Publish %s on this PC as %s?\n\nThis adds a machine-wide RemoteApp entry for remote users. Command-line arguments are disabled. Cancel stops further prompts.", path, app.alias), 0x123)
		if answer == 2 || answer == 0 {
			return
		}
		if answer != 6 {
			continue
		}
		if err := publish(app, path); err != nil {
			message(fmt.Sprintf("Could not publish %s. Administrator access is required.\n%s", app.alias, err), 0x10)
			return
		}
		existing = append(existing, app.alias)
	}
}
