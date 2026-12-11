package main

import (
	"encoding/json"
	"fmt"
	"math"
	"net/http"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"time"
)

type HotfixConfig struct {
	Enabled   bool    `json:"enabled"`
	Profile   string  `json:"profile"`
	TargetMA  int     `json:"target_ma"`
	VindpmMV  int     `json:"vindpm_mv"`
	ACOKWaitS float64 `json:"acok_wait_s"`
}

type DaemonEvent struct {
	TS      string  `json:"ts"`
	Epoch   float64 `json:"epoch"`
	Level   string  `json:"level"`
	Message string  `json:"message"`
}

type HistoryPoint struct {
	T            float64 `json:"t"`
	TS           string  `json:"ts"`
	NetW         float64 `json:"net_w"`
	CurrentMA    int     `json:"current_ma"`
	VoltageMV    int     `json:"voltage_mv"`
	RemMAh       int     `json:"rem_mah"`
	Percent      *int    `json:"percent"`
	ACL1MA       int     `json:"acl1_ma"`
	ChgCurMA     int     `json:"chg_cur_ma"`
	ACOK         bool    `json:"acok"`
	GPD0         bool    `json:"gpd0"`
	ICState      int     `json:"ic_state"`
	EstInputV    float64 `json:"est_input_v"`
	EstInputW    float64 `json:"est_input_w"`
	VindpmMV     int     `json:"vindpm_mv"`
	VindpmActive bool    `json:"vindpm_active"`
	LearnedCapMA *int    `json:"learned_cap_ma,omitempty"`
	Action       string  `json:"action,omitempty"`
}

// EstimateInputVoltage returns the best physically grounded VBUS estimate (V)
// and its provenance tag, avoiding misleading 5 V defaults on custom PPS profiles.
func EstimateInputVoltage(ec ECState, chg ChargerStatus, cfg HotfixConfig, ctrl *HotfixController) (float64, string) {
	if !ec.GPD0 || !chg.ACOK {
		if ec.ActMV >= 4500 && !ctrl.ActiveInjected {
			return math.Round(float64(ec.ActMV)/10.0) / 100.0, "ec_contract"
		}
		if ec.PDO.Valid && ec.PDO.MaxMV >= 4500 {
			return math.Round(float64(ec.PDO.MaxMV)/10.0) / 100.0, "pdo"
		}
		if ctrl.LastValidPDO.Valid && ctrl.LastValidPDO.MaxMV >= 4500 {
			return math.Round(float64(ctrl.LastValidPDO.MaxMV)/10.0) / 100.0, "pdo_cached"
		}
		if pm, ok := FindProfile(cfg.Profile); ok {
			return pm.NominalV, "profile"
		}
		return 5.0, "default"
	}
	if !ctrl.ActiveInjected && ec.ActMV >= 4500 {
		return math.Round(float64(ec.ActMV)/10.0) / 100.0, "ec_contract"
	}
	if ctrl.ActiveInjected && ctrl.HWVindpmEnabled && ctrl.VindpmEngaged(chg.VindpmActive) && chg.VindpmMVApprox >= 4096 {
		return math.Round(float64(chg.VindpmMVApprox)/10.0) / 100.0, "vindpm_clamped"
	}

	var v float64
	var src string
	switch {
	case ec.PDO.Valid && ec.PDO.MaxMV >= 4500:
		v = float64(ec.PDO.MaxMV) / 1000.0
		src = "pdo"
	case ctrl.LastValidPDO.Valid && ctrl.LastValidPDO.MaxMV >= 4500:
		v = float64(ctrl.LastValidPDO.MaxMV) / 1000.0
		src = "pdo_cached"
	default:
		if pm, ok := FindProfile(cfg.Profile); ok {
			v = pm.NominalV
			src = "profile"
		} else {
			isPD := (ec.PortB&0x40) != 0 || ctrl.PDReadMasked
			if isPD {
				v = 11.0
				src = "pps_inferred"
			} else {
				refMV := ctrl.VbusFloorMV
				if cfg.VindpmMV > refMV {
					refMV = cfg.VindpmMV
				}
				switch {
				case refMV >= 10000:
					v = 12.0
				case refMV >= 7200:
					v = 9.0
				default:
					v = 5.0
				}
				src = "vindpm_inferred"
			}
		}
	}

	if ctrl.ActiveInjected && ctrl.VindpmAutoMV > 0 {
		switch {
		case ctrl.VindpmAutoMV <= 4500 && v > 5.0:
			v = 5.0
			src = "vindpm_stepdown"
		case ctrl.VindpmAutoMV <= 5600 && v > 7.5:
			v = 7.5
			src = "vindpm_stepdown"
		case ctrl.VindpmAutoMV <= 7600 && v > 9.0:
			v = 9.0
			src = "vindpm_stepdown"
		}
	}

	floorMV := ctrl.VbusFloorMV
	if ctrl.HWVindpmEnabled && !chg.VindpmActive && chg.VindpmMVApprox > floorMV {
		floorMV = chg.VindpmMVApprox
	}
	if floorMV > 0 && float64(floorMV)/1000.0 > v {
		v = float64(floorMV) / 1000.0
		src = "vbus_floor"
	}
	return math.Round(v*100.0) / 100.0, src
}

type Classification struct {
	Code   string `json:"code"`
	Label  string `json:"label"`
	Detail string `json:"detail"`
	Tone   string `json:"tone"`
}

func ClassifyCharger(ec ECState, chg ChargerStatus, activeInjected bool, appliedACL1MA int) Classification {
	if ec.BarrelAC {
		return Classification{
			Code:   "barrel_ac",
			Label:  "圆口电源已接管（安全让权）",
			Detail: "检测到 0x03BD bit0 = 1，热补丁自动保持休眠，不干预原装供电。",
			Tone:   "cyan",
		}
	}
	if (ec.PortB & 0x08) != 0 {
		return Classification{
			Code:   "sourcing_otg",
			Label:  "USB-C 反向供电 (OTG)",
			Detail: "Port B 处于 Source 角色（0x0794 bit3=1），硬件防倒灌互锁生效，禁止注入。",
			Tone:   "slate",
		}
	}
	if ec.SMBus4Paused {
		return Classification{
			Code:   "smbus4_locked",
			Label:  "SMBus4 暂停锁未释放 (0x030E)",
			Detail: "检测到 0x030E bit1 = 1，EC 原生 PD 轮询 (0x0B11C) 处于暂停态；请等待自动释放或重启服务。",
			Tone:   "coral",
		}
	}
	if !ec.PDINActive {
		return Classification{
			Code:   "battery_only",
			Label:  "纯电池运行（未接 USB-C）",
			Detail: "未检测到 VBUS ≥ 4.73V 输入，后台服务低开销待命中。",
			Tone:   "slate",
		}
	}
	if (ec.PortB & 0x80) == 0 {
		return Classification{
			Code:   "pdin_pending",
			Label:  "检测到 VBUS，等待 EC 识别 PD",
			Detail: "PDIN# 为真 (VBUS ≥ 4.73V)，但 EC Port B (0x0794) 尚未上报连接；正在等待 EC 响应 PD_INT#。",
			Tone:   "amber",
		}
	}
	if ec.State05B7 == 2 && ec.ActW >= 45 && !activeInjected {
		return Classification{
			Code:   "pd_high_power",
			Label:  fmt.Sprintf("高功率 PD 原生直通 (%dW)", ec.ActW),
			Detail: fmt.Sprintf("原厂 EC 正常协商 %dmV / %dmA，热补丁自动直通零干预。", ec.ActMV, ec.ActMA),
			Tone:   "cyan",
		}
	}
	isPD := (ec.PortB & 0x40) != 0
	if activeInjected && ec.GPD0 && chg.ACOK {
		if isPD {
			return Classification{
				Code:   "patched_pps",
				Label:  fmt.Sprintf("PPS 合约已接管 · %d mA", chg.ACL1MA),
				Detail: "绕过 EC APDO 清零分支，已开启 GPD0 与 VINDPM 保护并保持 ACOK 正常。",
				Tone:   "emerald",
			}
		}
		return Classification{
			Code:   "patched_5v_qc",
			Label:  fmt.Sprintf("QC / 5V 升压供电中 · %d mA", chg.ACL1MA),
			Detail: "GPD0 与 ISL9238C Boost 已接通；A→C 无 D+/D- 发码芯片默认 5V（外接诱骗线可吃 9/12V）。",
			Tone:   "emerald",
		}
	}
	if appliedACL1MA > 0 && ec.GPD0 && chg.ACOK {
		return Classification{
			Code:   "boosted_pd_low",
			Label:  fmt.Sprintf("低功率 PD 已提流 (%dW · %d mA)", ec.ActW, chg.ACL1MA),
			Detail: fmt.Sprintf("保留原厂 %dmV/%dmA 合约，已解除 EC 锁死的 512mA 限流。", ec.ActMV, ec.ActMA),
			Tone:   "emerald",
		}
	}
	if !ec.GPD0 && ec.State05B7 == 0 {
		if isPD {
			return Classification{
				Code:   "cutoff_pps",
				Label:  "PPS 被 EC 切断（假充电）",
				Detail: "PDIN# 为真导致系统显示在充，但 EC 将 APDO 预算清零并拉低 GPD0。打开热补丁即可恢复。",
				Tone:   "coral",
			}
		}
		return Classification{
			Code:   "cutoff_qc_5v",
			Label:  "QC / 5V 被 EC 切断（假充电）",
			Detail: "VBUS ≥ 4.73V 触发假充电图标，但 GPD0=0 / ACOK=0 实际纯耗电池。打开热补丁即可接管。",
			Tone:   "coral",
		}
	}
	if ec.GPD0 && ec.ActW > 0 && ec.ActW < 45 && chg.ACL1MA <= 512 {
		return Classification{
			Code:   "pd_low_locked",
			Label:  fmt.Sprintf("低功率 PD 被锁 512 mA (%dW)", ec.ActW),
			Detail: "GPD0 已开但原厂表将 ACL1 锁在 512 mA。打开热补丁可平滑提到合约电流的 90%。",
			Tone:   "amber",
		}
	}
	return Classification{
		Code:   "transitioning",
		Label:  "状态切换 / 等待 ACOK 去抖",
		Detail: "ISL9238C 上电去抖约 1.25 秒，正在校验 ACOK (0x4D bit14)。",
		Tone:   "amber",
	}
}

type HotfixDaemon struct {
	bus          ECBus
	mode         string
	runtimeKind  string // "windows_service" or "console"
	dllPath      string
	moduleSource string
	configPath   string
	reportsDir   string
	pollInterval time.Duration

	mu                     sync.Mutex
	snapMu                 sync.RWMutex
	abortCount             atomic.Int32
	testWG                 sync.WaitGroup
	userDisabledDuringTest bool
	startedAt              time.Time
	config           HotfixConfig
	ctrl             *HotfixController
	icID             map[string]any
	history          []HistoryPoint
	historySnap      []HistoryPoint
	events           []DaemonEvent
	lastIT8857At     time.Time
	cachedIT8857     map[string]any
	latestStatus     map[string]any
	latestStatusJSON []byte
	testState        map[string]any

	stopCh chan struct{}
	doneCh chan struct{}
	once   sync.Once
}

func NewHotfixDaemon(
	bus ECBus,
	mode string,
	runtimeKind string,
	dllPath string,
	moduleSource string,
	configPath string,
	pollInterval time.Duration,
	acokPoll time.Duration,
	rampDelay time.Duration,
) (*HotfixDaemon, error) {
	if pollInterval <= 0 {
		pollInterval = 500 * time.Millisecond
	}
	d := &HotfixDaemon{
		bus:          bus,
		mode:         mode,
		runtimeKind:  runtimeKind,
		dllPath:      dllPath,
		moduleSource: moduleSource,
		configPath:   configPath,
		reportsDir:   filepath.Join(filepath.Dir(configPath), "reports"),
		pollInterval: pollInterval,
		startedAt:    time.Now(),
		cachedIT8857: map[string]any{"0xb0": nil, "0xb1": nil},
		testState:    map[string]any{"running": false, "phase": "idle", "progress": 0.0, "last_report": nil},
		stopCh:       make(chan struct{}),
		doneCh:       make(chan struct{}),
	}
	d.config = d.loadConfig()
	d.ctrl = NewHotfixController(bus, d.config.TargetMA, d.config.VindpmMV)
	d.ctrl.AbortFn = func() bool { return d.abortCount.Load() > 0 }
	d.ctrl.ACOKWait = time.Duration(d.config.ACOKWaitS * float64(time.Second))
	if acokPoll > 0 {
		d.ctrl.ACOKPoll = acokPoll
	}
	if rampDelay > 0 {
		d.ctrl.RampDelay = rampDelay
	}

	if recovered, raw030e, rerr := RecoverStaleSMBus4Lock(bus); rerr == nil && recovered {
		d.recordEvent("warn", fmt.Sprintf("检测到残留 SMBus4 暂停锁 (0x030E=0x%02x bit1=1)，已自动释放并触发 EC PD 刷新", raw030e))
		if mode == "live" {
			time.Sleep(250 * time.Millisecond)
		}
	}
	if recPD, raw0308, perr := RecoverStaleIT8857Flag(bus); perr == nil && recPD {
		d.recordEvent("warn", fmt.Sprintf("检测到残留 PD 读屏蔽位 (0x0308=0x%02x bit3=0)，已自动恢复并触发 EC PD 刷新", raw0308))
		if mode == "live" {
			time.Sleep(250 * time.Millisecond)
		}
	}

	ok, mfr, dev, err := d.ctrl.VerifyChargerIC()
	if err != nil {
		return nil, fmt.Errorf("verify ISL9238C failed: %w", err)
	}
	d.icID = map[string]any{
		"ok":  ok,
		"mfr": fmt.Sprintf("0x%04x", mfr),
		"dev": fmt.Sprintf("0x%04x", dev),
	}
	if !ok {
		return nil, fmt.Errorf("ISL9238C ID mismatch: mfr=0x%04x dev=0x%04x", mfr, dev)
	}
	if recV, raw039, verr := RecoverStaleHWVindpm(bus); verr == nil && recV {
		d.recordEvent("warn", fmt.Sprintf("检测到残留硬件 VINDPM 开启位 (0x39=0x%04x bit2=0)，已自动恢复原厂默认并清零 0x4B", raw039))
	}
	d.recordEvent("info", fmt.Sprintf("服务启动 (%s/%s) · ISL9238C OK (0x%04x/0x%04x)", mode, runtimeKind, mfr, dev))
	d.tickOnce()
	return d, nil
}

func (d *HotfixDaemon) loadConfig() HotfixConfig {
	cfg := HotfixConfig{
		Enabled:   true,
		Profile:   "5v",
		TargetMA:  1800,
		VindpmMV:  4440,
		ACOKWaitS: 3.0,
	}
	raw, err := os.ReadFile(d.configPath)
	if err != nil {
		return cfg
	}
	var parsed HotfixConfig
	if err := json.Unmarshal(raw, &parsed); err != nil {
		return cfg
	}
	if parsed.Profile != "custom" {
		if _, ok := FindProfile(parsed.Profile); !ok {
			parsed.Profile = "5v"
		}
	}
	if parsed.TargetMA < 256 {
		parsed.TargetMA = 256
	}
	if parsed.TargetMA > HardMaxMA {
		parsed.TargetMA = HardMaxMA
	}
	if parsed.VindpmMV < 4096 {
		parsed.VindpmMV = 4096
	}
	if parsed.VindpmMV > 18432 {
		parsed.VindpmMV = 18432
	}
	if parsed.ACOKWaitS < 0.5 || parsed.ACOKWaitS > 8.0 {
		parsed.ACOKWaitS = 3.0
	}
	return parsed
}

func (d *HotfixDaemon) saveConfigLocked() {
	if d.configPath == "" {
		return
	}
	if err := os.MkdirAll(filepath.Dir(d.configPath), 0o755); err != nil {
		return
	}
	b, err := json.MarshalIndent(d.config, "", "  ")
	if err != nil {
		return
	}
	tmp := d.configPath + ".tmp"
	if err := os.WriteFile(tmp, b, 0o644); err == nil {
		_ = os.Rename(tmp, d.configPath)
	}
}

func (d *HotfixDaemon) recordEvent(level, msg string) {
	evt := DaemonEvent{
		TS:      time.Now().Format("15:04:05"),
		Epoch:   math.Round(float64(time.Now().UnixMilli())/10.0) / 100.0,
		Level:   level,
		Message: msg,
	}
	d.events = append(d.events, evt)
	if len(d.events) > 120 {
		d.events = d.events[len(d.events)-120:]
	}
}

func (d *HotfixDaemon) syncCtrlHistoryLocked(prevLen int) {
	for _, item := range d.ctrl.History[prevLen:] {
		lvl := "ok"
		if strings.Contains(item, "backoff") || strings.Contains(item, "fail") ||
			strings.Contains(item, "no_acok") || strings.Contains(item, "fault_tripped") {
			lvl = "warn"
		} else if strings.HasPrefix(item, "revert:") || strings.HasPrefix(item, "config_") ||
			strings.HasPrefix(item, "pdo_cap:") || strings.HasPrefix(item, "contract_cap:") ||
			strings.HasPrefix(item, "clear_") || strings.HasPrefix(item, "ramp_aborted:") {
			lvl = "info"
		}
		d.recordEvent(lvl, item)
	}
}

func (d *HotfixDaemon) publishSnapshotLocked() {
	b, _ := json.Marshal(d.latestStatus)
	hCopy := make([]HistoryPoint, len(d.history))
	copy(hCopy, d.history)
	d.snapMu.Lock()
	d.latestStatusJSON = b
	d.historySnap = hCopy
	d.snapMu.Unlock()
}

func (d *HotfixDaemon) readBatteryFullLocked() ECBattery {
	bat, _ := ReadECBattery(d.bus)
	mdcp, _ := readU16LEStable(d.bus, 0x036A)
	mbcp, _ := readU16LEStable(d.bus, 0x036C)
	if mbcp >= 500 && mbcp <= 15000 {
		v := int(mbcp)
		bat.FullMAh = &v
	}
	if mdcp >= 500 && mdcp <= 15000 {
		v := int(mdcp)
		bat.DesignMAh = &v
	}
	if d.mode == "mock" {
		if bat.FullMAh != nil && *bat.FullMAh > 0 {
			pct := int(math.Round(float64(bat.RemMAh) * 100.0 / float64(*bat.FullMAh)))
			if pct < 0 {
				pct = 0
			}
			if pct > 100 {
				pct = 100
			}
			bat.Percent = &pct
		}
		r344, _ := d.bus.Read8(0x0344)
		r35e, _ := d.bus.Read8(0x035E)
		ac := (r344&1) != 0 && r35e == 0
		bat.OSAC = &ac
		return bat
	}
	osPwr := ReadOSPowerStatus()
	bat.OSAC = osPwr.ACOnline
	bat.Percent = osPwr.Percent
	if bat.Percent == nil && bat.FullMAh != nil && *bat.FullMAh > 0 {
		pct := int(math.Round(float64(bat.RemMAh) * 100.0 / float64(*bat.FullMAh)))
		if pct < 0 {
			pct = 0
		}
		if pct > 100 {
			pct = 100
		}
		bat.Percent = &pct
	}
	return bat
}

func (d *HotfixDaemon) tickOnce() {
	d.mu.Lock()
	defer d.mu.Unlock()

	if mb, ok := d.bus.(*MockECBus); ok {
		mb.TickPhysics(d.pollInterval.Seconds())
	}

	prevHist := len(d.ctrl.History)
	var act string
	if running, _ := d.testState["running"].(bool); running {
		phase, _ := d.testState["phase"].(string)
		act = "test:" + phase
	} else if d.config.Enabled {
		res, err := d.ctrl.Step()
		if err != nil {
			d.recordEvent("error", "轮询异常: "+err.Error())
			if d.latestStatus != nil {
				d.latestStatus["error"] = err.Error()
				d.publishSnapshotLocked()
			}
			return
		}
		act = res.Action
	} else {
		if d.ctrl.ActiveInjected || d.ctrl.AppliedACL1MA > 0 || d.ctrl.HWVindpmEnabled || d.ctrl.PDReadMasked {
			d.ctrl.Revert("user_disabled")
		}
		act = "paused_by_user"
	}
	d.syncCtrlHistoryLocked(prevHist)

	ec, err := ReadECState(d.bus)
	if err != nil {
		d.recordEvent("error", "读取 EC 状态异常: "+err.Error())
		return
	}
	chg := d.ctrl.ReadChargerStatus(true)
	bat := d.readBatteryFullLocked()

	if time.Since(d.lastIT8857At) >= 2*time.Second {
		if b0, _, ok, _ := d.bus.SMBus4ReadByte(IT8857Addr8, 0xB0); ok {
			d.cachedIT8857["0xb0"] = fmt.Sprintf("0x%02x", b0)
		}
		if b1, _, ok, _ := d.bus.SMBus4ReadByte(IT8857Addr8, 0xB1); ok {
			d.cachedIT8857["0xb1"] = fmt.Sprintf("0x%02x", b1)
		}
		d.lastIT8857At = time.Now()
	}

	r035e, _ := d.bus.Read8(0x035E)
	r03bd, _ := d.bus.Read8(0x03BD)
	r1604, _ := d.bus.Read8(0x1604)
	r1605, _ := d.bus.Read8(0x1605)
	r160a, _ := d.bus.Read8(0x160A)
	r030e, _ := d.bus.Read8(0x030E)

	ecMap := map[string]any{
		"sig_ok":                 ec.SigOK,
		"spctrl1":                ec.SpCtrl1,
		"spctrl1_hex":            fmt.Sprintf("0x%02x", ec.SpCtrl1),
		"gpd0":                   ec.GPD0,
		"pdin_active":            ec.PDINActive,
		"pd_int_high":            ec.PDIntHigh,
		"it8857_present":         ec.IT8857Present || d.ctrl.PDReadMasked,
		"barrel_ac":              ec.BarrelAC,
		"chg_disabled":           ec.ChgDisabled,
		"port_b":                 ec.PortB,
		"port_b_hex":             fmt.Sprintf("0x%02x", ec.PortB),
		"state_05b7":             ec.State05B7,
		"neg_w":                  ec.NegW,
		"act_w":                  ec.ActW,
		"act_mv":                 ec.ActMV,
		"act_ma":                 ec.ActMA,
		"flags_03b7":             ec.Flags03B7,
		"flags_03b7_hex":         fmt.Sprintf("0x%02x", ec.Flags03B7),
		"r035e_noac":             (r035e & 1) != 0,
		"r035e_hex":              fmt.Sprintf("0x%02x", r035e),
		"r03bd_hex":              fmt.Sprintf("0x%02x", r03bd),
		"r1604_hex":              fmt.Sprintf("0x%02x", r1604),
		"r1605_hex":              fmt.Sprintf("0x%02x", r1605),
		"r160a_hex":              fmt.Sprintf("0x%02x", r160a),
		"smbus4_paused":          (r030e & 0x02) != 0,
		"port_b_sink_connected":  ec.PortBSinkConnected(),
		"hardware_safe_to_patch": d.ctrl.safeToOperate(ec),
		"pdo":                    ec.PDO,
	}

	ec.SMBus4Paused = (r030e & ECSMBus4PauseBit) != 0
	cls := ClassifyCharger(ec, chg, d.ctrl.ActiveInjected, d.ctrl.AppliedACL1MA)
	if d.ctrl.Tripped && !ec.BarrelAC && ec.PDINActive {
		cnt := d.ctrl.TripFaultCount
		if cnt == 0 {
			cnt = d.ctrl.FaultCountRecent()
		}
		cls = Classification{
			Code:   "fault_tripped",
			Label:  "连续过流/掉电已自动熔断",
			Detail: fmt.Sprintf("120s 内触发 %d 次保护 (%s)，已降到底限仍不稳定，停止注入以防反复重启；点击重置上限或切换低功率档后恢复。", cnt, d.ctrl.TripReason),
			Tone:   "coral",
		}
	}
	estInputV, estInputVSrc := EstimateInputVoltage(ec, chg, d.config, d.ctrl)
	estInputW := 0.0
	if ec.GPD0 && chg.ACOK {
		estInputW = math.Round(estInputV*float64(chg.ACL1MA)/100.0) / 10.0
	}

	now := time.Now()
	epoch := math.Round(float64(now.UnixMilli())/10.0) / 100.0
	var capCopy *int
	if d.ctrl.LearnedCapMA != nil {
		v := *d.ctrl.LearnedCapMA
		capCopy = &v
	}
	pt := HistoryPoint{
		T:            epoch,
		TS:           now.Format("15:04:05"),
		NetW:         bat.NetW,
		CurrentMA:    bat.CurrentMA,
		VoltageMV:    bat.VoltageMV,
		RemMAh:       bat.RemMAh,
		Percent:      bat.Percent,
		ACL1MA:       chg.ACL1MA,
		ChgCurMA:     chg.ChgCurMA,
		ACOK:         chg.ACOK,
		GPD0:         ec.GPD0,
		ICState:      chg.StateBits,
		EstInputV:    estInputV,
		EstInputW:    estInputW,
		VindpmMV:     chg.VindpmMVApprox,
		VindpmActive: chg.VindpmActive,
		LearnedCapMA: capCopy,
		Action:       act,
	}
	d.history = append(d.history, pt)
	if len(d.history) > 240 {
		d.history = d.history[len(d.history)-240:]
	}

	var mockSc any = nil
	if mb, ok := d.bus.(*MockECBus); ok {
		mockSc = mb.Scenario
	}
	evStart := len(d.events) - 30
	if evStart < 0 {
		evStart = 0
	}
	evCopy := make([]DaemonEvent, len(d.events)-evStart)
	copy(evCopy, d.events[evStart:])

	d.latestStatus = map[string]any{
		"version":       ServiceVersion,
		"mode":          d.mode,
		"runtime_kind":  d.runtimeKind,
		"mock_scenario": mockSc,
		"is_admin":      IsCurrentProcessAdmin(),
		"timestamp":     now.Format("2006-01-02 15:04:05"),
		"epoch":         epoch,
		"uptime_s":      math.Round(time.Since(d.startedAt).Seconds()*10.0) / 10.0,
		"action":        act,
		"error":         nil,
		"isl9238c_id":   d.icID,
		"pawnio": map[string]any{
			"dll":    d.dllPath,
			"module": d.moduleSource,
		},
		"config": d.config,
		"controller": map[string]any{
			"active_injected":      d.ctrl.ActiveInjected,
			"pd_read_masked":       d.ctrl.PDReadMasked,
			"hw_vindpm_enabled":    d.ctrl.HWVindpmEnabled,
			"applied_acl1_ma":      d.ctrl.AppliedACL1MA,
			"learned_cap_ma":       d.ctrl.LearnedCapMA,
			"vindpm_relaxed_mv":    d.ctrl.VindpmRelaxedMV,
			"vindpm_auto_mv":       d.ctrl.VindpmAutoMV,
			"vbus_floor_mv":        d.ctrl.VbusFloorMV,
			"vindpm_hold_verified": d.ctrl.VindpmHoldVerified,
			"last_valid_pdo":       d.ctrl.LastValidPDO,
			"it8857_int_acks":      d.ctrl.IT8857IntAcks,
			"fault_count_120s":     d.ctrl.FaultCountRecent(),
			"fault_count_60s":      d.ctrl.FaultCountRecent(),
			"tripped":              d.ctrl.Tripped,
			"trip_reason":          d.ctrl.TripReason,
			"cooldown_s":           d.ctrl.CooldownRemainingS(),
			"est_input_v":          estInputV,
			"est_input_v_source":   estInputVSrc,
			"est_input_w":          estInputW,
		},
		"classification": cls,
		"ec":             ecMap,
		"charger":        chg,
		"it8857":         map[string]any{"0xb0": d.cachedIT8857["0xb0"], "0xb1": d.cachedIT8857["0xb1"]},
		"battery":        bat,
		"interlocks": map[string]bool{
			"h2ram_signature":   ec.SigOK,
			"i2ec_rw":           (ec.SpCtrl1 & 0x03) == 0x03,
			"isl9238c_id":       d.icID["ok"] == true,
			"it8857_present":    ec.IT8857Present || d.ctrl.PDReadMasked,
			"no_barrel_ac":      !ec.BarrelAC,
			"not_sourcing_otg":  (ec.PortB & 0x08) == 0,
			"pdin_active":       ec.PDINActive,
			"smbus4_lock_clean": (r030e & 0x02) == 0,
		},
		"profiles":   ProfileList,
		"test_state": copyMap(d.testState),
		"events":     evCopy,
	}
	d.publishSnapshotLocked()
}

func copyMap(m map[string]any) map[string]any {
	out := make(map[string]any, len(m))
	for k, v := range m {
		out[k] = v
	}
	return out
}

func (d *HotfixDaemon) Start() {
	go func() {
		defer close(d.doneCh)
		ticker := time.NewTicker(d.pollInterval)
		defer ticker.Stop()
		for {
			select {
			case <-d.stopCh:
				return
			case <-ticker.C:
				d.tickOnce()
			}
		}
	}()
}

func (d *HotfixDaemon) Stop(reason string) {
	d.once.Do(func() {
		d.abortCount.Add(1)
		close(d.stopCh)
		<-d.doneCh
		d.testWG.Wait()
		d.mu.Lock()
		defer d.mu.Unlock()
		prev := len(d.ctrl.History)
		d.ctrl.Revert(reason)
		d.syncCtrlHistoryLocked(prev)
		d.abortCount.Add(-1)
	})
}

func (d *HotfixDaemon) GetStatus() map[string]any {
	d.snapMu.RLock()
	b := d.latestStatusJSON
	d.snapMu.RUnlock()
	if len(b) == 0 {
		return map[string]any{}
	}
	var out map[string]any
	_ = json.Unmarshal(b, &out)
	return out
}

func (d *HotfixDaemon) GetHistory(limit int) []HistoryPoint {
	if limit < 1 {
		limit = 1
	}
	if limit > 240 {
		limit = 240
	}
	d.snapMu.RLock()
	src := d.historySnap
	start := len(src) - limit
	if start < 0 {
		start = 0
	}
	out := make([]HistoryPoint, len(src)-start)
	copy(out, src[start:])
	d.snapMu.RUnlock()
	return out
}

func (d *HotfixDaemon) GetDiag() map[string]any {
	d.mu.Lock()
	defer d.mu.Unlock()
	dump := d.ctrl.ReadDiagnosticDump()
	dump["timestamp"] = time.Now().Format("2006-01-02 15:04:05")
	dump["mode"] = d.mode
	dump["runtime_kind"] = d.runtimeKind
	dump["isl9238c_id"] = d.icID
	return dump
}

func (d *HotfixDaemon) UpdateConfig(body map[string]any) (map[string]any, error) {
	aborted := false
	if rawEn, ok := body["enabled"]; ok {
		if b, ok2 := rawEn.(bool); ok2 && !b {
			d.abortCount.Add(1)
			aborted = true
		}
	}
	releaseAbort := func() {
		if aborted {
			d.abortCount.Add(-1)
			aborted = false
		}
	}
	d.mu.Lock()
	prevHist := len(d.ctrl.History)

	if rawProf, ok := body["profile"]; ok && rawProf != nil {
		prof := fmt.Sprint(rawProf)
		if pm, exists := FindProfile(prof); exists {
			d.config.Profile = prof
			if _, hasMA := body["target_ma"]; !hasMA {
				d.config.TargetMA = pm.TargetMA
			}
			if _, hasV := body["vindpm_mv"]; !hasV {
				d.config.VindpmMV = pm.VindpmMV
			}
		} else if prof == "custom" {
			d.config.Profile = "custom"
		} else {
			releaseAbort()
			d.mu.Unlock()
			return nil, fmt.Errorf("unknown profile: %s", prof)
		}
	}
	if rawMA, ok := body["target_ma"]; ok && rawMA != nil {
		if v, ok2 := asIntVal(rawMA); ok2 {
			if v < 256 {
				v = 256
			}
			if v > HardMaxMA {
				v = HardMaxMA
			}
			d.config.TargetMA = v
		}
	}
	if rawV, ok := body["vindpm_mv"]; ok && rawV != nil {
		if v, ok2 := asIntVal(rawV); ok2 {
			if v < 4096 {
				v = 4096
			}
			if v > 18432 {
				v = 18432
			}
			d.config.VindpmMV = v
		}
	}
	if rawW, ok := body["acok_wait_s"]; ok && rawW != nil {
		if f, ok2 := asFloatVal(rawW); ok2 {
			if f < 0.5 {
				f = 0.5
			}
			if f > 8.0 {
				f = 8.0
			}
			d.config.ACOKWaitS = f
			d.ctrl.ACOKWait = time.Duration(f * float64(time.Second))
		}
	}
	if rawEn, ok := body["enabled"]; ok && rawEn != nil {
		if b, ok2 := rawEn.(bool); ok2 {
			d.config.Enabled = b
		}
	}

	if pm, exists := FindProfile(d.config.Profile); exists {
		if d.config.TargetMA != pm.TargetMA || d.config.VindpmMV != pm.VindpmMV {
			d.config.Profile = "custom"
		}
	}

	d.saveConfigLocked()
	var applyInfo map[string]any
	if !d.config.Enabled {
		d.userDisabledDuringTest = true
		d.ctrl.TargetMA = d.config.TargetMA
		d.ctrl.VindpmMV = d.config.VindpmMV
		d.ctrl.VindpmRelaxedMV = 0
		d.ctrl.Revert("user_disabled")
		d.recordEvent("info", "用户暂停热补丁，已恢复原厂 EC 状态")
		applyInfo = map[string]any{"applied_now": false, "reverted": true}
	} else {
		d.ctrl.ResetFaults()
		applied, finalMA, ok, _ := d.ctrl.ApplyLiveLimits(d.config.TargetMA, d.config.VindpmMV)
		d.recordEvent("info", fmt.Sprintf("配置更新: 档位=%s 目标=%dmA VINDPM=%dmV", d.config.Profile, d.config.TargetMA, d.config.VindpmMV))
		applyInfo = map[string]any{"applied_now": applied, "final_acl1_ma": finalMA, "ramped_ok": ok}
	}
	d.syncCtrlHistoryLocked(prevHist)
	cfgSnap := d.config
	releaseAbort()
	d.mu.Unlock()

	d.tickOnce()
	return map[string]any{"ok": true, "config": cfgSnap, "apply": applyInfo, "status": d.GetStatus()}, nil
}

func (d *HotfixDaemon) ActionRevert() map[string]any {
	d.abortCount.Add(1)
	d.mu.Lock()
	d.config.Enabled = false
	d.userDisabledDuringTest = true
	d.saveConfigLocked()
	prev := len(d.ctrl.History)
	d.ctrl.Revert("manual_emergency_revert")
	d.syncCtrlHistoryLocked(prev)
	d.recordEvent("warn", "已执行一键安全回滚（GPD0=0 / 512mA）并暂停补丁")
	d.abortCount.Add(-1)
	d.mu.Unlock()

	d.tickOnce()
	return map[string]any{"ok": true, "status": d.GetStatus()}
}

func (d *HotfixDaemon) ActionResetCap() map[string]any {
	d.mu.Lock()
	prev := len(d.ctrl.History)
	d.ctrl.ClearLearnedCap()
	d.syncCtrlHistoryLocked(prev)
	d.recordEvent("info", "已清除掉压上限记忆")
	d.mu.Unlock()

	d.tickOnce()
	return map[string]any{"ok": true, "status": d.GetStatus()}
}

func (d *HotfixDaemon) ActionExportReport() (map[string]any, error) {
	if err := os.MkdirAll(d.reportsDir, 0o755); err != nil {
		return nil, err
	}
	fname := fmt.Sprintf("snapshot-%s.json", time.Now().Format("20060102-150405"))
	out := filepath.Join(d.reportsDir, fname)
	payload := map[string]any{
		"status":  d.GetStatus(),
		"diag":    d.GetDiag(),
		"history": d.GetHistory(240),
	}
	b, err := json.MarshalIndent(payload, "", "  ")
	if err != nil {
		return nil, err
	}
	if err := os.WriteFile(out, b, 0o644); err != nil {
		return nil, err
	}
	d.mu.Lock()
	d.recordEvent("ok", "已导出诊断报告: "+fname)
	d.mu.Unlock()
	return map[string]any{"ok": true, "path": out, "filename": fname}, nil
}

func (d *HotfixDaemon) ActionStartTest(durationS float64) map[string]any {
	if durationS < 4 {
		durationS = 4
	}
	if durationS > 60 {
		durationS = 60
	}
	d.mu.Lock()
	if running, _ := d.testState["running"].(bool); running {
		d.mu.Unlock()
		return map[string]any{"ok": false, "error": "受控测试已在运行中"}
	}
	lastRep := d.testState["last_report"]
	d.testState = map[string]any{
		"running":     true,
		"phase":       "baseline",
		"duration_s":  durationS,
		"started":     time.Now().Format("15:04:05"),
		"progress":    0.0,
		"summary":     nil,
		"last_report": lastRep,
	}
	d.userDisabledDuringTest = false
	snap := copyMap(d.testState)
	d.testWG.Add(1)
	d.mu.Unlock()

	go d.runControlledTest(durationS)
	return map[string]any{"ok": true, "test_state": snap}
}

func (d *HotfixDaemon) sleepOrStop(dur time.Duration) bool {
	t := time.NewTimer(dur)
	defer t.Stop()
	select {
	case <-d.stopCh:
		return false
	case <-t.C:
		return true
	}
}

func (d *HotfixDaemon) runControlledTest(durationS float64) {
	defer d.testWG.Done()
	d.mu.Lock()
	prevEnabled := d.config.Enabled
	d.recordEvent("info", fmt.Sprintf("开始 %.0fs 受控对比测试（基线 → 爬坡 → 自动回滚）", durationS))
	d.ctrl.Revert("test_prepare")
	report := map[string]any{
		"mode":        d.mode,
		"profile":     d.config.Profile,
		"target_ma":   d.config.TargetMA,
		"vindpm_mv":   d.config.VindpmMV,
		"duration_s":  durationS,
		"started":     time.Now().Format("2006-01-02 15:04:05"),
		"diag_before": d.ctrl.ReadDiagnosticDump(),
	}
	d.mu.Unlock()

	baseSamples := make([]ECBattery, 0, 4)
	for i := 0; i < 4; i++ {
		select {
		case <-d.stopCh:
			return
		default:
		}
		d.mu.Lock()
		if mb, ok := d.bus.(*MockECBus); ok {
			mb.TickPhysics(0.5)
		}
		b, _ := ReadECBattery(d.bus)
		baseSamples = append(baseSamples, b)
		d.testState["progress"] = math.Round(15.0*float64(i+1)/4.0) / 100.0
		d.mu.Unlock()
		if !d.sleepOrStop(500 * time.Millisecond) {
			return
		}
	}
	var sumW float64
	var sumMV int
	for _, b := range baseSamples {
		sumW += b.NetW
		sumMV += b.VoltageMV
	}
	baseW := math.Round((sumW/float64(len(baseSamples)))*100.0) / 100.0
	baseMV := sumMV / len(baseSamples)
	report["baseline_samples"] = baseSamples
	report["baseline_avg_w"] = baseW
	report["baseline_avg_mv"] = baseMV

	d.mu.Lock()
	d.testState["phase"] = "ramping"
	stepRes, _ := d.ctrl.Step()
	report["inject_action"] = stepRes.Action
	report["ramp_trace"] = stepRes.RampTrace
	d.mu.Unlock()

	var summary string
	activeSamples := make([]map[string]any, 0, 20)
	if strings.HasPrefix(stepRes.Action, "aborted_") || strings.HasPrefix(stepRes.Action, "idle_") {
		summary = fmt.Sprintf("未注入 (%s)", stepRes.Action)
	} else {
		d.mu.Lock()
		d.testState["phase"] = "holding"
		d.mu.Unlock()
		t0 := time.Now()
		for time.Since(t0).Seconds() < durationS {
			select {
			case <-d.stopCh:
				return
			default:
			}
			elapsed := time.Since(t0).Seconds()
			d.mu.Lock()
			if mb, ok := d.bus.(*MockECBus); ok {
				mb.TickPhysics(0.8)
			}
			sr, _ := d.ctrl.Step()
			eb, _ := ReadECBattery(d.bus)
			chg := d.ctrl.ReadChargerStatus(false)
			activeSamples = append(activeSamples, map[string]any{
				"t":          math.Round(elapsed*100.0) / 100.0,
				"action":     sr.Action,
				"acl1_ma":    chg.ACL1MA,
				"acok":       chg.ACOK,
				"net_w":      eb.NetW,
				"voltage_mv": eb.VoltageMV,
				"rem_mah":    eb.RemMAh,
			})
			prog := 0.2 + 0.75*math.Min(1.0, elapsed/durationS)
			d.testState["progress"] = math.Round(prog*100.0) / 100.0
			stopEarly := strings.HasPrefix(sr.Action, "aborted_") || strings.HasPrefix(sr.Action, "reverted_")
			d.mu.Unlock()
			if stopEarly {
				break
			}
			if !d.sleepOrStop(800 * time.Millisecond) {
				return
			}
		}
		endW := baseW
		peakMV := baseMV
		finalMA := 0
		for _, s := range activeSamples {
			if mv, ok := s["voltage_mv"].(int); ok && mv > peakMV {
				peakMV = mv
			}
		}
		if len(activeSamples) > 0 {
			last := activeSamples[len(activeSamples)-1]
			endW, _ = last["net_w"].(float64)
			finalMA, _ = last["acl1_ma"].(int)
		}
		summary = fmt.Sprintf("ACL1=%dmA · 净功率 %+.1fW → %+.1fW (%+.1fW) · Vbat峰值 %+dmV",
			finalMA, baseW, endW, endW-baseW, peakMV-baseMV)
	}
	report["active_samples"] = activeSamples
	report["summary"] = summary

	d.mu.Lock()
	d.testState["phase"] = "reverting"
	d.ctrl.Revert("controlled_test_done")
	if !d.userDisabledDuringTest {
		d.config.Enabled = prevEnabled
	}
	d.mu.Unlock()

	_ = os.MkdirAll(d.reportsDir, 0o755)
	outPath := filepath.Join(d.reportsDir, fmt.Sprintf("test-%s.json", time.Now().Format("20060102-150405")))
	if b, err := json.MarshalIndent(report, "", "  "); err == nil {
		_ = os.WriteFile(outPath, b, 0o644)
	}

	d.mu.Lock()
	d.testState = map[string]any{
		"running":     false,
		"phase":       "done",
		"progress":    1.0,
		"summary":     summary,
		"last_report": outPath,
		"finished":    time.Now().Format("15:04:05"),
	}
	d.recordEvent("ok", "受控测试完成: "+summary)
	d.mu.Unlock()
}

func (d *HotfixDaemon) SetMockScenario(scenario string) (map[string]any, error) {
	mb, ok := d.bus.(*MockECBus)
	if !ok {
		return nil, fmt.Errorf("仅 mock 模式支持切换模拟场景")
	}
	allowed := map[string]bool{
		"qc_5v": true, "qc_brownout": true, "pps_11v": true,
		"pd_low_20w": true, "pd_100w": true, "barrel": true, "battery": true,
	}
	if !allowed[scenario] {
		return nil, fmt.Errorf("unsupported scenario: %s", scenario)
	}
	d.mu.Lock()
	d.ctrl.unmaskECPDRead()
	d.ctrl.restoreHWVindpm()
	d.ctrl.ActiveInjected = false
	d.ctrl.AppliedACL1MA = 0
	d.ctrl.LearnedCapMA = nil
	d.ctrl.VindpmRelaxedMV = 0
	d.ctrl.VindpmAutoMV = 0
	d.ctrl.VbusFloorMV = 0
	d.ctrl.VindpmHoldVerified = false
	d.ctrl.LastValidPDO = ECPDO{}
	d.ctrl.vindpmActStreak = 0
	d.ctrl.vindpmClearStreak = 0
	d.ctrl.lastVindpmActiveAt = time.Time{}
	d.ctrl.lastVindpmHoldProbeAt = time.Time{}
	d.ctrl.IT8857IntAcks = 0
	d.ctrl.lastSessionWasPPS = false
	d.ctrl.ResetFaults()
	mb.SetScenario(scenario)
	d.recordEvent("info", "[模拟] 切换充电场景 → "+scenario)
	d.mu.Unlock()

	d.tickOnce()
	return map[string]any{"ok": true, "scenario": scenario, "status": d.GetStatus()}, nil
}

func NewHTTPMux(d *HotfixDaemon, shutdownFn func()) *http.ServeMux {
	mux := http.NewServeMux()
	writeJSON := func(w http.ResponseWriter, code int, v any) {
		b, _ := json.Marshal(v)
		w.Header().Set("Content-Type", "application/json; charset=utf-8")
		w.Header().Set("Cache-Control", "no-store")
		w.WriteHeader(code)
		_, _ = w.Write(b)
	}
	readJSON := func(r *http.Request) (map[string]any, error) {
		defer r.Body.Close()
		out := map[string]any{}
		if r.ContentLength == 0 {
			return out, nil
		}
		dec := json.NewDecoder(http.MaxBytesReader(nil, r.Body, 65536))
		if err := dec.Decode(&out); err != nil {
			if err.Error() == "EOF" {
				return out, nil
			}
			return nil, err
		}
		return out, nil
	}

	mux.HandleFunc("/api/health", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, 200, map[string]any{
			"ok":           true,
			"version":      ServiceVersion,
			"mode":         d.mode,
			"runtime_kind": d.runtimeKind,
		})
	})
	mux.HandleFunc("/api/status", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, 200, d.GetStatus())
	})
	mux.HandleFunc("/api/history", func(w http.ResponseWriter, r *http.Request) {
		limit := 180
		if q := r.URL.Query().Get("limit"); q != "" {
			if n, err := strconv.Atoi(q); err == nil {
				limit = n
			}
		}
		writeJSON(w, 200, map[string]any{"samples": d.GetHistory(limit)})
	})
	mux.HandleFunc("/api/diag", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, 200, d.GetDiag())
	})
	mux.HandleFunc("/api/service/info", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, 200, QueryWindowsServiceInfo())
	})
	mux.HandleFunc("/api/service/autostart", func(w http.ResponseWriter, r *http.Request) {
		info := QueryWindowsServiceInfo()
		writeJSON(w, 200, map[string]any{
			"installed": info.Installed,
			"state":     info.State,
			"task_name": info.ServiceName,
			"bin_path":  info.BinPath,
			"kind":      "windows_service",
		})
	})
	mux.HandleFunc("/api/config", func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodPost {
			writeJSON(w, 405, map[string]any{"ok": false, "error": "method_not_allowed"})
			return
		}
		body, err := readJSON(r)
		if err != nil {
			writeJSON(w, 400, map[string]any{"ok": false, "error": err.Error()})
			return
		}
		res, err := d.UpdateConfig(body)
		if err != nil {
			writeJSON(w, 400, map[string]any{"ok": false, "error": err.Error()})
			return
		}
		writeJSON(w, 200, res)
	})
	mux.HandleFunc("/api/action/revert", func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodPost {
			writeJSON(w, 405, map[string]any{"ok": false, "error": "method_not_allowed"})
			return
		}
		writeJSON(w, 200, d.ActionRevert())
	})
	mux.HandleFunc("/api/action/reset-cap", func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodPost {
			writeJSON(w, 405, map[string]any{"ok": false, "error": "method_not_allowed"})
			return
		}
		writeJSON(w, 200, d.ActionResetCap())
	})
	mux.HandleFunc("/api/action/export", func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodPost {
			writeJSON(w, 405, map[string]any{"ok": false, "error": "method_not_allowed"})
			return
		}
		res, err := d.ActionExportReport()
		if err != nil {
			writeJSON(w, 500, map[string]any{"ok": false, "error": err.Error()})
			return
		}
		writeJSON(w, 200, res)
	})
	mux.HandleFunc("/api/action/test", func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodPost {
			writeJSON(w, 405, map[string]any{"ok": false, "error": "method_not_allowed"})
			return
		}
		body, _ := readJSON(r)
		dur := 15.0
		if f, ok := asFloatVal(body["duration_s"]); ok {
			dur = f
		}
		writeJSON(w, 200, d.ActionStartTest(dur))
	})
	mux.HandleFunc("/api/mock/scenario", func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodPost {
			writeJSON(w, 405, map[string]any{"ok": false, "error": "method_not_allowed"})
			return
		}
		body, err := readJSON(r)
		if err != nil {
			writeJSON(w, 400, map[string]any{"ok": false, "error": err.Error()})
			return
		}
		sc := "qc_5v"
		if s, ok := body["scenario"].(string); ok && s != "" {
			sc = s
		}
		res, err := d.SetMockScenario(sc)
		if err != nil {
			writeJSON(w, 400, map[string]any{"ok": false, "error": err.Error()})
			return
		}
		writeJSON(w, 200, res)
	})
	mux.HandleFunc("/api/action/shutdown", func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodPost {
			writeJSON(w, 405, map[string]any{"ok": false, "error": "method_not_allowed"})
			return
		}
		writeJSON(w, 200, map[string]any{"ok": true, "message": "reverting_and_stopping"})
		if shutdownFn != nil {
			go shutdownFn()
		}
	})
	return mux
}

func asIntVal(v any) (int, bool) {
	switch x := v.(type) {
	case float64:
		return int(math.Round(x)), true
	case int:
		return x, true
	case json.Number:
		n, err := x.Int64()
		return int(n), err == nil
	default:
		return 0, false
	}
}

func asFloatVal(v any) (float64, bool) {
	switch x := v.(type) {
	case float64:
		return x, true
	case int:
		return float64(x), true
	case json.Number:
		f, err := x.Float64()
		return f, err == nil
	default:
		return 0, false
	}
}
