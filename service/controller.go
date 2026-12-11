package main

import (
	"fmt"
	"math"
	"time"
)

const (
	ServiceVersion = "2.1.3"

	SMBus4HostA  uint16 = 0x1CA0
	SMBus4HoCtl  uint16 = 0x1CA1
	SMBus4HoCmd  uint16 = 0x1CA2
	SMBus4Trasla uint16 = 0x1CA3
	SMBus4D0Reg  uint16 = 0x1CA4
	SMBus4D1Reg  uint16 = 0x1CA6

	ECSMBus4PauseAddr    uint16 = 0x030E
	ECSMBus4PauseBit     uint8  = 0x02
	ECPDRefreshTimerAddr uint16 = 0x03A3
	ECPDRefreshTicks     uint8  = 0x0A
	ECPDDevFlagsAddr     uint16 = 0x0308
	ECIT8857PresentBit   uint8  = 0x08

	ISL9238Addr8 uint8 = 0x12
	IT8857Addr8  uint8 = 0x98

	IT8857RegVendorWCInt uint8 = 0xBC // Write-Clear interrupt register (Linux ucsi_itepd / ec-code-318 @ 0x1bc84)
	IT8857RegVendorInt   uint8 = 0xBD // Vendor interrupt status (bit 0 = VDM/PD event, bit 1 = UCSI event)
	IT8857AlertVDMBit    uint8 = 0x01
	IT8857WCClearVDM     uint8 = 0xFD // Exact EC value: clears vendor PD bit while preserving UCSI bit 1

	ISLRegChgCur    uint8 = 0x14
	ISLRegMaxVsys   uint8 = 0x15
	ISLRegControl0  uint8 = 0x39
	ISLRegInfo1     uint8 = 0x3A
	ISLRegACL2      uint8 = 0x3B
	ISLRegACL1      uint8 = 0x3F
	ISLRegACProchot uint8 = 0x47
	ISLRegVINDPM    uint8 = 0x4B
	ISLRegInfo2     uint8 = 0x4D
	ISLRegMfrID     uint8 = 0xFE
	ISLRegDevID     uint8 = 0xFF

	ISLMfrIDExpected     uint16 = 0x0049
	ISLDevIDExpected     uint16 = 0x000C
	ISLInfo1VindpmActBit uint16 = 1 << 13 // Information1 (0x3A) bit 13: 1=HW VINDPM loop actively clamping VBUS
	ISLInfo2ACOKBit      uint16 = 1 << 14
	ISLC0DisableVregBit  uint16 = 1 << 2 // Control0 (0x39) bit 2: 0=enable HW VINDPM, 1=disable

	HardMaxMA      = 4500
	SoftStartWatts = 15
	SoftStartMV    = 5000
	SoftStartMA    = 1500

	DefaultCapForgetAfter      = 30 * time.Second
	DefaultFaultWindow         = 120 * time.Second
	DefaultFaultTripCount      = 3
	DefaultHardFaultMax        = 6
	DefaultFaultCooldown       = 3 * time.Second
	DefaultOCPHiccupMaxGap     = 15 * time.Second
	DefaultVindpmProbeDelay    = 120 * time.Millisecond
	DefaultVindpmProbeCooldown = 60 * time.Second
	DefaultVindpmHysteresis    = 8 * time.Second
	FaultFloorMA               = 768
	PPSRelaxedVindpmMV         = 7500

	ECPDOBufAddr uint16 = 0x0A90
)

var SignatureExpected = map[uint16]uint8{
	0x105A: 0x0F,
	0x105B: 0x30,
	0x105C: 0xB0,
	0x105D: 0x04,
	0x105E: 0x04,
	0x1076: 0x50,
	0x1077: 0xE0,
	0x1078: 0x04,
	0x1079: 0x04,
}

var ISLDiagRegs = []uint8{
	0x14, 0x15, 0x37, 0x38, 0x39, 0x3A, 0x3B, 0x3C,
	0x3D, 0x3E, 0x3F, 0x47, 0x48, 0x4B, 0x4C, 0x4D, 0x4E,
}

type ProfileMeta struct {
	ID        string  `json:"id"`
	Title     string  `json:"title"`
	Subtitle  string  `json:"subtitle"`
	NominalV  float64 `json:"nominal_v"`
	TargetMA  int     `json:"target_ma"`
	VindpmMV  int     `json:"vindpm_mv"`
	EstW      float64 `json:"est_w"`
}

var ProfileList = []ProfileMeta{
	{ID: "5v", Title: "5V 通用", Subtitle: "安全默认 · 普通 A→C / 未知 QC 头", NominalV: 5.0, TargetMA: 1800, VindpmMV: 4440, EstW: 9.0},
	{ID: "5v-3a", Title: "5V 3A 满载", Subtitle: "优质 QC / 5V 3A 头 · 已实机验证", NominalV: 5.0, TargetMA: 2800, VindpmMV: 4440, EstW: 14.0},
	{ID: "9v", Title: "9V 诱骗", Subtitle: "外置 QC 9V 诱骗线 / 低功率 9V", NominalV: 9.0, TargetMA: 2000, VindpmMV: 8190, EstW: 18.0},
	{ID: "12v", Title: "12V 诱骗", Subtitle: "外置 QC 12V 诱骗线 / 12V 输入", NominalV: 12.0, TargetMA: 2000, VindpmMV: 10920, EstW: 24.0},
	{ID: "pps-20w", Title: "PPS 20W 稳态", Subtitle: "20W / 限功率 4.5A PPS 头 · 稳压满载 ~22W", NominalV: 11.0, TargetMA: 2048, VindpmMV: 9200, EstW: 22.5},
	{ID: "pps-11v", Title: "PPS 11V 高功", Subtitle: "33W+ 实标 PPS 头 · 开硬件 VINDPM", NominalV: 11.0, TargetMA: 3800, VindpmMV: 8500, EstW: 41.8},
}

func FindProfile(id string) (ProfileMeta, bool) {
	for _, p := range ProfileList {
		if p.ID == id {
			return p, true
		}
	}
	return ProfileMeta{}, false
}

type ECBus interface {
	Read8(addr uint16) (uint8, error)
	Write8(addr uint16, val uint8) error
	SMBus4ReadWord(addr8, reg uint8) (uint16, uint8, bool, error)
	SMBus4WriteWord(addr8, reg uint8, val uint16) (uint8, bool, error)
	SMBus4ReadByte(addr8, reg uint8) (uint8, uint8, bool, error)
	SMBus4WriteByte(addr8, reg, val uint8) (uint8, bool, error)
	Close() error
}

func EncodeACL1MA(ma int) uint16 {
	if ma < 256 {
		ma = 256
	}
	if ma > HardMaxMA {
		ma = HardMaxMA
	}
	return uint16(ma) & 0x1FFC
}

func EncodeVindpmMV(mv int) uint16 {
	steps := int(math.Round(float64(mv) / 341.33))
	if steps < 12 {
		steps = 12
	}
	if steps > 54 {
		steps = 54
	}
	return uint16(steps&0x3F) << 8
}

// ECPDO is the active 4-byte USB PD PDO cached by stock EC pd_read_entry
// (0x1BD68) from IT8857 command 0xCC into XRAM[0x0A90..0x0A93] (big-endian).
type ECPDO struct {
	Valid  bool   `json:"valid"`
	Raw    uint32 `json:"raw"`
	RawHex string `json:"raw_hex"`
	Type   string `json:"type"` // "fixed", "battery", "variable", "pps_apdo", "none"
	MinMV  int    `json:"min_mv"`
	MaxMV  int    `json:"max_mv"`
	MaxMA  int    `json:"max_ma"`
	MaxW   int    `json:"max_w"`
}

func DecodeECPDO(b0, b1, b2, b3 uint8, pdSinkActive bool) ECPDO {
	raw := (uint32(b0) << 24) | (uint32(b1) << 16) | (uint32(b2) << 8) | uint32(b3)
	out := ECPDO{
		Raw:    raw,
		RawHex: fmt.Sprintf("0x%08x", raw),
		Type:   "none",
	}
	if !pdSinkActive || raw == 0 || raw == 0xFFFFFFFF {
		return out
	}
	switch (raw >> 30) & 0x03 {
	case 0: // Fixed Supply PDO
		vMV := int((raw>>10)&0x3FF) * 50
		iMA := int(raw&0x3FF) * 10
		if vMV >= 4500 && vMV <= 21000 && iMA >= 500 && iMA <= 5000 {
			out.Valid = true
			out.Type = "fixed"
			out.MinMV = vMV
			out.MaxMV = vMV
			out.MaxMA = iMA
			out.MaxW = (vMV * iMA) / 1000000
		}
	case 1: // Battery Supply PDO
		vMaxMV := int((raw>>20)&0x3FF) * 50
		vMinMV := int((raw>>10)&0x3FF) * 50
		pMW := int(raw&0x3FF) * 250
		if vMinMV >= 3000 && vMaxMV >= 4500 && vMinMV <= vMaxMV && vMaxMV <= 21000 && pMW >= 2500 && pMW <= 100000 {
			iMA := (pMW * 1000) / vMaxMV
			if iMA >= 500 && iMA <= 5000 {
				out.Valid = true
				out.Type = "battery"
				out.MinMV = vMinMV
				out.MaxMV = vMaxMV
				out.MaxMA = iMA
				out.MaxW = pMW / 1000
			}
		}
	case 2: // Variable Supply PDO
		vMaxMV := int((raw>>20)&0x3FF) * 50
		vMinMV := int((raw>>10)&0x3FF) * 50
		iMA := int(raw&0x3FF) * 10
		if vMinMV >= 3000 && vMinMV <= vMaxMV && vMaxMV <= 21000 && iMA >= 500 && iMA <= 5000 {
			out.Valid = true
			out.Type = "variable"
			out.MinMV = vMinMV
			out.MaxMV = vMaxMV
			out.MaxMA = iMA
			out.MaxW = (vMaxMV * iMA) / 1000000
		}
	case 3: // Augmented PDO (SPR PPS = subtype 00b; USB PD 3.0 Table 6-13)
		subtype := (raw >> 28) & 0x03
		// Bits 26:25, 16, 7 are reserved (0); bit 27 is PPS Power Limited.
		if subtype == 0 && (raw&0x06010080) == 0 {
			vMaxMV := int((raw>>17)&0xFF) * 100
			vMinMV := int((raw>>8)&0xFF) * 100
			iMA := int(raw&0x7F) * 50
			if vMinMV >= 3000 && vMinMV <= vMaxMV && vMaxMV <= 21000 && iMA >= 500 && iMA <= 5000 {
				out.Valid = true
				out.Type = "pps_apdo"
				out.MinMV = vMinMV
				out.MaxMV = vMaxMV
				out.MaxMA = iMA
				out.MaxW = (vMaxMV * iMA) / 1000000
			}
		}
	}
	return out
}

// ClampLimitsToPDO ensures we never request above 90% of the active PD PDO's
// advertised current limit, and never place VINDPM above PDO max_mv - 1000 mV.
// When activeInjected is true, st.ActMV/st.ActMA reflect our own 5V/1500mA soft-start
// injection (0x05C0..0x05C3), so only the raw EC PDO (0x0A90..0x0A93) is consulted.
func ClampLimitsToPDO(st ECState, activeInjected bool, goalMA, vindpmMV int) (int, int, string) {
	note := ""
	if st.PDO.Valid && st.PDO.MaxMA >= 500 {
		safeMA := int(float64(st.PDO.MaxMA)*0.90) &^ 3
		if safeMA < 512 {
			safeMA = 512
		}
		if safeMA > HardMaxMA {
			safeMA = HardMaxMA
		}
		if safeMA < goalMA {
			note = fmt.Sprintf("pdo_cap:%d->%dmA(%s:%d-%dmV/%dmA)", goalMA, safeMA, st.PDO.Type, st.PDO.MinMV, st.PDO.MaxMV, st.PDO.MaxMA)
			goalMA = safeMA
		}
		if st.PDO.MaxMV >= 5000 {
			maxV := st.PDO.MaxMV - 1000
			if maxV < 4440 {
				maxV = 4440
			}
			if vindpmMV > maxV {
				vindpmMV = maxV
			}
		}
	} else if !activeInjected && st.ActMA >= 1000 && st.State05B7 == 2 && st.ActW > 0 {
		safeMA := int(float64(st.ActMA)*0.90) &^ 3
		if safeMA < 512 {
			safeMA = 512
		}
		if safeMA < goalMA {
			note = fmt.Sprintf("contract_cap:%d->%dmA(%dmV/%dmA)", goalMA, safeMA, st.ActMV, st.ActMA)
			goalMA = safeMA
		}
		if st.ActMV >= 5000 {
			maxV := st.ActMV - 1000
			if maxV < 4440 {
				maxV = 4440
			}
			if vindpmMV > maxV {
				vindpmMV = maxV
			}
		}
	}
	return goalMA, vindpmMV, note
}

type ECState struct {
	SigOK         bool  `json:"sig_ok"`
	SpCtrl1       uint8 `json:"spctrl1"`
	GPD0          bool  `json:"gpd0"`
	PDINActive    bool  `json:"pdin_active"`
	PDIntHigh     bool  `json:"pd_int_high"`
	IT8857Present bool  `json:"it8857_present"`
	BarrelAC      bool  `json:"barrel_ac"`
	ChgDisabled   bool  `json:"chg_disabled"`
	SMBus4Paused  bool  `json:"smbus4_paused"`
	PortB         uint8 `json:"port_b"`
	State05B7     uint8 `json:"state_05b7"`
	NegW          uint8 `json:"neg_w"`
	ActW          uint8 `json:"act_w"`
	ActMV         int   `json:"act_mv"`
	ActMA         int   `json:"act_ma"`
	Flags03B7     uint8 `json:"flags_03b7"`
	PDO           ECPDO `json:"pdo"`
}

func (s ECState) PortBSinkConnected() bool {
	return (s.PortB & 0x88) == 0x80
}

func (s ECState) HardwareSafeToPatch() bool {
	return s.SigOK &&
		(s.SpCtrl1&0x03) == 0x03 &&
		s.IT8857Present &&
		!s.BarrelAC &&
		!s.ChgDisabled &&
		s.PDINActive &&
		s.PortBSinkConnected()
}

func ReadECState(bus ECBus) (ECState, error) {
	sigOK := true
	for addr, exp := range SignatureExpected {
		v, err := bus.Read8(addr)
		if err != nil {
			return ECState{}, err
		}
		if v != exp {
			sigOK = false
		}
	}
	r := func(addr uint16) (uint8, error) { return bus.Read8(addr) }
	spctrl1, err := r(0x200D)
	if err != nil {
		return ECState{}, err
	}
	gpd, err := r(0x1604)
	if err != nil {
		return ECState{}, err
	}
	gpe, err := r(0x1605)
	if err != nil {
		return ECState{}, err
	}
	gpj, err := r(0x160A)
	if err != nil {
		return ECState{}, err
	}
	r0308, err := r(0x0308)
	if err != nil {
		return ECState{}, err
	}
	r030e, _ := r(ECSMBus4PauseAddr)
	r03b7, err := r(0x03B7)
	if err != nil {
		return ECState{}, err
	}
	r03bd, err := r(0x03BD)
	if err != nil {
		return ECState{}, err
	}
	r0754, err := r(0x0754)
	if err != nil {
		return ECState{}, err
	}
	r0794, err := r(0x0794)
	if err != nil {
		return ECState{}, err
	}
	r05b1, _ := r(0x05B1)
	r05b2, _ := r(0x05B2)
	r05b3, _ := r(0x05B3)
	r05b4, _ := r(0x05B4)
	r05b5, _ := r(0x05B5)
	r05b7, _ := r(0x05B7)
	r05bf, _ := r(0x05BF)
	p0, _ := r(ECPDOBufAddr)
	p1, _ := r(ECPDOBufAddr + 1)
	p2, _ := r(ECPDOBufAddr + 2)
	p3, _ := r(ECPDOBufAddr + 3)
	pdSinkActive := (r0794 & 0xC8) == 0xC0

	return ECState{
		SigOK:         sigOK,
		SpCtrl1:       spctrl1,
		GPD0:          (gpd & 0x01) != 0,
		PDINActive:    (gpe & 0x20) == 0,
		PDIntHigh:     (gpj & 0x02) != 0,
		IT8857Present: (r0308 & 0x08) != 0,
		BarrelAC:      (r03bd & 0x01) != 0,
		ChgDisabled:   (r0754 & 0x40) != 0,
		SMBus4Paused:  (r030e & ECSMBus4PauseBit) != 0,
		PortB:         r0794,
		State05B7:     r05b7,
		NegW:          r05bf,
		ActW:          r05b1,
		ActMV:         (int(r05b2) << 8) | int(r05b3),
		ActMA:         (int(r05b4) << 8) | int(r05b5),
		Flags03B7:     r03b7,
		PDO:           DecodeECPDO(p0, p1, p2, p3, pdSinkActive),
	}, nil
}

type ECBattery struct {
	ACINFlag  bool    `json:"acin_flag"`
	CurrentMA int     `json:"current_ma"`
	RemMAh    int     `json:"rem_mah"`
	VoltageMV int     `json:"voltage_mv"`
	NetW      float64 `json:"net_w"`
	FullMAh   *int    `json:"full_mah"`
	DesignMAh *int    `json:"design_mah"`
	Percent   *int    `json:"percent"`
	OSAC      *bool   `json:"os_ac_online"`
}

func readU16LEStable(bus ECBus, addrLo uint16) (uint16, error) {
	lo, err := bus.Read8(addrLo)
	if err != nil {
		return 0, err
	}
	hi, err := bus.Read8(addrLo + 1)
	if err != nil {
		return 0, err
	}
	lo2, err := bus.Read8(addrLo)
	if err != nil {
		return 0, err
	}
	hi2, err := bus.Read8(addrLo + 1)
	if err != nil {
		return 0, err
	}
	if hi != hi2 {
		lo, hi = lo2, hi2
	}
	return (uint16(hi) << 8) | uint16(lo), nil
}

func ReadECBattery(bus ECBus) (ECBattery, error) {
	r344, err := bus.Read8(0x0344)
	if err != nil {
		return ECBattery{}, err
	}
	rawCur, err := readU16LEStable(bus, 0x0346)
	if err != nil {
		return ECBattery{}, err
	}
	curMA := int(int16(rawCur))
	rem, err := readU16LEStable(bus, 0x0348)
	if err != nil {
		return ECBattery{}, err
	}
	volt, err := readU16LEStable(bus, 0x034A)
	if err != nil {
		return ECBattery{}, err
	}
	netW := math.Round(float64(curMA)*float64(volt)/10000.0) / 100.0
	return ECBattery{
		ACINFlag:  (r344 & 0x01) != 0,
		CurrentMA: curMA,
		RemMAh:    int(rem),
		VoltageMV: int(volt),
		NetW:      netW,
	}, nil
}

type ChargerStatus struct {
	Info1         string `json:"info1"`
	Info2         string `json:"info2"`
	ACOK          bool   `json:"acok"`
	StateBits     int    `json:"state_bits"`
	StateLabel    string `json:"state_label"`
	ACL1MA        int    `json:"acl1_ma"`
	ACL2MA        *int   `json:"acl2_ma"`
	ChgCurMA      int    `json:"chg_cur_ma"`
	MaxVsysMV     *int   `json:"max_vsys_mv"`
	ACProchotMA   *int   `json:"acprochot_ma"`
	Vindpm         string `json:"vindpm"`
	VindpmMVApprox int    `json:"vindpm_mv_approx"`
	VindpmActive   bool   `json:"vindpm_active"`
	Control0       string `json:"control0"`
	HWVindpmActive bool   `json:"hw_vindpm_active"`
}

func DecodeICStateLabel(stateBits int, acok bool) string {
	if !acok || stateBits == 0 {
		return "待机 / 纯电池"
	}
	switch stateBits {
	case 1:
		return "Boost 升压"
	case 2:
		return "Buck 降压充电"
	case 3:
		return "直通供 VSYS"
	case 4:
		return "Buck-Boost"
	case 5:
		return "OTG 反向"
	default:
		return fmt.Sprintf("模式 %d", stateBits)
	}
}

type HotfixController struct {
	Bus             ECBus
	TargetMA        int
	VindpmMV        int
	RampStepMA      int
	RampDelay       time.Duration
	ACOKWait        time.Duration
	ACOKPoll        time.Duration
	CapForgetAfter  time.Duration
	OCPHiccupMaxGap time.Duration
	FaultWindow     time.Duration
	FaultTripCount      int
	HardFaultMax        int
	FaultCooldown       time.Duration
	VindpmProbeDelay    time.Duration
	VindpmProbeCooldown time.Duration
	SleepFn             func(time.Duration)
	NowFn               func() time.Time
	AbortFn             func() bool
	ActiveInjected      bool
	PDReadMasked        bool
	HWVindpmEnabled     bool
	AppliedACL1MA       int
	LearnedCapMA        *int
	VindpmRelaxedMV     int
	VindpmAutoMV        int
	VbusFloorMV         int
	VindpmHoldVerified  bool
	LastValidPDO        ECPDO
	IT8857IntAcks       int
	Tripped             bool
	TripReason          string
	TripFaultCount      int
	History             []string

	trippedFromInjected   bool
	lastSessionWasPPS     bool
	lastVindpmMV          int
	vindpmActStreak       int
	vindpmClearStreak     int
	lastVindpmActiveAt    time.Time
	lastVindpmHoldProbeAt time.Time
	it8857NackCount       int
	unpluggedSince      time.Time
	hasUnplugged        bool
	pendingDropAt       time.Time
	pendingDropMA       int
	hasPendingDrop      bool
	lastFaultAt         time.Time
	cooldownUntil       time.Time
	faultTimes          []time.Time
}

func NewHotfixController(bus ECBus, targetMA, vindpmMV int) *HotfixController {
	return &HotfixController{
		Bus:             bus,
		TargetMA:        targetMA,
		VindpmMV:        vindpmMV,
		RampStepMA:      256,
		RampDelay:       300 * time.Millisecond,
		ACOKWait:        3 * time.Second,
		ACOKPoll:        250 * time.Millisecond,
		CapForgetAfter:  DefaultCapForgetAfter,
		OCPHiccupMaxGap: DefaultOCPHiccupMaxGap,
		FaultWindow:     DefaultFaultWindow,
		FaultTripCount:      DefaultFaultTripCount,
		HardFaultMax:        DefaultHardFaultMax,
		FaultCooldown:       DefaultFaultCooldown,
		VindpmProbeDelay:    DefaultVindpmProbeDelay,
		VindpmProbeCooldown: DefaultVindpmProbeCooldown,
		SleepFn:             time.Sleep,
		NowFn:               time.Now,
	}
}

func (c *HotfixController) now() time.Time {
	if c.NowFn != nil {
		return c.NowFn()
	}
	return time.Now()
}

func (c *HotfixController) aborted() bool {
	return c.AbortFn != nil && c.AbortFn()
}

func (c *HotfixController) capForgetAfter() time.Duration {
	if c.CapForgetAfter > 0 {
		return c.CapForgetAfter
	}
	return DefaultCapForgetAfter
}

func (c *HotfixController) ocpHiccupMaxGap() time.Duration {
	if c.OCPHiccupMaxGap > 0 {
		return c.OCPHiccupMaxGap
	}
	return DefaultOCPHiccupMaxGap
}

func (c *HotfixController) faultWindow() time.Duration {
	if c.FaultWindow > 0 {
		return c.FaultWindow
	}
	return DefaultFaultWindow
}

func (c *HotfixController) faultTripCount() int {
	if c.FaultTripCount > 0 {
		return c.FaultTripCount
	}
	return DefaultFaultTripCount
}

func (c *HotfixController) hardFaultMax() int {
	if c.HardFaultMax > 0 {
		return c.HardFaultMax
	}
	return DefaultHardFaultMax
}

func (c *HotfixController) faultCooldown() time.Duration {
	if c.FaultCooldown > 0 {
		return c.FaultCooldown
	}
	return DefaultFaultCooldown
}

func (c *HotfixController) vindpmProbeDelay() time.Duration {
	if c.VindpmProbeDelay > 0 {
		return c.VindpmProbeDelay
	}
	return DefaultVindpmProbeDelay
}

func (c *HotfixController) vindpmProbeCooldown() time.Duration {
	if c.VindpmProbeCooldown > 0 {
		return c.VindpmProbeCooldown
	}
	return DefaultVindpmProbeCooldown
}

// VindpmEngaged returns true while ISL9238C bit 13 is active or within the
// 8-second release hysteresis window, preventing rapid 7.5V <-> 11V UI/telemetry
// oscillation when VBUS hovers right on the hardware comparator edge.
func (c *HotfixController) VindpmEngaged(liveActive bool) bool {
	if liveActive {
		return true
	}
	return !c.lastVindpmActiveAt.IsZero() && c.now().Sub(c.lastVindpmActiveAt) < DefaultVindpmHysteresis
}

// computeBrownoutCap computes a conservative multiplicative backoff (75% of
// lastGood, at least -384 mA, rounded down to 64 mA) so a 20W charger tripping
// OCP at 2816 mA jumps straight to ~1920 mA instead of burning 4 linear steps.
func computeBrownoutCap(lastGood, step int) int {
	if step < 64 {
		step = 256
	}
	pctCap := int(float64(lastGood)*0.75) &^ 63
	minDrop := step
	if minDrop < 384 {
		minDrop = 384
	}
	linCap := lastGood - minDrop
	capMA := pctCap
	if linCap < capMA {
		capMA = linCap
	}
	if capMA < 512 {
		capMA = 512
	}
	return int(EncodeACL1MA(capMA))
}

// computeOverloadCap computes an 80% multiplicative step-down (at least -256 mA,
// rounded down to 64 mA) after a delayed OPP/thermal disconnect or ACOK loss.
func computeOverloadCap(appliedMA, step int) int {
	if step < 64 {
		step = 256
	}
	pctCap := int(float64(appliedMA)*0.80) &^ 63
	linCap := appliedMA - step
	capMA := pctCap
	if linCap < capMA {
		capMA = linCap
	}
	if capMA < 512 {
		capMA = 512
	}
	return int(EncodeACL1MA(capMA))
}

// latchCap lowers LearnedCapMA and reports whether it strictly decreased to an
// untested level above FaultFloorMA (meaning we can still converge safely).
func (c *HotfixController) latchCap(capMA int) bool {
	if capMA < 512 {
		capMA = 512
	}
	capMA = int(EncodeACL1MA(capMA))
	prev := HardMaxMA + 1
	if c.LearnedCapMA != nil {
		prev = *c.LearnedCapMA
	}
	if c.LearnedCapMA == nil || capMA < *c.LearnedCapMA {
		v := capMA
		c.LearnedCapMA = &v
	}
	return capMA < prev && capMA > FaultFloorMA
}

func (c *HotfixController) pruneFaults(now time.Time) {
	win := c.faultWindow()
	kept := c.faultTimes[:0]
	for _, ts := range c.faultTimes {
		if now.Sub(ts) < win {
			kept = append(kept, ts)
		}
	}
	c.faultTimes = kept
}

func (c *HotfixController) FaultCountRecent() int {
	c.pruneFaults(c.now())
	return len(c.faultTimes)
}

func (c *HotfixController) CooldownRemainingS() float64 {
	if c.cooldownUntil.IsZero() {
		return 0
	}
	rem := c.cooldownUntil.Sub(c.now()).Seconds()
	if rem <= 0 {
		return 0
	}
	return math.Round(rem*10.0) / 10.0
}

// recordFault implements ChromeOS-inspired convergence: do not permanently give
// up at 3 faults if we just stepped LearnedCapMA down to an untested current
// above FaultFloorMA; trip only at floor/no_acok (>=3) or hard ceiling (>=6).
func (c *HotfixController) recordFault(reason string, canStepLower, fromInjected bool) {
	now := c.now()
	c.pruneFaults(now)
	c.faultTimes = append(c.faultTimes, now)
	c.lastFaultAt = now
	limit := c.faultTripCount()
	if canStepLower {
		limit = c.hardFaultMax()
		if limit < c.faultTripCount() {
			limit = c.faultTripCount()
		}
	}
	if len(c.faultTimes) >= limit {
		c.Tripped = true
		c.TripReason = reason
		c.TripFaultCount = len(c.faultTimes)
		c.trippedFromInjected = fromInjected
		c.cooldownUntil = time.Time{}
		c.History = append(c.History, fmt.Sprintf("fault_tripped:%dx_in_%ds(%s)", len(c.faultTimes), int(c.faultWindow().Seconds()), reason))
		return
	}
	mult := len(c.faultTimes)
	if mult > 2 {
		mult = 2
	}
	cd := c.faultCooldown() * time.Duration(mult)
	c.cooldownUntil = now.Add(cd)
}

func (c *HotfixController) ResetFaults() {
	c.faultTimes = nil
	c.Tripped = false
	c.TripReason = ""
	c.TripFaultCount = 0
	c.trippedFromInjected = false
	c.cooldownUntil = time.Time{}
	c.lastFaultAt = time.Time{}
	c.hasPendingDrop = false
	c.it8857NackCount = 0
}

func (c *HotfixController) sleep(d time.Duration) {
	if c.SleepFn != nil {
		c.SleepFn(d)
	} else {
		time.Sleep(d)
	}
}

// RecoverStaleSMBus4Lock clears a leaked EC SMBus4 quiesce bit (XRAM[0x030E] bit 1)
// while preserving all other bits, and sets XRAM[0x03A3]=0x0A (matching stock
// FA507NV.318 OEM resume command 0x76 @ 0x1BA1A) so EC runs pd_read_entry(1).
func RecoverStaleSMBus4Lock(bus ECBus) (bool, uint8, error) {
	cur, err := bus.Read8(ECSMBus4PauseAddr)
	if err != nil {
		return false, 0, err
	}
	if (cur & ECSMBus4PauseBit) == 0 {
		return false, cur, nil
	}
	if err := bus.Write8(ECSMBus4PauseAddr, cur&^ECSMBus4PauseBit); err != nil {
		return false, cur, err
	}
	_ = bus.Write8(ECPDRefreshTimerAddr, ECPDRefreshTicks)
	return true, cur, nil
}

func (c *HotfixController) VerifyChargerIC() (bool, uint16, uint16, error) {
	mfr, _, ok1, err := c.Bus.SMBus4ReadWord(ISL9238Addr8, ISLRegMfrID)
	if err != nil {
		return false, 0, 0, err
	}
	dev, _, ok2, err := c.Bus.SMBus4ReadWord(ISL9238Addr8, ISLRegDevID)
	if err != nil {
		return false, mfr, 0, err
	}
	return ok1 && ok2 && mfr == ISLMfrIDExpected && dev == ISLDevIDExpected, mfr, dev, nil
}

func (c *HotfixController) ReadChargerStatus(extra bool) ChargerStatus {
	info1, _, ok1, _ := c.Bus.SMBus4ReadWord(ISL9238Addr8, ISLRegInfo1)
	info2, _, ok2, _ := c.Bus.SMBus4ReadWord(ISL9238Addr8, ISLRegInfo2)
	acl1, _, okAcl, _ := c.Bus.SMBus4ReadWord(ISL9238Addr8, ISLRegACL1)
	chg, _, okChg, _ := c.Bus.SMBus4ReadWord(ISL9238Addr8, ISLRegChgCur)
	vindpm, _, okVin, _ := c.Bus.SMBus4ReadWord(ISL9238Addr8, ISLRegVINDPM)

	acok := ok2 && (info2&ISLInfo2ACOKBit) != 0
	stBits := -1
	if ok2 {
		stBits = int((info2 >> 5) & 0x7)
	}
	res := ChargerStatus{
		Info1:          "—",
		Info2:          "—",
		ACOK:           acok,
		StateBits:      stBits,
		StateLabel:     DecodeICStateLabel(stBits, acok),
		Vindpm:         "—",
		VindpmMVApprox: 4096,
	}
	if ok1 {
		res.Info1 = fmt.Sprintf("0x%04x", info1)
		res.VindpmActive = (info1 & ISLInfo1VindpmActBit) != 0
	}
	if ok2 {
		res.Info2 = fmt.Sprintf("0x%04x", info2)
	}
	if okAcl {
		res.ACL1MA = int(acl1 & 0x1FFC)
	}
	if okChg {
		res.ChgCurMA = int(chg & 0x1FFC)
	}
	if okVin {
		res.Vindpm = fmt.Sprintf("0x%04x", vindpm)
		res.VindpmMVApprox = int(math.Round(float64((vindpm>>8)&0x3F) * 341.33))
	}
	if extra {
		if c0, _, ok, _ := c.Bus.SMBus4ReadWord(ISL9238Addr8, ISLRegControl0); ok {
			res.Control0 = fmt.Sprintf("0x%04x", c0)
			res.HWVindpmActive = (c0 & ISLC0DisableVregBit) == 0
		}
		if mv, _, ok, _ := c.Bus.SMBus4ReadWord(ISL9238Addr8, ISLRegMaxVsys); ok {
			v := int(mv & 0x7FF8)
			res.MaxVsysMV = &v
		}
		if ap, _, ok, _ := c.Bus.SMBus4ReadWord(ISL9238Addr8, ISLRegACProchot); ok {
			v := int(ap & 0x1FFC)
			res.ACProchotMA = &v
		}
		if a2, _, ok, _ := c.Bus.SMBus4ReadWord(ISL9238Addr8, ISLRegACL2); ok {
			v := int(a2 & 0x1FFC)
			res.ACL2MA = &v
		}
	}
	return res
}

func (c *HotfixController) safeToOperate(st ECState) bool {
	return st.SigOK &&
		(st.SpCtrl1&0x03) == 0x03 &&
		(st.IT8857Present || c.PDReadMasked) &&
		!st.BarrelAC &&
		!st.ChgDisabled &&
		st.PDINActive &&
		st.PortBSinkConnected()
}

// maskECPDRead clears XRAM[0x0308] bit 3 ONLY while an injected PPS APDO session is
// active so stock pd_read_entry(0) (0x1BC51) does not call pd_clear_budget() (0x1BE54)
// and drop GPD0 every ~9.5 s when IT8857 pulses PD_INT# on USB PD 3.0 tPPSRequest
// keep-alives. pd_state_machine (0x1BE64) does not test 0x0308 bit 3, hardware
// PU5702/ROLE_RESULT# remain active, and we poll IT8857 0xB1 + PDIN# + ACOK live.
func (c *HotfixController) maskECPDRead() {
	if c.PDReadMasked {
		return
	}
	cur, err := c.Bus.Read8(ECPDDevFlagsAddr)
	if err != nil || (cur&ECIT8857PresentBit) == 0 {
		return
	}
	if err := c.Bus.Write8(ECPDDevFlagsAddr, cur&^ECIT8857PresentBit); err == nil {
		c.PDReadMasked = true
		c.History = append(c.History, "pps_keepalive_shield:on(0x0308_bit3=0)")
	}
}

func (c *HotfixController) unmaskECPDRead() {
	if !c.PDReadMasked {
		return
	}
	cur, err := c.Bus.Read8(ECPDDevFlagsAddr)
	if err != nil {
		c.History = append(c.History, "unmask_0308_read_failed")
		return
	}
	if err := c.Bus.Write8(ECPDDevFlagsAddr, cur|ECIT8857PresentBit); err != nil {
		c.History = append(c.History, "unmask_0308_write_failed")
		return
	}
	_ = c.Bus.Write8(ECPDRefreshTimerAddr, ECPDRefreshTicks)
	c.PDReadMasked = false
}

// RecoverStaleHWVindpm restores ISL9238C Control0 (0x39) bit 2 = 1 and resets
// 0x4B to stock 0x0C00 if a prior process terminated abruptly while HW VINDPM was on.
func RecoverStaleHWVindpm(bus ECBus) (bool, uint16, error) {
	c0, _, ok, err := bus.SMBus4ReadWord(ISL9238Addr8, ISLRegControl0)
	if err != nil || !ok {
		return false, 0, err
	}
	if (c0 & ISLC0DisableVregBit) != 0 {
		return false, c0, nil
	}
	if _, okW, errW := bus.SMBus4WriteWord(ISL9238Addr8, ISLRegControl0, c0|ISLC0DisableVregBit); errW != nil || !okW {
		return false, c0, errW
	}
	_, _, _ = bus.SMBus4WriteWord(ISL9238Addr8, ISLRegVINDPM, 0x0C00)
	return true, c0, nil
}

// RecoverStaleIT8857Flag restores XRAM[0x0308] bit 3 if a prior process terminated
// abruptly while PPS keep-alive shielding was active and IT8857 responds on SMBus4.
func RecoverStaleIT8857Flag(bus ECBus) (bool, uint8, error) {
	cur, err := bus.Read8(ECPDDevFlagsAddr)
	if err != nil {
		return false, 0, err
	}
	if (cur & ECIT8857PresentBit) != 0 {
		return false, cur, nil
	}
	if _, _, ok, berr := bus.SMBus4ReadByte(IT8857Addr8, 0xB1); berr != nil || !ok {
		return false, cur, berr
	}
	if err := bus.Write8(ECPDDevFlagsAddr, cur|ECIT8857PresentBit); err != nil {
		return false, cur, err
	}
	_ = bus.Write8(ECPDRefreshTimerAddr, ECPDRefreshTicks)
	return true, cur, nil
}

// enableHWVindpm clears ISL9238C Control0 (0x39) bit 2 (ISL923X_C0_DISABLE_VREG),
// matching ChromiumOS EC driver/charger/isl923x.c:isl923x_set_hw_ramp(chgnum, 1).
// Stock FA507NV EC initializes 0x39=0x0064 (bit 2 = 1), which disables the analog
// input voltage regulation loop so writes to 0x4B have no effect until bit 2 is cleared.
func (c *HotfixController) enableHWVindpm() bool {
	c0, _, ok, err := c.Bus.SMBus4ReadWord(ISL9238Addr8, ISLRegControl0)
	if err != nil || !ok {
		c.HWVindpmEnabled = false
		return false
	}
	if (c0 & ISLC0DisableVregBit) == 0 {
		c.HWVindpmEnabled = true
		return true
	}
	newC0 := c0 &^ ISLC0DisableVregBit
	if _, okW, errW := c.Bus.SMBus4WriteWord(ISL9238Addr8, ISLRegControl0, newC0); errW != nil || !okW {
		c.HWVindpmEnabled = false
		c.History = append(c.History, "hw_vindpm_enable_failed")
		return false
	}
	rb, _, okRb, _ := c.Bus.SMBus4ReadWord(ISL9238Addr8, ISLRegControl0)
	if !okRb || (rb&ISLC0DisableVregBit) != 0 {
		c.HWVindpmEnabled = false
		c.History = append(c.History, fmt.Sprintf("hw_vindpm_rb_mismatch:0x%04x", rb))
		return false
	}
	c.HWVindpmEnabled = true
	c.History = append(c.History, fmt.Sprintf("hw_vindpm:on(0x39:0x%04x->0x%04x)", c0, rb))
	return true
}

// restoreHWVindpm always restores FA507NV stock Control0 bit 2 = 1 so a prior
// crash cannot permanently poison restoration; keeps HWVindpmEnabled=true on
// transient SMBus failure so Revert can retry cleanly.
func (c *HotfixController) restoreHWVindpm() {
	if !c.HWVindpmEnabled {
		return
	}
	cur, _, ok, err := c.Bus.SMBus4ReadWord(ISL9238Addr8, ISLRegControl0)
	if err != nil || !ok {
		c.History = append(c.History, "hw_vindpm_restore_read_failed")
		return
	}
	if (cur & ISLC0DisableVregBit) == 0 {
		if _, okW, errW := c.Bus.SMBus4WriteWord(ISL9238Addr8, ISLRegControl0, cur|ISLC0DisableVregBit); errW != nil || !okW {
			c.History = append(c.History, "hw_vindpm_restore_write_failed")
			return
		}
	}
	c.HWVindpmEnabled = false
}

func (c *HotfixController) Revert(reason string) {
	wasMasked := c.PDReadMasked
	wasHWVindpm := c.HWVindpmEnabled
	c.unmaskECPDRead()
	c.restoreHWVindpm()
	c.it8857NackCount = 0
	c.vindpmActStreak = 0
	c.vindpmClearStreak = 0
	c.VindpmAutoMV = 0
	c.VbusFloorMV = 0
	c.VindpmHoldVerified = false
	c.lastVindpmActiveAt = time.Time{}
	c.lastVindpmHoldProbeAt = time.Time{}
	if c.ActiveInjected {
		_ = c.Bus.Write8(0x05BF, 0)
		_ = c.Bus.Write8(0x05C0, 0)
		_ = c.Bus.Write8(0x05C1, 0)
		_ = c.Bus.Write8(0x05C2, 0)
		_ = c.Bus.Write8(0x05C3, 0)
		_, _, _ = c.Bus.SMBus4WriteWord(ISL9238Addr8, ISLRegVINDPM, 0x0C00)
		c.ActiveInjected = false
		c.AppliedACL1MA = 0
		c.History = append(c.History, "revert:"+reason)
		c.sleep(150 * time.Millisecond)
	} else if c.AppliedACL1MA > 0 {
		_, _, _ = c.Bus.SMBus4WriteWord(ISL9238Addr8, ISLRegACL1, 0x0200)
		_, _, _ = c.Bus.SMBus4WriteWord(ISL9238Addr8, ISLRegVINDPM, 0x0C00)
		c.AppliedACL1MA = 0
		c.History = append(c.History, "revert_acl1:"+reason)
	} else if wasHWVindpm {
		_, _, _ = c.Bus.SMBus4WriteWord(ISL9238Addr8, ISLRegVINDPM, 0x0C00)
		c.History = append(c.History, "hw_vindpm:off("+reason+")")
	} else if wasMasked {
		c.History = append(c.History, "pps_keepalive_shield:off("+reason+")")
	}
}

func (c *HotfixController) ClearLearnedCap() {
	if c.LearnedCapMA != nil {
		c.History = append(c.History, fmt.Sprintf("clear_cap:%d", *c.LearnedCapMA))
		c.LearnedCapMA = nil
	}
	c.VindpmRelaxedMV = 0
	c.VindpmAutoMV = 0
	c.VindpmHoldVerified = false
	c.vindpmActStreak = 0
	c.vindpmClearStreak = 0
	c.lastVindpmActiveAt = time.Time{}
	c.lastVindpmHoldProbeAt = time.Time{}
	if c.Tripped || len(c.faultTimes) > 0 {
		c.History = append(c.History, "clear_fault_breaker")
	}
	c.ResetFaults()
}

type RampTracePoint struct {
	ACL1MA int     `json:"acl1_ma"`
	ACOK   bool    `json:"acok"`
	Info1  string  `json:"info1"`
	Info2  string  `json:"info2"`
	BatMA  int     `json:"bat_ma"`
	BatMV  int     `json:"bat_mv"`
	NetW   float64 `json:"net_w"`
}

func (c *HotfixController) rampACL1(targetMA, vindpmMV, startMA int, isPPS bool) (bool, int, []RampTracePoint) {
	trace := make([]RampTracePoint, 0, 12)
	if isPPS && c.VindpmRelaxedMV > 0 && c.VindpmRelaxedMV < vindpmMV {
		vindpmMV = c.VindpmRelaxedMV
	}
	c.lastVindpmMV = vindpmMV
	vindpmCode := EncodeVindpmMV(vindpmMV)
	// Program 0x4B threshold BEFORE clearing Control0 bit 2 so the analog VINDPM
	// loop never activates with a stale voltage reference.
	if _, ok, err := c.Bus.SMBus4WriteWord(ISL9238Addr8, ISLRegVINDPM, vindpmCode); err != nil || !ok {
		c.History = append(c.History, "vindpm_write_failed")
		return false, 0, trace
	}
	c.enableHWVindpm()
	effective := targetMA
	if c.LearnedCapMA != nil && *c.LearnedCapMA < effective {
		effective = *c.LearnedCapMA
	}
	goal := int(EncodeACL1MA(effective))
	cur := int(EncodeACL1MA(startMA))
	if goal <= cur {
		if _, ok, err := c.Bus.SMBus4WriteWord(ISL9238Addr8, ISLRegACL1, uint16(goal)); err != nil || !ok {
			c.History = append(c.History, fmt.Sprintf("acl1_write_fail:%d", goal))
			if !c.ActiveInjected && c.AppliedACL1MA == 0 {
				c.restoreHWVindpm()
				_, _, _ = c.Bus.SMBus4WriteWord(ISL9238Addr8, ISLRegVINDPM, 0x0C00)
			}
			return false, cur, trace
		}
		c.AppliedACL1MA = goal
		c.History = append(c.History, fmt.Sprintf("set_acl1:%dmA:vindpm=0x%04x", goal, vindpmCode))
		return true, goal, trace
	}
	lastGood := cur
	step := c.RampStepMA
	if step < 64 {
		step = 256
	}
	writeErr := false
	for cur < goal {
		if c.aborted() {
			c.AppliedACL1MA = lastGood
			c.History = append(c.History, fmt.Sprintf("ramp_aborted:%dmA", lastGood))
			return false, lastGood, trace
		}
		nxt := cur + step
		if nxt > goal {
			nxt = goal
		}
		code := int(EncodeACL1MA(nxt))
		if _, ok, err := c.Bus.SMBus4WriteWord(ISL9238Addr8, ISLRegACL1, uint16(code)); err != nil || !ok {
			c.History = append(c.History, fmt.Sprintf("acl1_write_fail:%d", code))
			writeErr = true
			break
		}
		rb, _, okRb, _ := c.Bus.SMBus4ReadWord(ISL9238Addr8, ISLRegACL1)
		if !okRb || int(rb&0x1FFC) != code {
			c.History = append(c.History, fmt.Sprintf("acl1_rb_mismatch:%d!=%d", code, rb))
			writeErr = true
			break
		}
		c.sleep(c.RampDelay)
		info1, _, ok1, _ := c.Bus.SMBus4ReadWord(ISL9238Addr8, ISLRegInfo1)
		info2, _, ok2, _ := c.Bus.SMBus4ReadWord(ISL9238Addr8, ISLRegInfo2)
		acok := ok2 && (info2&ISLInfo2ACOKBit) != 0
		ebat, _ := ReadECBattery(c.Bus)
		pt := RampTracePoint{
			ACL1MA: code,
			ACOK:   acok,
			BatMA:  ebat.CurrentMA,
			BatMV:  ebat.VoltageMV,
			NetW:   ebat.NetW,
		}
		if ok1 {
			pt.Info1 = fmt.Sprintf("0x%04x", info1)
		}
		if ok2 {
			pt.Info2 = fmt.Sprintf("0x%04x", info2)
		}
		trace = append(trace, pt)
		if !acok {
			safeCap := computeBrownoutCap(lastGood, step)
			if isPPS && vindpmMV > PPSRelaxedVindpmMV {
				c.VindpmRelaxedMV = PPSRelaxedVindpmMV
				c.lastVindpmMV = PPSRelaxedVindpmMV
				_, _, _ = c.Bus.SMBus4WriteWord(ISL9238Addr8, ISLRegVINDPM, EncodeVindpmMV(PPSRelaxedVindpmMV))
			}
			_, _, _ = c.Bus.SMBus4WriteWord(ISL9238Addr8, ISLRegACL1, EncodeACL1MA(safeCap))
			steppable := c.latchCap(safeCap)
			c.AppliedACL1MA = safeCap
			c.History = append(c.History, fmt.Sprintf("brownout_backoff:%d->%d(75pct)", nxt, safeCap))
			c.recordFault(fmt.Sprintf("brownout_%dmA", nxt), steppable, c.ActiveInjected)
			return false, safeCap, trace
		}
		lastGood = code
		cur = nxt
	}
	if writeErr {
		if lastGood > cur {
			c.AppliedACL1MA = lastGood
		}
		if !c.ActiveInjected && c.AppliedACL1MA == 0 {
			c.restoreHWVindpm()
			_, _, _ = c.Bus.SMBus4WriteWord(ISL9238Addr8, ISLRegVINDPM, 0x0C00)
		}
		return false, lastGood, trace
	}
	c.AppliedACL1MA = lastGood
	c.History = append(c.History, fmt.Sprintf("ramped:%dmA:vindpm=0x%04x", lastGood, vindpmCode))
	return true, lastGood, trace
}

type StepResult struct {
	Action      string
	FinalACL1MA int
	EC          ECState
	Charger     *ChargerStatus
	RampTrace   []RampTracePoint
}

func (c *HotfixController) ApplyLiveLimits(targetMA, vindpmMV int) (bool, int, bool, []RampTracePoint) {
	if targetMA < 256 {
		targetMA = 256
	}
	if targetMA > HardMaxMA {
		targetMA = HardMaxMA
	}
	if vindpmMV < 4096 {
		vindpmMV = 4096
	}
	if vindpmMV > 18432 {
		vindpmMV = 18432
	}
	c.TargetMA = targetMA
	c.VindpmMV = vindpmMV
	c.VindpmRelaxedMV = 0
	c.VindpmAutoMV = 0
	c.VindpmHoldVerified = false
	c.vindpmActStreak = 0
	c.vindpmClearStreak = 0
	c.lastVindpmActiveAt = time.Time{}
	c.lastVindpmHoldProbeAt = time.Time{}
	if !c.ActiveInjected && c.AppliedACL1MA == 0 {
		c.History = append(c.History, fmt.Sprintf("config_updated:%dmA:%dmV", targetMA, vindpmMV))
		return false, 0, true, nil
	}
	st, err := ReadECState(c.Bus)
	if err != nil || !c.safeToOperate(st) || !st.GPD0 {
		c.Revert("unsafe_on_reapply")
		return false, 0, false, nil
	}
	goal, vGuard, pdoNote := ClampLimitsToPDO(st, c.ActiveInjected, c.TargetMA, c.VindpmMV)
	if pdoNote != "" {
		c.History = append(c.History, pdoNote)
	}
	start := c.AppliedACL1MA
	if start < 256 {
		start = 512
	}
	isPPS := c.ActiveInjected && (st.PortB&0x40) != 0
	ok, finalMA, trace := c.rampACL1(goal, vGuard, start, isPPS)
	if c.Tripped {
		c.Revert("fault_tripped")
	}
	return true, finalMA, ok, trace
}

func (c *HotfixController) Step() (StepResult, error) {
	st, err := ReadECState(c.Bus)
	if err != nil {
		return StepResult{}, err
	}
	if !c.safeToOperate(st) {
		now := c.now()
		if c.ActiveInjected || c.AppliedACL1MA > 0 || c.HWVindpmEnabled || c.PDReadMasked {
			// Record drop timestamp/current only for actual VBUS/sink loss (not
			// BarrelAC, ChgDisabled, or OTG): if USB-C returns within 15 s, it was
			// a charger OCP/OPP hiccup even if it happened minutes after injection.
			if !st.BarrelAC && !st.ChgDisabled && (st.PortB&0x08) == 0 && c.AppliedACL1MA > 0 &&
				(c.lastFaultAt.IsZero() || now.Sub(c.lastFaultAt) > 2*time.Second) {
				c.pendingDropAt = now
				c.pendingDropMA = c.AppliedACL1MA
				c.hasPendingDrop = true
			}
			c.Revert("unsafe_or_unplugged")
		}
		if st.BarrelAC {
			c.hasUnplugged = false
			c.LearnedCapMA = nil
			c.VindpmRelaxedMV = 0
			c.VbusFloorMV = 0
			c.LastValidPDO = ECPDO{}
			c.lastSessionWasPPS = false
			c.ResetFaults()
		} else if !st.PDINActive || !st.PortBSinkConnected() {
			// Retain LearnedCapMA and fault breaker across brief OCP hiccups (< 30 s).
			if !c.hasUnplugged {
				c.unpluggedSince = now
				c.hasUnplugged = true
			} else if now.Sub(c.unpluggedSince) >= c.capForgetAfter() {
				c.LearnedCapMA = nil
				c.VindpmRelaxedMV = 0
				c.VbusFloorMV = 0
				c.LastValidPDO = ECPDO{}
				c.lastSessionWasPPS = false
				c.ResetFaults()
			}
		}
		return StepResult{Action: "idle_unsafe_or_barrel", EC: st}, nil
	}
	c.hasUnplugged = false
	if st.PDO.Valid && st.PDO.MaxMV >= 4500 {
		c.LastValidPDO = st.PDO
	}

	// Confirm an all-time OCP/OPP hiccup if USB-C returned within 15 s of dropping.
	if c.hasPendingDrop {
		gap := c.now().Sub(c.pendingDropAt)
		dropMA := c.pendingDropMA
		c.hasPendingDrop = false
		if gap <= c.ocpHiccupMaxGap() {
			nextCap := computeOverloadCap(dropMA, c.RampStepMA)
			steppable := c.latchCap(nextCap)
			if c.lastSessionWasPPS && c.VindpmMV > PPSRelaxedVindpmMV {
				c.VindpmRelaxedMV = PPSRelaxedVindpmMV
			}
			c.History = append(c.History, fmt.Sprintf("ocp_hiccup_backoff:%dmA->%dmA(gap=%.1fs)", dropMA, nextCap, gap.Seconds()))
			c.recordFault(fmt.Sprintf("ocp_hiccup_%dmA", dropMA), steppable, c.lastSessionWasPPS)
		}
	}

	// Case 1: High-power >=45W native PD -> never interfere; clean up any prior <45W state!
	if st.State05B7 == 2 && st.ActW >= 45 && !c.ActiveInjected {
		if c.HWVindpmEnabled || c.AppliedACL1MA > 0 {
			c.restoreHWVindpm()
			_, _, _ = c.Bus.SMBus4WriteWord(ISL9238Addr8, ISLRegVINDPM, 0x0C00)
			c.AppliedACL1MA = 0
			c.History = append(c.History, fmt.Sprintf("passthrough_cleanup:%dW", st.ActW))
		}
		if c.Tripped || c.LearnedCapMA != nil || c.VindpmRelaxedMV != 0 || c.lastSessionWasPPS || c.VbusFloorMV != 0 || c.LastValidPDO.Valid {
			c.ResetFaults()
			c.LearnedCapMA = nil
			c.VindpmRelaxedMV = 0
			c.VbusFloorMV = 0
			c.LastValidPDO = ECPDO{}
			c.lastSessionWasPPS = false
		}
		return StepResult{Action: "passthrough_high_power_pd", EC: st}, nil
	}

	// If a charger fell back from an injected PPS session to a genuine native Fixed PD
	// contract (<45W), unlock the PPS breaker & clear PPS-specific limits—but NEVER
	// clear a breaker that tripped on Fixed PD itself.
	if st.State05B7 == 2 && st.GPD0 && st.ActW > 0 && st.ActW < 45 && !c.ActiveInjected && c.AppliedACL1MA == 0 {
		if c.lastSessionWasPPS || (c.Tripped && c.trippedFromInjected) {
			wasTripped := c.Tripped && c.trippedFromInjected
			c.lastSessionWasPPS = false
			c.VindpmRelaxedMV = 0
			c.LearnedCapMA = nil
			if wasTripped {
				c.ResetFaults()
				c.History = append(c.History, fmt.Sprintf("fixed_pd_fallback_recovery:%dmV/%dmA", st.ActMV, st.ActMA))
			}
		}
	}

	// Circuit breaker: stop hammering a charger after repeated OCP / disconnect faults.
	if c.Tripped {
		if c.ActiveInjected || c.AppliedACL1MA > 0 {
			c.Revert("fault_tripped")
		}
		return StepResult{Action: "fault_tripped", EC: st}, nil
	}
	if !c.ActiveInjected && c.AppliedACL1MA == 0 && !c.cooldownUntil.IsZero() && c.now().Before(c.cooldownUntil) {
		return StepResult{Action: "fault_cooldown", EC: st}, nil
	}

	// Case 2: Cut-off PPS or Non-PD (QC/5V) -> inject 15W soft-start via EC native state machine
	if st.NegW == 0 && st.State05B7 == 0 && !st.GPD0 {
		isPD := (st.PortB & 0x40) != 0
		if isPD {
			c.maskECPDRead()
		}
		c.lastSessionWasPPS = isPD
		_ = c.Bus.Write8(0x05C0, uint8((SoftStartMV>>8)&0xFF))
		_ = c.Bus.Write8(0x05C1, uint8(SoftStartMV&0xFF))
		_ = c.Bus.Write8(0x05C2, uint8((SoftStartMA>>8)&0xFF))
		_ = c.Bus.Write8(0x05C3, uint8(SoftStartMA&0xFF))
		_ = c.Bus.Write8(0x05BF, SoftStartWatts)
		c.ActiveInjected = true
		if isPD {
			c.History = append(c.History, fmt.Sprintf("inject_soft_start_15w:pdo=%s(%s:%d-%dmV/%dmA)",
				st.PDO.RawHex, st.PDO.Type, st.PDO.MinMV, st.PDO.MaxMV, st.PDO.MaxMA))
		} else {
			c.History = append(c.History, "inject_soft_start_15w")
		}

		pollDur := c.ACOKPoll
		if pollDur < 20*time.Millisecond {
			pollDur = 50 * time.Millisecond
		}
		polls := int(math.Round(float64(c.ACOKWait) / float64(pollDur)))
		if polls < 1 {
			polls = 1
		}
		var st2 ECState
		var chg ChargerStatus
		for i := 1; i <= polls; i++ {
			if c.aborted() {
				c.Revert("aborted_by_user")
				return StepResult{Action: "aborted_by_user", EC: st2, Charger: &chg}, nil
			}
			c.sleep(pollDur)
			st2, _ = ReadECState(c.Bus)
			chg = c.ReadChargerStatus(false)
			if !c.safeToOperate(st2) {
				c.Revert("unsafe_during_acok_wait")
				if !st2.BarrelAC && !st2.ChgDisabled && (st2.PortB&0x08) == 0 {
					c.recordFault("no_acok_unplugged", false, true)
				}
				return StepResult{Action: "aborted_unplugged", EC: st2, Charger: &chg}, nil
			}
			if st2.GPD0 && chg.ACOK {
				c.History = append(c.History, fmt.Sprintf("acok_ready_poll:%d", i))
				break
			}
		}
		if !st2.GPD0 || !chg.ACOK {
			c.Revert(fmt.Sprintf("soft_start_no_acok(gpd0=%v,info2=%s)", st2.GPD0, chg.Info2))
			c.recordFault("no_acok", false, true)
			return StepResult{Action: "aborted_no_acok", EC: st2, Charger: &chg}, nil
		}

		goal, vGuard, pdoNote := ClampLimitsToPDO(st, c.ActiveInjected, c.TargetMA, c.VindpmMV)
		if pdoNote != "" {
			c.History = append(c.History, pdoNote)
		}
		ok, finalMA, trace := c.rampACL1(goal, vGuard, 512, isPD)
		if c.Tripped {
			c.Revert("fault_tripped")
		}
		stFinal, _ := ReadECState(c.Bus)
		chg2 := c.ReadChargerStatus(true)
		act := "injected_and_ramped"
		if c.Tripped {
			act = "fault_tripped"
		} else if !ok {
			act = "injected_with_backoff"
		}
		return StepResult{
			Action:      act,
			FinalACL1MA: finalMA,
			EC:          stFinal,
			Charger:     &chg2,
			RampTrace:   trace,
		}, nil
	}

	// Case 3: Native low-power Fixed PD (<45W) -> GPD0 ON but EC locked 0x3F=512mA
	if st.State05B7 == 2 && st.GPD0 && st.ActW > 0 && st.ActW < 45 && !c.ActiveInjected && c.AppliedACL1MA == 0 {
		chg := c.ReadChargerStatus(false)
		if chg.ACOK {
			c.lastSessionWasPPS = false
			goal := c.TargetMA
			if st.ActMA >= 1000 {
				contractSafe := int(float64(st.ActMA) * 0.90)
				if contractSafe < goal || !c.ActiveInjected {
					goal = contractSafe
				}
			}
			if goal > HardMaxMA {
				goal = HardMaxMA
			}
			vGuard := c.VindpmMV
			if st.ActMV >= 5000 {
				vg := st.ActMV - 1000
				if vg < 4440 {
					vg = 4440
				}
				vGuard = vg
			}
			ok, finalMA, trace := c.rampACL1(goal, vGuard, 512, false)
			if c.Tripped {
				c.Revert("fault_tripped")
			}
			stFinal, _ := ReadECState(c.Bus)
			chg2 := c.ReadChargerStatus(true)
			act := "boosted_low_power_pd"
			if c.Tripped {
				act = "fault_tripped"
			} else if !ok {
				act = "boosted_with_backoff"
			}
			return StepResult{
				Action:      act,
				FinalACL1MA: finalMA,
				EC:          stFinal,
				Charger:     &chg2,
				RampTrace:   trace,
			}, nil
		}
	}

	// Steady-state supervision
	if c.ActiveInjected || c.AppliedACL1MA > 0 {
		if c.PDReadMasked {
			// Acknowledge IT8857 vendor PD interrupt (0xBD bit 0 -> 0xBC=0xFD, matching
			// stock EC 0x1bc7a..0x1bc84) while 0x0308 bit 3 is masked so PD_INT# does
			// not stall IT8857's 9.5 s tPPSRequest keep-alives (preventing 15 s tPPSTimeout).
			if !st.PDIntHigh {
				if bd, _, okBD, _ := c.Bus.SMBus4ReadByte(IT8857Addr8, IT8857RegVendorInt); okBD && (bd&IT8857AlertVDMBit) != 0 {
					if _, okW, _ := c.Bus.SMBus4WriteByte(IT8857Addr8, IT8857RegVendorWCInt, IT8857WCClearVDM); okW {
						c.IT8857IntAcks++
						if c.IT8857IntAcks == 1 {
							c.History = append(c.History, fmt.Sprintf("it8857_int_ack:bd=0x%02x->bc=0x%02x", bd, IT8857WCClearVDM))
						}
					}
				}
			}
			b1, _, okB1, _ := c.Bus.SMBus4ReadByte(IT8857Addr8, 0xB1)
			if !okB1 {
				c.it8857NackCount++
				if c.it8857NackCount >= 3 {
					// Transient bus errors should never falsely record an OCP hiccup.
					c.Revert("it8857_smbus_nack_3x")
					return StepResult{Action: "reverted_it8857_nack", EC: st}, nil
				}
			} else {
				c.it8857NackCount = 0
				if (b1&0x01) == 0 || (b1&0x10) != 0 {
					if (b1&0x10) == 0 && c.AppliedACL1MA > 0 &&
						(c.lastFaultAt.IsZero() || c.now().Sub(c.lastFaultAt) > 2*time.Second) {
						c.pendingDropAt = c.now()
						c.pendingDropMA = c.AppliedACL1MA
						c.hasPendingDrop = true
					}
					c.Revert(fmt.Sprintf("it8857_detached_or_otg(0x%02x)", b1))
					return StepResult{Action: "reverted_it8857_detached", EC: st}, nil
				}
			}
		}
		chg := c.ReadChargerStatus(true)
		if !chg.ACOK {
			// Respect ISL9238C ~1.25 s t_ADP_DEB debounce after a ramp brownout
			// backoff so we do not double-count a fault or double-slash LearnedCapMA.
			if !c.lastFaultAt.IsZero() && c.now().Sub(c.lastFaultAt) <= 2*time.Second {
				return StepResult{Action: "brownout_recovering", EC: st, Charger: &chg}, nil
			}
			steppable := false
			if c.AppliedACL1MA > 512 {
				nextCap := computeOverloadCap(c.AppliedACL1MA, c.RampStepMA)
				steppable = c.latchCap(nextCap)
			}
			if c.lastSessionWasPPS && c.VindpmMV > PPSRelaxedVindpmMV {
				c.VindpmRelaxedMV = PPSRelaxedVindpmMV
			}
			c.recordFault(fmt.Sprintf("lost_acok_%dmA", c.AppliedACL1MA), steppable, c.ActiveInjected)
			c.Revert(fmt.Sprintf("lost_acok(%s)", chg.Info2))
			return StepResult{Action: "reverted_lost_acok", EC: st, Charger: &chg}, nil
		}
		// Self-heal HW VINDPM if EC re-initialized ISL9238C (e.g. after sleep/resume).
		if c.HWVindpmEnabled && chg.Control0 != "" && !chg.HWVindpmActive {
			vRe := c.lastVindpmMV
			if vRe < 4096 {
				vRe = c.VindpmMV
			}
			_, _, _ = c.Bus.SMBus4WriteWord(ISL9238Addr8, ISLRegVINDPM, EncodeVindpmMV(vRe))
			c.enableHWVindpm()
		}
		// Auto-stepdown VINDPM when ISL9238C 0x3A bit 13 (VINDPM_ACT) stays 1:
		// First run a brief 512 mA light-load probe so healthy high-voltage VINDPM
		// peak-holding under load (e.g. 9.2 V on 20W PPS) is NOT mistaken for a true
		// 11V -> 5V adapter voltage drop!
		// Cooldown (lastVindpmHoldProbeAt) is strictly time-based and NEVER cleared on
		// transient bit-13=0 boundary flickers, preventing periodic 512 mA pulsing.
		now := c.now()
		if c.HWVindpmEnabled && chg.VindpmActive {
			c.lastVindpmActiveAt = now
			c.vindpmClearStreak = 0
			if chg.VindpmMVApprox > 4500 {
				inProbeCooldown := !c.lastVindpmHoldProbeAt.IsZero() && now.Sub(c.lastVindpmHoldProbeAt) < c.vindpmProbeCooldown()
				if !inProbeCooldown {
					c.vindpmActStreak++
					if c.vindpmActStreak >= 2 {
						openVbusStillLow := true
						if c.AppliedACL1MA > 512 {
							origACL1 := uint16(EncodeACL1MA(c.AppliedACL1MA))
							if _, okDrop, errDrop := c.Bus.SMBus4WriteWord(ISL9238Addr8, ISLRegACL1, 0x0200); errDrop == nil && okDrop {
								c.sleep(c.vindpmProbeDelay())
								probeInfo1, _, okP, _ := c.Bus.SMBus4ReadWord(ISL9238Addr8, ISLRegInfo1)
								if !c.aborted() {
									_, _, _ = c.Bus.SMBus4WriteWord(ISL9238Addr8, ISLRegACL1, origACL1)
								}
								if okP && (probeInfo1&ISLInfo1VindpmActBit) == 0 {
									openVbusStillLow = false
								}
							}
						}
						if !openVbusStillLow {
							// Confirmed: VBUS_open >= VINDPM! HW VINDPM is intentionally
							// holding peak voltage under load — keep 0x4B unchanged.
							if chg.VindpmMVApprox > c.VbusFloorMV {
								c.VbusFloorMV = chg.VindpmMVApprox
							}
							if !c.VindpmHoldVerified {
								c.History = append(c.History, fmt.Sprintf("vindpm_hold_verified:vbus_ge_%dmV(probe_512mA_ok)", chg.VindpmMVApprox))
							}
							c.VindpmHoldVerified = true
							c.lastVindpmHoldProbeAt = now
							c.vindpmActStreak = 0
						} else {
							var nextMV int
							switch {
							case chg.VindpmMVApprox > 9600:
								nextMV = 9200
							case chg.VindpmMVApprox > 7600:
								nextMV = 7500
							case chg.VindpmMVApprox > 5500:
								nextMV = 5460
							default:
								nextMV = 4440
							}
							if _, okW, errW := c.Bus.SMBus4WriteWord(ISL9238Addr8, ISLRegVINDPM, EncodeVindpmMV(nextMV)); errW == nil && okW {
								c.lastVindpmMV = nextMV
								c.VindpmAutoMV = nextMV
								c.VindpmHoldVerified = false
								c.lastVindpmActiveAt = time.Time{}
								c.lastVindpmHoldProbeAt = time.Time{}
								if c.VbusFloorMV > nextMV {
									c.VbusFloorMV = 0
								}
								c.History = append(c.History, fmt.Sprintf("vindpm_auto_stepdown:%dmV->%dmV(probe_512mA_bit13)", chg.VindpmMVApprox, nextMV))
							}
							c.vindpmActStreak = 0
						}
					}
				}
			}
		} else {
			c.vindpmActStreak = 0
			if c.HWVindpmEnabled && !chg.VindpmActive {
				c.vindpmClearStreak++
				if c.vindpmClearStreak >= 10 && !c.VindpmEngaged(false) {
					c.VindpmHoldVerified = false
				}
				if chg.VindpmMVApprox > c.VbusFloorMV {
					c.VbusFloorMV = chg.VindpmMVApprox
				}
			}
		}
		return StepResult{Action: "holding", EC: st, Charger: &chg}, nil
	}

	return StepResult{Action: "idle", EC: st}, nil
}

func (c *HotfixController) ReadDiagnosticDump() map[string]any {
	islRegs := make(map[string]map[string]any, len(ISLDiagRegs))
	for _, r := range ISLDiagRegs {
		val, st, ok, _ := c.Bus.SMBus4ReadWord(ISL9238Addr8, r)
		var valStr any = nil
		if ok {
			valStr = fmt.Sprintf("0x%04x", val)
		}
		islRegs[fmt.Sprintf("0x%02x", r)] = map[string]any{
			"val":   valStr,
			"hosta": fmt.Sprintf("0x%02x", st),
		}
	}
	itRegs := make(map[string]map[string]any, 3)
	for _, r := range []uint8{0xB0, 0xB1, 0xBD} {
		val, st, ok, _ := c.Bus.SMBus4ReadByte(IT8857Addr8, r)
		var valStr any = nil
		if ok {
			valStr = fmt.Sprintf("0x%02x", val)
		}
		itRegs[fmt.Sprintf("0x%02x", r)] = map[string]any{
			"val":   valStr,
			"hosta": fmt.Sprintf("0x%02x", st),
		}
	}
	gpios := make(map[string]string, 15)
	for a := uint16(0x1600); a <= 0x160D; a++ {
		v, _ := c.Bus.Read8(a)
		gpios[fmt.Sprintf("0x%04x", a)] = fmt.Sprintf("0x%02x", v)
	}
	v1628, _ := c.Bus.Read8(0x1628)
	gpios["0x1628"] = fmt.Sprintf("0x%02x", v1628)

	ecFlags := make(map[string]string, 16)
	for _, a := range []uint16{0x0308, 0x030E, 0x035E, 0x03A3, 0x03B7, 0x03BD, 0x0751, 0x0754, 0x0794, 0x05B1, 0x05B7, 0x05BF, 0x0A90, 0x0A91, 0x0A92, 0x0A93} {
		v, _ := c.Bus.Read8(a)
		ecFlags[fmt.Sprintf("0x%04x", a)] = fmt.Sprintf("0x%02x", v)
	}
	return map[string]any{
		"isl9238c": islRegs,
		"it8857":   itRegs,
		"gpios":    gpios,
		"ec_flags": ecFlags,
	}
}
