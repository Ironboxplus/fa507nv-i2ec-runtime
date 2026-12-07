package main

import (
	"fmt"
	"math"
	"time"
)

const (
	ServiceVersion = "2.0.1"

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

	ISL9238Addr8 uint8 = 0x12
	IT8857Addr8  uint8 = 0x98

	ISLRegChgCur    uint8 = 0x14
	ISLRegMaxVsys   uint8 = 0x15
	ISLRegInfo1     uint8 = 0x3A
	ISLRegACL2      uint8 = 0x3B
	ISLRegACL1      uint8 = 0x3F
	ISLRegACProchot uint8 = 0x47
	ISLRegVINDPM    uint8 = 0x4B
	ISLRegInfo2     uint8 = 0x4D
	ISLRegMfrID     uint8 = 0xFE
	ISLRegDevID     uint8 = 0xFF

	ISLMfrIDExpected uint16 = 0x0049
	ISLDevIDExpected uint16 = 0x000C
	ISLInfo2ACOKBit  uint16 = 1 << 14

	HardMaxMA      = 4500
	SoftStartWatts = 15
	SoftStartMV    = 5000
	SoftStartMA    = 1500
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
	{ID: "pps-11v", Title: "PPS 11V", Subtitle: "11V/4.5A APDO · 实机插头后待验证", NominalV: 11.0, TargetMA: 3800, VindpmMV: 9500, EstW: 41.8},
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
	Vindpm        string `json:"vindpm"`
	VindpmMVApprox int   `json:"vindpm_mv_approx"`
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
	Bus            ECBus
	TargetMA       int
	VindpmMV       int
	RampStepMA     int
	RampDelay      time.Duration
	ACOKWait       time.Duration
	ACOKPoll       time.Duration
	SleepFn        func(time.Duration)
	ActiveInjected bool
	AppliedACL1MA  int
	LearnedCapMA   *int
	History        []string
}

func NewHotfixController(bus ECBus, targetMA, vindpmMV int) *HotfixController {
	return &HotfixController{
		Bus:        bus,
		TargetMA:   targetMA,
		VindpmMV:   vindpmMV,
		RampStepMA: 256,
		RampDelay:  300 * time.Millisecond,
		ACOKWait:   3 * time.Second,
		ACOKPoll:   250 * time.Millisecond,
		SleepFn:    time.Sleep,
	}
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

func (c *HotfixController) Revert(reason string) {
	if c.ActiveInjected {
		_ = c.Bus.Write8(0x05BF, 0)
		_ = c.Bus.Write8(0x05C0, 0)
		_ = c.Bus.Write8(0x05C1, 0)
		_ = c.Bus.Write8(0x05C2, 0)
		_ = c.Bus.Write8(0x05C3, 0)
		c.ActiveInjected = false
		c.AppliedACL1MA = 0
		c.History = append(c.History, "revert:"+reason)
		c.sleep(150 * time.Millisecond)
	} else if c.AppliedACL1MA > 0 {
		_, _, _ = c.Bus.SMBus4WriteWord(ISL9238Addr8, ISLRegACL1, 0x0200)
		_, _, _ = c.Bus.SMBus4WriteWord(ISL9238Addr8, ISLRegVINDPM, 0x0C00)
		c.AppliedACL1MA = 0
		c.History = append(c.History, "revert_acl1:"+reason)
	}
}

func (c *HotfixController) ClearLearnedCap() {
	if c.LearnedCapMA != nil {
		c.History = append(c.History, fmt.Sprintf("clear_cap:%d", *c.LearnedCapMA))
		c.LearnedCapMA = nil
	}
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

func (c *HotfixController) rampACL1(targetMA, vindpmMV, startMA int) (bool, int, []RampTracePoint) {
	trace := make([]RampTracePoint, 0, 12)
	vindpmCode := EncodeVindpmMV(vindpmMV)
	if _, ok, err := c.Bus.SMBus4WriteWord(ISL9238Addr8, ISLRegVINDPM, vindpmCode); err != nil || !ok {
		c.History = append(c.History, "vindpm_write_failed")
		return false, 0, trace
	}
	effective := targetMA
	if c.LearnedCapMA != nil && *c.LearnedCapMA < effective {
		effective = *c.LearnedCapMA
	}
	goal := int(EncodeACL1MA(effective))
	cur := int(EncodeACL1MA(startMA))
	if goal <= cur {
		if _, ok, err := c.Bus.SMBus4WriteWord(ISL9238Addr8, ISLRegACL1, uint16(goal)); err != nil || !ok {
			c.History = append(c.History, fmt.Sprintf("acl1_write_fail:%d", goal))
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
	for cur < goal {
		nxt := cur + step
		if nxt > goal {
			nxt = goal
		}
		code := int(EncodeACL1MA(nxt))
		if _, ok, err := c.Bus.SMBus4WriteWord(ISL9238Addr8, ISLRegACL1, uint16(code)); err != nil || !ok {
			c.History = append(c.History, fmt.Sprintf("acl1_write_fail:%d", code))
			break
		}
		rb, _, okRb, _ := c.Bus.SMBus4ReadWord(ISL9238Addr8, ISLRegACL1)
		if !okRb || int(rb&0x1FFC) != code {
			c.History = append(c.History, fmt.Sprintf("acl1_rb_mismatch:%d!=%d", code, rb))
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
			_, _, _ = c.Bus.SMBus4WriteWord(ISL9238Addr8, ISLRegACL1, EncodeACL1MA(lastGood))
			capVal := lastGood
			c.LearnedCapMA = &capVal
			c.AppliedACL1MA = lastGood
			c.History = append(c.History, fmt.Sprintf("brownout_backoff:%d->%d", nxt, lastGood))
			return false, lastGood, trace
		}
		lastGood = code
		cur = nxt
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
	if !c.ActiveInjected && c.AppliedACL1MA == 0 {
		c.History = append(c.History, fmt.Sprintf("config_updated:%dmA:%dmV", targetMA, vindpmMV))
		return false, 0, true, nil
	}
	st, err := ReadECState(c.Bus)
	if err != nil || !st.HardwareSafeToPatch() || !st.GPD0 {
		c.Revert("unsafe_on_reapply")
		return false, 0, false, nil
	}
	goal := c.TargetMA
	if !c.ActiveInjected && st.ActMA >= 1000 {
		safe := int(float64(st.ActMA) * 0.90)
		if safe < goal {
			goal = safe
		}
	}
	start := c.AppliedACL1MA
	if start < 256 {
		start = 512
	}
	ok, finalMA, trace := c.rampACL1(goal, c.VindpmMV, start)
	return true, finalMA, ok, trace
}

func (c *HotfixController) Step() (StepResult, error) {
	st, err := ReadECState(c.Bus)
	if err != nil {
		return StepResult{}, err
	}
	if !st.HardwareSafeToPatch() {
		if c.ActiveInjected || c.AppliedACL1MA > 0 {
			c.Revert("unsafe_or_unplugged")
		}
		if !st.PDINActive || !st.PortBSinkConnected() {
			c.LearnedCapMA = nil
		}
		return StepResult{Action: "idle_unsafe_or_barrel", EC: st}, nil
	}

	// Case 1: High-power >=45W native PD -> never interfere!
	if st.State05B7 == 2 && st.ActW >= 45 && !c.ActiveInjected {
		return StepResult{Action: "passthrough_high_power_pd", EC: st}, nil
	}

	// Case 2: Cut-off PPS or Non-PD (QC/5V) -> inject 15W soft-start via EC native state machine
	if st.NegW == 0 && st.State05B7 == 0 && !st.GPD0 {
		_ = c.Bus.Write8(0x05C0, uint8((SoftStartMV>>8)&0xFF))
		_ = c.Bus.Write8(0x05C1, uint8(SoftStartMV&0xFF))
		_ = c.Bus.Write8(0x05C2, uint8((SoftStartMA>>8)&0xFF))
		_ = c.Bus.Write8(0x05C3, uint8(SoftStartMA&0xFF))
		_ = c.Bus.Write8(0x05BF, SoftStartWatts)
		c.ActiveInjected = true
		c.History = append(c.History, "inject_soft_start_15w")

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
			c.sleep(pollDur)
			st2, _ = ReadECState(c.Bus)
			chg = c.ReadChargerStatus(false)
			if !st2.HardwareSafeToPatch() {
				c.Revert("unsafe_during_acok_wait")
				return StepResult{Action: "aborted_unplugged", EC: st2, Charger: &chg}, nil
			}
			if st2.GPD0 && chg.ACOK {
				c.History = append(c.History, fmt.Sprintf("acok_ready_poll:%d", i))
				break
			}
		}
		if !st2.GPD0 || !chg.ACOK {
			c.Revert(fmt.Sprintf("soft_start_no_acok(gpd0=%v,info2=%s)", st2.GPD0, chg.Info2))
			return StepResult{Action: "aborted_no_acok", EC: st2, Charger: &chg}, nil
		}

		ok, finalMA, trace := c.rampACL1(c.TargetMA, c.VindpmMV, 512)
		stFinal, _ := ReadECState(c.Bus)
		chg2 := c.ReadChargerStatus(true)
		act := "injected_and_ramped"
		if !ok {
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
	if st.State05B7 == 2 && st.GPD0 && st.ActW > 0 && st.ActW < 45 && c.AppliedACL1MA == 0 {
		chg := c.ReadChargerStatus(false)
		if chg.ACOK {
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
			ok, finalMA, trace := c.rampACL1(goal, vGuard, 512)
			stFinal, _ := ReadECState(c.Bus)
			chg2 := c.ReadChargerStatus(true)
			act := "boosted_low_power_pd"
			if !ok {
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
		chg := c.ReadChargerStatus(true)
		if !chg.ACOK {
			c.Revert(fmt.Sprintf("lost_acok(%s)", chg.Info2))
			return StepResult{Action: "reverted_lost_acok", EC: st, Charger: &chg}, nil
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
	itRegs := make(map[string]map[string]any, 2)
	for _, r := range []uint8{0xB0, 0xB1} {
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

	ecFlags := make(map[string]string, 9)
	for _, a := range []uint16{0x035E, 0x03B7, 0x03BD, 0x0751, 0x0754, 0x0794, 0x05B1, 0x05B7, 0x05BF} {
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
