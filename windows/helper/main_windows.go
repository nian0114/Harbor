package main

import (
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"
	"syscall"
	"unsafe"
)

func message(text string, flags uintptr) uintptr {
	title, _ := syscall.UTF16PtrFromString("Harbor Helper")
	body, _ := syscall.UTF16PtrFromString(text)
	box := syscall.NewLazyDLL("user32.dll").NewProc("MessageBoxW")
	result, _, _ := box.Call(0, uintptr(unsafe.Pointer(body)), uintptr(unsafe.Pointer(title)), flags)
	return result
}

func publishedApps() ([]string, error) {
	path, _ := syscall.UTF16PtrFromString(applicationsKey)
	var key syscall.Handle
	err := syscall.RegOpenKeyEx(syscall.HKEY_LOCAL_MACHINE, path, 0, syscall.KEY_ENUMERATE_SUB_KEYS|syscall.KEY_WOW64_64KEY, &key)
	if err == syscall.ERROR_FILE_NOT_FOUND {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	defer syscall.RegCloseKey(key)
	var aliases []string
	for i := uint32(0); i <= maxApps; i++ {
		var name [256]uint16
		n := uint32(len(name))
		err = syscall.RegEnumKeyEx(key, i, &name[0], &n, nil, nil, nil, nil)
		if err == syscall.Errno(259) { // ERROR_NO_MORE_ITEMS
			break
		}
		if err != nil {
			return nil, err
		}
		aliases = append(aliases, syscall.UTF16ToString(name[:n]))
	}
	return aliases, nil
}

func copyCatalog(text string) error {
	var dir [260]uint16
	getDir := syscall.NewLazyDLL("kernel32.dll").NewProc("GetSystemDirectoryW")
	n, _, _ := getDir.Call(uintptr(unsafe.Pointer(&dir[0])), uintptr(len(dir)))
	if n == 0 || n >= uintptr(len(dir)) {
		return fmt.Errorf("system directory unavailable")
	}
	cmd := exec.Command(filepath.Join(syscall.UTF16ToString(dir[:n]), "clip.exe"))
	cmd.SysProcAttr = &syscall.SysProcAttr{HideWindow: true}
	cmd.Stdin = strings.NewReader(text)
	return cmd.Run()
}

var version = "dev"

func main() {
	runtime.LockOSThread()
	defer runtime.UnlockOSThread()
	if len(os.Args) > 1 {
		if len(os.Args) == 3 && os.Args[1] == "--publish-agent" {
			if err := publishAgent(os.Args[2]); err != nil {
				message(err.Error(), 0x10)
			}
			return
		}
		if len(os.Args) == 2 && os.Args[1] == "--receive-pointer" {
			if err := pastePointer(); err != nil {
				message(err.Error(), 0x10)
			}
			return
		}
		if len(os.Args) == 2 && os.Args[1] == "--receive-desktop" {
			if err := pasteDesktop(); err != nil {
				message(err.Error(), 0x10)
			}
			return
		}
		if len(os.Args) == 2 && os.Args[1] == "--version" {
			fmt.Println("HarborHelper", version)
			return
		}
		if len(os.Args) == 2 && os.Args[1] == "--uninstall" {
			offerRemoval()
		} else {
			message("Unknown Helper option.", 0x10)
		}
		return
	}
	apps, err := publishedApps()
	if err != nil {
		message("Cannot read published RemoteApps. Check access with your Windows administrator.", 0x10)
		return
	}
	if len(candidates(apps)) > 0 {
		switch message("Review system apps for RemoteApp publication?\n\nYes: choose apps individually (requires administrator access).\nNo: export existing aliases only.", 0x123) {
		case 6:
			offerPublication(apps)
			apps, err = publishedApps()
			if err != nil {
				message("Could not reload published RemoteApps.", 0x10)
				return
			}
		case 7:
		default:
			return
		}
	}
	switch message("Share this session's app directory with Harbor?\n\nYes: send names, local executable paths, icons and publication status over RDP (up to 256 apps).\nNo: review published aliases only.", 0x123) {
	case 6:
		directory := discover(apps)
		text, err := directory.encode(applicationIcon)
		if err == nil && exportChannel(text) == nil {
			message(fmt.Sprintf("Harbor acknowledged %d directory entries.", len(directory.items)), 0x40)
			return
		}
		message("Directory delivery failed. Check that one-time reception is enabled in Harbor. Published aliases are available separately.", 0x30)
	case 7:
	default:
		return
	}
	if len(apps) == 0 {
		message("No RemoteApps are published on this PC. Ask your Windows administrator to publish the applications you need.", 0x40)
		return
	}
	text, err := catalog(apps)
	if err != nil {
		message("Cannot export this list. Check for invalid aliases or more than 256 applications.", 0x10)
		return
	}
	switch message(fmt.Sprintf("Send %d published RemoteApp aliases to Harbor over this RDP session?\n\nYes: use the HarborHelper channel.\nNo: review the clipboard option.", len(apps)), 0x123) {
	case 6:
		if exportChannel(text) == nil {
			message("Harbor acknowledged the application list.", 0x40)
			return
		}
		message("Harbor did not acknowledge the list. You can try the clipboard instead.", 0x30)
	case 7:
	default:
		return
	}
	if message(fmt.Sprintf("Copy %d published RemoteApp aliases to the clipboard? This replaces the clipboard and may share the list over RDP.", len(apps)), 0x124) != 6 {
		return
	}
	if copyCatalog(text) != nil {
		message("Could not copy the application list.", 0x10)
		return
	}
	message("Application list copied.", 0x40)
}
