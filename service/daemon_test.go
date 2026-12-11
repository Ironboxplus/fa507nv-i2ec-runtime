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
	// Simulate a leaked bit1 pause lock with unrelated bit6 set by EC, plus leaked 0x0308 bit3=0.
	bus.Mem[ECSMBus4PauseAddr] = 0x42
	bus.Mem[ECPDDevFlagsAddr] = 0x10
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
	// Note: daemon immediately injected PPS and masked 0x0308 bit3; revert must restore bit3 + bit4.
	daemon.ctrl.Revert("test_restore")
	if got := bus.Mem[ECPDDevFlagsAddr]; got != 0x18 {
		t.Fatalf("expected 0x0308=0x18 (bit3 restored, bit4 preserved), got 0x%02x", got)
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

func TestDecodeECPDOAndCap(t *testing.T) {
	// SPR PPS APDO 3.3-11.0V / 2.0A (0xC0DC2128): must cap 3800 mA profile to 1800 mA (90%).
	pps := DecodeECPDO(0xC0, 0xDC, 0x21, 0x28, true)
	if !pps.Valid || pps.Type != "pps_apdo" || pps.MinMV != 3300 || pps.MaxMV != 11000 || pps.MaxMA != 2000 {
		t.Fatalf("unexpected PPS APDO decode: %+v", pps)
	}
	goal, vg, note := ClampLimitsToPDO(ECState{PortB: 0xC0, PDO: pps}, true, 3800, 9500)
	if goal != 1800 || vg != 9500 || note == "" {
		t.Fatalf("expected 1800mA cap, got goal=%d vg=%d note=%q", goal, vg, note)
	}

	// Non-PD activeInjected must NOT clamp against our own 1500mA soft-start in ActMA.
	goalQC, vgQC, _ := ClampLimitsToPDO(ECState{PortB: 0x80, State05B7: 2, ActW: 15, ActMV: 5000, ActMA: 1500}, true, 2800, 4440)
	if goalQC != 2800 || vgQC != 4440 {
		t.Fatalf("injected soft-start falsely clamped QC 5V: got %d/%d", goalQC, vgQC)
	}

	// SPR PPS 3.3-5.9V / 3.0A (0xC076213C): must cap VINDPM 9500 -> 4900 mV and 3800 -> 2700 mA.
	pps5 := DecodeECPDO(0xC0, 0x76, 0x21, 0x3C, true)
	if !pps5.Valid || pps5.MaxMV != 5900 || pps5.MaxMA != 3000 {
		t.Fatalf("unexpected 5.9V PPS decode: %+v", pps5)
	}
	goal5, vg5, _ := ClampLimitsToPDO(ECState{PortB: 0xC0, PDO: pps5}, true, 3800, 9500)
	if goal5 != 2700 || vg5 != 4900 {
		t.Fatalf("expected 2700mA/4900mV, got %d/%d", goal5, vg5)
	}

	// Fixed 9V / 2.22A (0x0002D0DE).
	fix := DecodeECPDO(0x00, 0x02, 0xD0, 0xDE, true)
	if !fix.Valid || fix.Type != "fixed" || fix.MaxMV != 9000 || fix.MaxMA != 2220 {
		t.Fatalf("unexpected Fixed PDO decode: %+v", fix)
	}

	// Reserved bit set or non-PD sink must be ignored.
	if bad := DecodeECPDO(0xC0, 0xDC, 0x21, 0xA8, true); bad.Valid {
		t.Fatalf("expected reserved bit7 APDO invalid, got %+v", bad)
	}
	if nonPD := DecodeECPDO(0xC0, 0xDC, 0x21, 0x28, false); nonPD.Valid {
		t.Fatalf("expected non-PD sink invalid, got %+v", nonPD)
	}

	// End-to-end Step() respects 2.0A APDO even with target=3800mA.
	bus := NewMockECBus("pps_11v")
	bus.ACOKDelay = 0
	bus.Mem[0x0A90], bus.Mem[0x0A91], bus.Mem[0x0A92], bus.Mem[0x0A93] = 0xC0, 0xDC, 0x21, 0x28
	ctrl := NewHotfixController(bus, 3800, 9500)
	ctrl.SleepFn = func(time.Duration) {}
	res, err := ctrl.Step()
	if err != nil || res.FinalACL1MA != 1800 {
		t.Fatalf("expected Step capped to 1800mA from PDO, got err=%v res=%+v", err, res)
	}
}

func TestOCPHiccupRetainsCapAndTripsBreaker(t *testing.T) {
	now := time.Unix(1700000000, 0)
	bus := NewMockECBus("pps_11v")
	bus.ACOKDelay = 0
	bus.BrownoutMA = 2700 // trips at 2816 mA just like live 00:06:31 log

	ctrl := NewHotfixController(bus, 3800, 9500)
	ctrl.SleepFn = func(time.Duration) {}
	ctrl.NowFn = func() time.Time { return now }

	// Fault 1: hits 2816 (lastGood=2560) -> multiplicative 75% backoff to 1920 mA,
	// HW VINDPM enabled (0x39 bit 2 cleared: 0x0064 -> 0x0060), and VINDPM relaxed <= 7500 mV.
	res1, err := ctrl.Step()
	if err != nil || res1.Action != "injected_with_backoff" {
		t.Fatalf("expected backoff on 1st step, got err=%v act=%s", err, res1.Action)
	}
	if ctrl.LearnedCapMA == nil || *ctrl.LearnedCapMA != 1920 {
		t.Fatalf("expected multiplicative LearnedCapMA=1920, got %v", ctrl.LearnedCapMA)
	}
	if (bus.ISL[ISLRegControl0] & ISLC0DisableVregBit) != 0 {
		t.Fatalf("expected ISL9238C Control0 bit2 cleared (HW VINDPM on), got 0x%04x", bus.ISL[ISLRegControl0])
	}
	if ctrl.VindpmRelaxedMV != PPSRelaxedVindpmMV {
		t.Fatalf("expected relaxed VINDPM=%d, got %d", PPSRelaxedVindpmMV, ctrl.VindpmRelaxedMV)
	}

	// Simulate 4 s OCP VBUS drop (< 30 s CapForgetAfter): cap MUST remain latched, 0x39 restored on Revert.
	bus.Mem[0x1605] = 0xBF // PDIN# inactive
	bus.Mem[0x0794] = 0x00
	_, _ = ctrl.Step()
	if (bus.ISL[ISLRegControl0] & ISLC0DisableVregBit) == 0 {
		t.Fatalf("expected Revert to restore Control0 bit2=1 (0x0064), got 0x%04x", bus.ISL[ISLRegControl0])
	}
	now = now.Add(4 * time.Second)
	_, _ = ctrl.Step()
	if ctrl.LearnedCapMA == nil || *ctrl.LearnedCapMA != 1920 {
		t.Fatalf("OCP hiccup wiped LearnedCapMA! got %v", ctrl.LearnedCapMA)
	}

	// Reconnect after cooldown: must stay <= 1920 mA without tripping 2700 mA brownout!
	bus.SetScenario("pps_11v")
	bus.ACOKDelay = 0
	bus.BrownoutMA = 2700
	res2, _ := ctrl.Step()
	if res2.Action != "injected_and_ramped" || res2.FinalACL1MA != 1920 {
		t.Fatalf("expected stable ramp to retained 1920mA, got act=%s final=%d", res2.Action, res2.FinalACL1MA)
	}

	// Delayed thermal OPP drop after 45 s (> old 15 s EarlyDropWindow!) returning in 4 s:
	// MUST be recognized as OCP hiccup and step 1920 -> 1536 mA WITHOUT tripping the breaker!
	now = now.Add(45 * time.Second)
	bus.Mem[0x1605] = 0xBF
	bus.Mem[0x0794] = 0x00
	_, _ = ctrl.Step() // records pendingDropMA=1920
	now = now.Add(4 * time.Second)
	bus.SetScenario("pps_11v")
	bus.ACOKDelay = 0
	resCool, _ := ctrl.Step()
	if resCool.Action != "fault_cooldown" || ctrl.Tripped {
		t.Fatalf("expected non-tripped cooldown after 45s OPP hiccup, got act=%s tripped=%v", resCool.Action, ctrl.Tripped)
	}
	if ctrl.LearnedCapMA == nil || *ctrl.LearnedCapMA != 1536 {
		t.Fatalf("expected 80%% step-down to 1536mA, got %v", ctrl.LearnedCapMA)
	}
	now = now.Add(10 * time.Second)
	res3, _ := ctrl.Step()
	if res3.Action != "injected_and_ramped" || res3.FinalACL1MA != 1536 {
		t.Fatalf("expected stable convergence at 1536mA, got act=%s final=%d", res3.Action, res3.FinalACL1MA)
	}

	// Now force a floor-level brownout at 768 mA -> unsteppable cap (512 mA) on fault #4 -> MUST trip!
	now = now.Add(5 * time.Second)
	bus.BrownoutMA = 600
	bus.ISL[ISLRegInfo2] = 0x0116
	_, _ = ctrl.Step() // fault #3 (1536->1216, still steppable -> does NOT give up yet!)
	if ctrl.Tripped {
		t.Fatalf("breaker tripped prematurely while still steppable at %v mA", ctrl.LearnedCapMA)
	}
	now = now.Add(10 * time.Second)
	bus.SetScenario("pps_11v")
	bus.ACOKDelay = 0
	bus.BrownoutMA = 600 // fault #4: fails at 768 mA -> drops to floor 512 mA (unsteppable!) -> trips!
	_, _ = ctrl.Step()
	if !ctrl.Tripped || ctrl.ActiveInjected {
		t.Fatalf("expected circuit breaker tripped & reverted at floor 512 mA, tripped=%v active=%v", ctrl.Tripped, ctrl.ActiveInjected)
	}
	if (bus.ISL[ISLRegVINDPM] & 0x3F00) != 0x0C00 {
		t.Fatalf("expected 0x4B reset to 0x0C00 on trip revert, got 0x%04x", bus.ISL[ISLRegVINDPM])
	}
	resTrip, _ := ctrl.Step()
	if resTrip.Action != "fault_tripped" {
		t.Fatalf("expected fault_tripped action, got %s", resTrip.Action)
	}

	// If charger falls back to native Fixed PD (9V/2A=18W), Case 3 MUST unblock and boost cleanly!
	bus.SetScenario("pd_low_20w")
	bus.ACOKDelay = 0
	resFixed, _ := ctrl.Step()
	if ctrl.Tripped || resFixed.Action != "boosted_low_power_pd" || resFixed.FinalACL1MA != 1996 {
		t.Fatalf("expected Fixed PD fallback recovery, got tripped=%v act=%s final=%d", ctrl.Tripped, resFixed.Action, resFixed.FinalACL1MA)
	}

	// Real sustained unplug >= 30 s clears cap and breaker.
	bus.Mem[0x1605] = 0xBF
	bus.Mem[0x0794] = 0x00
	_, _ = ctrl.Step()
	now = now.Add(31 * time.Second)
	_, _ = ctrl.Step()
	if ctrl.Tripped || ctrl.LearnedCapMA != nil || ctrl.VindpmRelaxedMV != 0 {
		t.Fatalf("expected cap & breaker cleared after 31 s unplug, tripped=%v cap=%v", ctrl.Tripped, ctrl.LearnedCapMA)
	}
}

func TestNonBlockingGetStatusDuringRamp(t *testing.T) {
	bus := NewMockECBus("qc_5v")
	bus.ACOKDelay = 0
	cfgPath := filepath.Join(t.TempDir(), "config.json")
	daemon, err := NewHotfixDaemon(
		bus, "mock", "console", "mock", "mock", cfgPath,
		time.Hour, 10*time.Millisecond, 5*time.Millisecond,
	)
	if err != nil {
		t.Fatalf("NewHotfixDaemon failed: %v", err)
	}
	// Hold d.mu like a slow 5 s ramp would; GetStatus/GetHistory must still return immediately.
	daemon.mu.Lock()
	done := make(chan time.Duration, 1)
	go func() {
		t0 := time.Now()
		st := daemon.GetStatus()
		_ = daemon.GetHistory(10)
		if st["version"] != ServiceVersion {
			done <- -1
			return
		}
		done <- time.Since(t0)
	}()
	select {
	case dt := <-done:
		daemon.mu.Unlock()
		if dt < 0 {
			t.Fatalf("GetStatus returned bad version snapshot")
		}
	case <-time.After(200 * time.Millisecond):
		daemon.mu.Unlock()
		t.Fatalf("GetStatus blocked on d.mu during active ramp")
	}
}

func TestPPSKeepAliveShieldMasksAndRestores0308(t *testing.T) {
	// Non-PD QC 5V must leave 0x0308 bit 3 untouched.
	qcBus := NewMockECBus("qc_5v")
	qcBus.ACOKDelay = 0
	qcCtrl := NewHotfixController(qcBus, 1800, 4440)
	qcCtrl.SleepFn = func(time.Duration) {}
	if _, err := qcCtrl.Step(); err != nil {
		t.Fatalf("qc Step error: %v", err)
	}
	if qcCtrl.PDReadMasked || (qcBus.Mem[ECPDDevFlagsAddr]&ECIT8857PresentBit) == 0 {
		t.Fatalf("QC 5V should not mask 0x0308 bit 3: masked=%v r0308=0x%02x", qcCtrl.PDReadMasked, qcBus.Mem[ECPDDevFlagsAddr])
	}

	// PPS APDO masks 0x0308 bit 3 so 9.5 s tPPSRequest PD_INT# does not clear 0x05BF / GPD0.
	ppsBus := NewMockECBus("pps_11v")
	ppsBus.ACOKDelay = 0
	ppsBus.IT8857[0xB1] = 0x03 // connected PD sink (bit0=1, bit1=1, bit4=0)
	ppsCtrl := NewHotfixController(ppsBus, 2300, 9500)
	ppsCtrl.SleepFn = func(time.Duration) {}
	res, err := ppsCtrl.Step()
	if err != nil || res.Action != "injected_and_ramped" {
		t.Fatalf("pps Step failed: err=%v act=%s", err, res.Action)
	}
	if !ppsCtrl.PDReadMasked || (ppsBus.Mem[ECPDDevFlagsAddr]&ECIT8857PresentBit) != 0 {
		t.Fatalf("expected 0x0308 bit 3 masked during PPS: masked=%v r0308=0x%02x", ppsCtrl.PDReadMasked, ppsBus.Mem[ECPDDevFlagsAddr])
	}

	// Steady holding passes while IT8857 0xB1 remains connected sink.
	resHold, _ := ppsCtrl.Step()
	if resHold.Action != "holding" {
		t.Fatalf("expected holding while PPS sink attached, got %s", resHold.Action)
	}

	// IT8857 detach / OTG (0x18: bit0=0, bit4=1) must immediately unmask 0x0308 bit 3 and revert!
	ppsBus.IT8857[0xB1] = 0x18
	resDet, _ := ppsCtrl.Step()
	if resDet.Action != "reverted_it8857_detached" || ppsCtrl.PDReadMasked || ppsCtrl.ActiveInjected {
		t.Fatalf("expected immediate unmask+revert on IT8857 detach, got act=%s masked=%v active=%v", resDet.Action, ppsCtrl.PDReadMasked, ppsCtrl.ActiveInjected)
	}
	if (ppsBus.Mem[ECPDDevFlagsAddr] & ECIT8857PresentBit) == 0 {
		t.Fatalf("expected 0x0308 bit 3 restored, got 0x%02x", ppsBus.Mem[ECPDDevFlagsAddr])
	}
}

func TestCase3BreakerDoesNotSelfResetAndCase3To1CleansUp(t *testing.T) {
	now := time.Unix(1700001000, 0)
	bus := NewMockECBus("pd_low_20w")
	bus.ACOKDelay = 0
	bus.BrownoutMA = 600 // fails immediately at 768 mA -> floor 512 mA (unsteppable)

	ctrl := NewHotfixController(bus, 1800, 8190)
	ctrl.SleepFn = func(time.Duration) {}
	ctrl.NowFn = func() time.Time { return now }

	// Trip Case 3 itself 3 times at floor 512 mA -> MUST trip and STAY tripped!
	for i := 0; i < 3; i++ {
		if i > 0 {
			now = now.Add(10 * time.Second)
			bus.SetScenario("pd_low_20w")
			bus.ACOKDelay = 0
			bus.BrownoutMA = 600
		}
		_, _ = ctrl.Step()
		if i < 2 {
			// Simulate ACOK staying low past 2 s grace -> revert, then recover on next loop
			now = now.Add(3 * time.Second)
			bus.ISL[ISLRegInfo2] = 0x0116
			_, _ = ctrl.Step()
		}
	}
	if !ctrl.Tripped || ctrl.AppliedACL1MA != 0 || ctrl.HWVindpmEnabled {
		t.Fatalf("expected Case 3 tripped & cleaned up, tripped=%v acl1=%d hwv=%v", ctrl.Tripped, ctrl.AppliedACL1MA, ctrl.HWVindpmEnabled)
	}
	// Very next Step() on the SAME Fixed PD charger MUST remain fault_tripped (no infinite loop!).
	resNext, _ := ctrl.Step()
	if !ctrl.Tripped || resNext.Action != "fault_tripped" {
		t.Fatalf("Case 3 breaker bypassed itself! tripped=%v act=%s", ctrl.Tripped, resNext.Action)
	}

	// Now test Case 3 -> Case 1 (multi-port PD upgrade <45W -> 100W) cleans up 0x39 & 0x4B without touching 100W 0x3F.
	bus2 := NewMockECBus("pd_low_20w")
	bus2.ACOKDelay = 0
	ctrl2 := NewHotfixController(bus2, 2000, 8190)
	ctrl2.SleepFn = func(time.Duration) {}
	resBoost, _ := ctrl2.Step()
	if resBoost.Action != "boosted_low_power_pd" || !ctrl2.HWVindpmEnabled || (bus2.ISL[ISLRegControl0]&ISLC0DisableVregBit) != 0 {
		t.Fatalf("Case 3 boost failed: act=%s hwv=%v c0=0x%04x", resBoost.Action, ctrl2.HWVindpmEnabled, bus2.ISL[ISLRegControl0])
	}
	// Re-negotiate to 100W PD without unplugging
	bus2.Mem[0x05B1] = 100
	bus2.Mem[0x05B2], bus2.Mem[0x05B3] = uint8(20000>>8), uint8(20000&0xFF)
	bus2.Mem[0x05B4], bus2.Mem[0x05B5] = uint8(5000>>8), uint8(5000&0xFF)
	bus2.ISL[ISLRegACL1] = 0x1228 // 4648 mA set by stock EC
	resPass, _ := ctrl2.Step()
	if resPass.Action != "passthrough_high_power_pd" || ctrl2.HWVindpmEnabled || ctrl2.AppliedACL1MA != 0 {
		t.Fatalf("Case 3->1 cleanup failed: act=%s hwv=%v acl1=%d", resPass.Action, ctrl2.HWVindpmEnabled, ctrl2.AppliedACL1MA)
	}
	if (bus2.ISL[ISLRegControl0]&ISLC0DisableVregBit) == 0 || bus2.ISL[ISLRegVINDPM] != 0x0C00 || bus2.ISL[ISLRegACL1] != 0x1228 {
		t.Fatalf("Case 3->1 regs wrong: c0=0x%04x 4b=0x%04x 3f=0x%04x", bus2.ISL[ISLRegControl0], bus2.ISL[ISLRegVINDPM], bus2.ISL[ISLRegACL1])
	}
}

func TestBrownoutDebounceGraceAndNonPPSVindpmAndCrashRecovery(t *testing.T) {
	// 1. Startup crash recovery restores leaked 0x39 bit2=0 and stale 0x4B.
	busCrash := NewMockECBus("barrel")
	busCrash.ISL[ISLRegControl0] = 0x0060 // leaked bit2=0
	busCrash.ISL[ISLRegVINDPM] = 0x3600   // stale 18.4V
	rec, rawC0, err := RecoverStaleHWVindpm(busCrash)
	if err != nil || !rec || rawC0 != 0x0060 || busCrash.ISL[ISLRegControl0] != 0x0064 || busCrash.ISL[ISLRegVINDPM] != 0x0C00 {
		t.Fatalf("RecoverStaleHWVindpm failed: rec=%v raw=0x%04x c0=0x%04x 4b=0x%04x err=%v", rec, rawC0, busCrash.ISL[ISLRegControl0], busCrash.ISL[ISLRegVINDPM], err)
	}

	// 2. Brownout backoff followed 500 ms later by ACOK=0 (inside 1.25s t_ADP_DEB)
	// MUST NOT double-count fault or double-slash LearnedCapMA!
	now := time.Unix(1700002000, 0)
	bus := NewMockECBus("pps_11v")
	bus.ACOKDelay = 0
	bus.BrownoutMA = 2700
	ctrl := NewHotfixController(bus, 3800, 9500)
	ctrl.SleepFn = func(time.Duration) {}
	ctrl.NowFn = func() time.Time { return now }

	res1, _ := ctrl.Step()
	if res1.Action != "injected_with_backoff" || ctrl.LearnedCapMA == nil || *ctrl.LearnedCapMA != 1920 {
		t.Fatalf("expected initial backoff to 1920, got act=%s cap=%v", res1.Action, ctrl.LearnedCapMA)
	}
	// Verify relaxed VINDPM (7500 mV) was written immediately to 0x4B on PPS brownout!
	if bus.ISL[ISLRegVINDPM] != EncodeVindpmMV(PPSRelaxedVindpmMV) {
		t.Fatalf("expected immediate relaxed 0x4B=0x%04x, got 0x%04x", EncodeVindpmMV(PPSRelaxedVindpmMV), bus.ISL[ISLRegVINDPM])
	}
	// 500 ms later, simulate ACOK still 0 during t_ADP_DEB: must wait in brownout_recovering!
	now = now.Add(500 * time.Millisecond)
	bus.BrownoutMA = 1000
	bus.ISL[ISLRegInfo2] = 0x0116
	resGrace, _ := ctrl.Step()
	if resGrace.Action != "brownout_recovering" || *ctrl.LearnedCapMA != 1920 || ctrl.FaultCountRecent() != 1 {
		t.Fatalf("double-fault inside t_ADP_DEB grace! act=%s cap=%d faults=%d", resGrace.Action, *ctrl.LearnedCapMA, ctrl.FaultCountRecent())
	}

	// 3. Non-PPS 12V decoy brownout MUST NOT relax VINDPM down to 7500 mV!
	bus12 := NewMockECBus("qc_5v")
	bus12.SourceV = 12.0
	bus12.ACOKDelay = 0
	bus12.BrownoutMA = 1800
	ctrl12 := NewHotfixController(bus12, 2000, 10920)
	ctrl12.SleepFn = func(time.Duration) {}
	_, _ = ctrl12.Step()
	if ctrl12.VindpmRelaxedMV != 0 || bus12.ISL[ISLRegVINDPM] != EncodeVindpmMV(10920) {
		t.Fatalf("12V non-PPS VINDPM falsely relaxed: relaxed=%d reg=0x%04x", ctrl12.VindpmRelaxedMV, bus12.ISL[ISLRegVINDPM])
	}
}

func TestVindpmAutoStepdownAndIT8857IntAck(t *testing.T) {
	bus := NewMockECBus("pps_11v")
	bus.ACOKDelay = 0
	bus.IT8857[0xB1] = 0x03
	ctrl := NewHotfixController(bus, 1792, 9500)
	ctrl.SleepFn = func(time.Duration) {}

	res, err := ctrl.Step()
	if err != nil || res.Action != "injected_and_ramped" {
		t.Fatalf("initial inject failed: err=%v act=%s", err, res.Action)
	}

	// 1. IT8857 asserts PD_INT# low (0x160A bit1=0) with 0xBD bit0=1 during PDReadMasked:
	// controller must ACK 0xBC=0xFD so PD_INT# returns high and keep-alives are unblocked!
	bus.Mem[0x160A] &^= 0x02
	bus.IT8857[IT8857RegVendorInt] = 0x01
	_, _ = ctrl.Step()
	if ctrl.IT8857IntAcks != 1 || bus.IT8857[IT8857RegVendorWCInt] != IT8857WCClearVDM || (bus.Mem[0x160A]&0x02) == 0 {
		t.Fatalf("IT8857 int ack failed: acks=%d wc=0x%02x 160a=0x%02x", ctrl.IT8857IntAcks, bus.IT8857[IT8857RegVendorWCInt], bus.Mem[0x160A])
	}

	// 2. Simulate VBUS falling from 11V -> 5V so ISL9238C 0x3A bit13 (VINDPM_ACT) turns on
	// even at 512 mA light-load probe: 2 ticks -> 7500 mV, 2 ticks -> 5460 mV, 2 ticks -> 4440 mV!
	bus.ISL[ISLRegInfo1] = 0xE026
	for _, wantMV := range []int{7500, 5460, 4440} {
		_, _ = ctrl.Step() // streak 1
		_, _ = ctrl.Step() // streak 2 -> 512 mA probe confirms VBUS_open < VINDPM -> step down
		if ctrl.VindpmAutoMV != wantMV || bus.ISL[ISLRegVINDPM] != EncodeVindpmMV(wantMV) {
			t.Fatalf("expected VINDPM auto stepdown to %dmV, got auto=%dmV reg=0x%04x", wantMV, ctrl.VindpmAutoMV, bus.ISL[ISLRegVINDPM])
		}
	}
}

func TestVindpmLightLoadProbeHoldsPeakVoltageAndCustomInputVoltageEstimate(t *testing.T) {
	now := time.Unix(1700003000, 0)
	bus := NewMockECBus("pps_11v")
	bus.ACOKDelay = 0
	bus.SourceV = 10.9
	bus.VbusDroopOhm = 0.9 // 2.048A -> 9.06V (< 9.22V -> bit13=1); 0.512A -> 10.44V (> 9.22V -> bit13=0)
	bus.DynamicVindpm = true
	bus.IT8857[0xB1] = 0x03

	ctrl := NewHotfixController(bus, 2048, 9200)
	ctrl.SleepFn = func(time.Duration) {}
	ctrl.NowFn = func() time.Time { return now }

	res, err := ctrl.Step()
	if err != nil || res.Action != "injected_and_ramped" {
		t.Fatalf("initial inject failed: err=%v act=%s", err, res.Action)
	}
	wantReg := EncodeVindpmMV(9200)

	// 1. Under load at 2048 mA, VBUS droops to 9.06 V <= 9.22 V so bit13=1,
	// but 512 mA light-load probe sees VBUS_open = 10.44 V > 9.22 V (bit13=0).
	// Controller MUST preserve 9200 mV (NO false stepdown to 7500/5460) and mark hold verified!
	_, _ = ctrl.Step()
	_, _ = ctrl.Step()
	if ctrl.VindpmAutoMV != 0 || bus.ISL[ISLRegVINDPM] != wantReg || !ctrl.VindpmHoldVerified {
		t.Fatalf("healthy load VINDPM falsely stepped down: auto=%d reg=0x%04x hold=%v", ctrl.VindpmAutoMV, bus.ISL[ISLRegVINDPM], ctrl.VindpmHoldVerified)
	}
	if int(bus.ISL[ISLRegACL1]&0x1FFC) != 2048 {
		t.Fatalf("ACL1 not restored after 512mA probe: got %d mA", bus.ISL[ISLRegACL1]&0x1FFC)
	}

	// Verify EstimateInputVoltage on custom profile when EC PDO buffer is stale/invalid:
	// while actively clamping at 9216 mV -> vindpm_clamped (~9.22V), NOT 5.0V!
	ec, _ := ReadECState(bus)
	ec.PDO = ECPDO{Valid: false, RawHex: "0xfe000020"}
	ctrl.LastValidPDO = ECPDO{}
	chg := ctrl.ReadChargerStatus(true)
	cfg := HotfixConfig{Enabled: true, Profile: "custom", TargetMA: 2048, VindpmMV: 9200}
	estV, src := EstimateInputVoltage(ec, chg, cfg, ctrl)
	if estV < 9.0 || src != "vindpm_clamped" {
		t.Fatalf("expected vindpm_clamped >=9V on custom PPS, got %.2fV (%s)", estV, src)
	}
	// Transient 1-tick bit13=0 boundary flicker within 8s hysteresis MUST stay smoothly
	// clamped (no 7.5V <-> 11V UI jitter) AND MUST NOT reset the 60s probe cooldown!
	chg.VindpmActive = false
	estFlicker, srcFlicker := EstimateInputVoltage(ec, chg, cfg, ctrl)
	if srcFlicker != "vindpm_clamped" || estFlicker > 9.5 {
		t.Fatalf("boundary flicker jumped out of vindpm_clamped: %.2fV (%s)", estFlicker, srcFlicker)
	}
	// Simulate 6 cycles of boundary bit13 flickering (0 -> 1 -> 1) over 12 seconds:
	// vindpm_hold_verified MUST remain logged only ONCE (zero 2-second probe storm!).
	histBefore := len(ctrl.History)
	for i := 0; i < 6; i++ {
		now = now.Add(1 * time.Second)
		bus.SourceV = 11.4 // briefly clears bit13
		_, _ = ctrl.Step()
		now = now.Add(1 * time.Second)
		bus.SourceV = 10.9 // bit13 returns
		_, _ = ctrl.Step()
		_, _ = ctrl.Step()
	}
	if len(ctrl.History) != histBefore {
		t.Fatalf("boundary flicker re-triggered 512mA probe during 60s cooldown! history=%v", ctrl.History[histBefore:])
	}

	// After 10 seconds of continuous bit13=0 (past 8s hysteresis), EstimateInputVoltage
	// smoothly releases back to pps_inferred (~11V), NOT 5.0V!
	ctrl.LastValidPDO = ECPDO{}
	now = now.Add(10 * time.Second)
	estV2, src2 := EstimateInputVoltage(ec, chg, cfg, ctrl)
	if estV2 < 10.5 || src2 != "pps_inferred" {
		t.Fatalf("expected pps_inferred ~11V on custom PPS after hysteresis, got %.2fV (%s)", estV2, src2)
	}

	// 2. Now simulate true adapter 5V fallback after 60s probe cooldown elapses:
	// even at 512 mA, VBUS = 4.54 V < 9.22 V -> MUST step down 9200 -> 7500 -> 5460 -> 4440 mV!
	now = now.Add(65 * time.Second)
	bus.SourceV = 5.0
	for _, wantMV := range []int{7500, 5460, 4440} {
		_, _ = ctrl.Step()
		_, _ = ctrl.Step()
		if ctrl.VindpmAutoMV != wantMV || bus.ISL[ISLRegVINDPM] != EncodeVindpmMV(wantMV) {
			t.Fatalf("true 5V fallback failed to step down to %dmV: auto=%d reg=0x%04x", wantMV, ctrl.VindpmAutoMV, bus.ISL[ISLRegVINDPM])
		}
	}
	if ctrl.VindpmHoldVerified {
		t.Fatalf("VindpmHoldVerified should clear after true auto stepdown")
	}
}
