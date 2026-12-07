//go:build !windows

package main

import (
	"errors"
	"os"
	"path/filepath"
)

const (
	WinServiceName        = "FA507NVPowerService"
	WinServiceDisplayName = "FA507NV USB-C Power Service"
)

type WinServiceInfo struct {
	ServiceName string `json:"service_name"`
	DisplayName string `json:"display_name"`
	Installed   bool   `json:"installed"`
	Running     bool   `json:"running"`
	State       string `json:"state"`
	StartType   string `json:"start_type"`
	BinPath     string `json:"bin_path"`
	InstallDir  string `json:"install_dir"`
}

func DefaultInstallDir() string {
	return filepath.Join(os.TempDir(), "FA507NVPowerConsole")
}

func DefaultConfigPath() string {
	return filepath.Join(DefaultInstallDir(), "config.json")
}

func QueryWindowsServiceInfo() WinServiceInfo {
	return WinServiceInfo{
		ServiceName: WinServiceName,
		DisplayName: WinServiceDisplayName,
		State:       "UnsupportedOS",
		InstallDir:  DefaultInstallDir(),
	}
}

func IsRunningAsWindowsService() bool { return false }

func RunWindowsService(port int, configPath, dllPath, modulePath string) error {
	return errors.New("windows service mode is only supported on Windows")
}

func ManageWindowsService(action string, port int) error {
	return errors.New("windows service management is only supported on Windows")
}
