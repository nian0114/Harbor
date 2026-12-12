package main

import (
	"errors"
	"fmt"
	"os"
	"path/filepath"

	"golang.org/x/sys/windows"
	"golang.org/x/sys/windows/registry"
)

const applicationsKey = "SOFTWARE\\Microsoft\\Windows NT\\CurrentVersion\\Terminal Server\\TSAppAllowList\\Applications"

func publish(app systemApp, path string) (err error) {
	key, opened, err := registry.CreateKey(registry.LOCAL_MACHINE, applicationsKey+"\\"+app.alias,
		registry.SET_VALUE|registry.WOW64_64KEY)
	if err != nil {
		return err
	}
	if opened {
		key.Close()
		return errors.New("alias already exists")
	}
	defer func() {
		key.Close()
		if err != nil {
			if cleanup := registry.DeleteKey(registry.LOCAL_MACHINE, applicationsKey+"\\"+app.alias); cleanup != nil {
				err = fmt.Errorf("%w. Cleanup failed: %v", err, cleanup)
			}
		}
	}()
	if err = key.SetDWordValue("CommandLineSetting", 0); err != nil {
		return err
	}
	if err = key.SetStringValue("Name", app.alias); err != nil {
		return err
	}
	return key.SetStringValue("Path", path)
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
