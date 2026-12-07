//go:build !windows

package main

import "errors"

type OSPowerStatus struct {
	Available bool
	ACOnline  *bool
	Percent   *int
}

func NewIT5570LiveBus(dllPath, modulePath string) (ECBus, string, string, error) {
	return nil, "", "", errors.New("live PawnIO hardware bus is only supported on Windows")
}

func ReadOSPowerStatus() OSPowerStatus {
	return OSPowerStatus{Available: false}
}

func IsCurrentProcessAdmin() bool {
	return false
}
