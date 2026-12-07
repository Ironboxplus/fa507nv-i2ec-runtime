package main

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"testing"
	"time"
)

func TestSignedECBatteryLiveBytes(t *testing.T) {
	bus := NewMockECBus("qc_5v")
	// Exact FA507NV.318 live bytes from hotfix-test-log.json
	raw := []uint8{0x43, 0x00, 0x8D, 0xF3, 0xDF, 0x0E, 0x60, 0x3C}
	for i, b := range raw {
		bus.Mem[0x0344+uint16(i)] = b
	}
	bat, err := ReadECBattery(bus)
	if err != nil {
		t.Fatalf("ReadECBattery error: %v", err)
	}
	if !bat.ACINFlag || bat.CurrentMA != -3187 || bat.RemMAh != 3807 || bat.VoltageMV != 15456 || bat.NetW != -49.26 {
		t.Fatalf("unexpected battery decode: %+v", bat)
	}
}

func TestHotfixHTTPDaemonLifecycle(t *testing.T) {
	bus := NewMockECBus("qc_5v")
	bus.ACOKDelay = 5 * time.Millisecond
	cfgPath := filepath.Join(t.TempDir(), "config.json")

	daemon, err := NewHotfixDaemon(
		bus, "mock", "console", "mock", "mock", cfgPath,
		40*time.Millisecond, 10*time.Millisecond, 5*time.Millisecond,
	)
	if err != nil {
		t.Fatalf("NewHotfixDaemon failed: %v", err)
	}
	daemon.Start()
	defer daemon.Stop("test_done")

	srv := httptest.NewServer(NewHTTPMux(daemon, nil))
	defer srv.Close()

	getJSON := func(path string) map[string]any {
		t.Helper()
		resp, err := http.Get(srv.URL + path)
		if err != nil {
			t.Fatalf("GET %s failed: %v", path, err)
		}
		defer resp.Body.Close()
		if resp.StatusCode != 200 {
			t.Fatalf("GET %s status %d", path, resp.StatusCode)
		}
		var out map[string]any
		if err := json.NewDecoder(resp.Body).Decode(&out); err != nil {
			t.Fatalf("decode %s failed: %v", path, err)
		}
		return out
	}
	postJSON := func(path string, payload map[string]any) map[string]any {
		t.Helper()
		b, _ := json.Marshal(payload)
		resp, err := http.Post(srv.URL+path, "application/json", bytes.NewReader(b))
		if err != nil {
			t.Fatalf("POST %s failed: %v", path, err)
		}
		defer resp.Body.Close()
		if resp.StatusCode != 200 {
			t.Fatalf("POST %s status %d", path, resp.StatusCode)
		}
		var out map[string]any
		if err := json.NewDecoder(resp.Body).Decode(&out); err != nil {
			t.Fatalf("decode %s failed: %v", path, err)
		}
		return out
	}

	h := getJSON("/api/health")
	if h["ok"] != true || h["mode"] != "mock" {
		t.Fatalf("bad health: %+v", h)
	}

	st := getJSON("/api/status")
	ec := st["ec"].(map[string]any)
	chg := st["charger"].(map[string]any)
	cls := st["classification"].(map[string]any)
	if ec["gpd0"] != true || chg["acok"] != true || int(chg["acl1_ma"].(float64)) != 1800 {
		t.Fatalf("expected active 1800mA QC ramp, got ec=%+v chg=%+v", ec, chg)
	}
	if cls["code"] != "patched_5v_qc" {
		t.Fatalf("expected patched_5v_qc, got %+v", cls)
	}

	// Live in-place ramp up to 5v-3a (2800mA)
	upd := postJSON("/api/config", map[string]any{"profile": "5v-3a"})
	st2 := upd["status"].(map[string]any)
	if int(st2["charger"].(map[string]any)["acl1_ma"].(float64)) != 2800 {
		t.Fatalf("expected live ramp to 2800mA, got %+v", st2["charger"])
	}

	// Clamp guard check
	updClamp := postJSON("/api/config", map[string]any{"target_ma": 99999, "vindpm_mv": 100})
	cfgOut := updClamp["config"].(map[string]any)
	if int(cfgOut["target_ma"].(float64)) != HardMaxMA || int(cfgOut["vindpm_mv"].(float64)) != 4096 {
		t.Fatalf("clamp guard failed: %+v", cfgOut)
	}

	// Emergency revert pauses hotfix & clears GPD0
	rev := postJSON("/api/action/revert", map[string]any{})
	stRev := rev["status"].(map[string]any)
	if stRev["ec"].(map[string]any)["gpd0"] != false || stRev["config"].(map[string]any)["enabled"] != false {
		t.Fatalf("revert failed: %+v", stRev)
	}

	// 100W PD passthrough
	postJSON("/api/config", map[string]any{"enabled": true, "profile": "5v"})
	pd := postJSON("/api/mock/scenario", map[string]any{"scenario": "pd_100w"})
	stPD := pd["status"].(map[string]any)
	if stPD["classification"].(map[string]any)["code"] != "pd_high_power" || int(stPD["charger"].(map[string]any)["acl1_ma"].(float64)) != 4648 {
		t.Fatalf("100W PD passthrough failed: %+v", stPD)
	}

	// QC brownout backs off and latches learned_cap_ma
	postJSON("/api/config", map[string]any{"enabled": true, "profile": "5v-3a"})
	br := postJSON("/api/mock/scenario", map[string]any{"scenario": "qc_brownout"})
	ctrlBr := br["status"].(map[string]any)["controller"].(map[string]any)
	if ctrlBr["learned_cap_ma"] == nil || int(ctrlBr["learned_cap_ma"].(float64)) >= 2100 {
		t.Fatalf("expected brownout cap < 2100, got %+v", ctrlBr)
	}

	// Reset cap clears learned_cap_ma
	rc := postJSON("/api/action/reset-cap", map[string]any{})
	if rc["status"].(map[string]any)["controller"].(map[string]any)["learned_cap_ma"] != nil {
		t.Fatalf("reset cap failed")
	}

	// Diagnostic dump works
	diag := getJSON("/api/diag")
	if _, ok := diag["isl9238c"].(map[string]any)["0x4d"]; !ok {
		t.Fatalf("missing 0x4d in diag: %+v", diag)
	}
}

func TestRecoverStaleSMBus4LockAndClassify(t *testing.T) {
	bus := NewMockECBus("pps_11v")
	bus.ACOKDelay = 5 * time.Millisecond
	// Simulate a leaked bit1 pause lock with unrelated bit6 set by EC.
	bus.Mem[ECSMBus4PauseAddr] = 0x42
	cfgPath := filepath.Join(t.TempDir(), "config.json")

	daemon, err := NewHotfixDaemon(
		bus, "mock", "console", "mock", "mock", cfgPath,
		40*time.Millisecond, 10*time.Millisecond, 5*time.Millisecond,
	)
	if err != nil {
		t.Fatalf("NewHotfixDaemon failed: %v", err)
	}

	if got := bus.Mem[ECSMBus4PauseAddr]; got != 0x40 {
		t.Fatalf("expected 0x030E=0x40 (bit1 cleared, bit6 preserved), got 0x%02x", got)
	}
	if got := bus.Mem[ECPDRefreshTimerAddr]; got != ECPDRefreshTicks {
		t.Fatalf("expected 0x03A3=0x%02x, got 0x%02x", ECPDRefreshTicks, got)
	}
	st := daemon.GetStatus()
	if st["interlocks"].(map[string]any)["smbus4_lock_clean"] != true {
		t.Fatalf("expected smbus4_lock_clean=true after recovery, got %+v", st["interlocks"])
	}

	clsLock := ClassifyCharger(ECState{PDINActive: true, SMBus4Paused: true}, ChargerStatus{}, false, 0)
	if clsLock.Code != "smbus4_locked" {
		t.Fatalf("expected smbus4_locked, got %+v", clsLock)
	}
	clsPend := ClassifyCharger(ECState{PDINActive: true, PortB: 0x00}, ChargerStatus{}, false, 0)
	if clsPend.Code != "pdin_pending" {
		t.Fatalf("expected pdin_pending, got %+v", clsPend)
	}
}
