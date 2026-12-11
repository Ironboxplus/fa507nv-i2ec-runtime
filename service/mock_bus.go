package main

import (
	"math"
	"time"
)

type MockECBus struct {
	Mem         map[uint16]uint8
	ISL         map[uint8]uint16
	IT8857      map[uint8]uint8
	Scenario    string
	BaseLoadW     float64
	SourceV       float64
	VbusDroopOhm  float64
	DynamicVindpm bool
	BrownoutMA    int
	ACOKDelay   time.Duration
	remMAh      float64
	smoothMA    float64
	started     time.Time
	gpd0OnAt    time.Time
	hasGPD0OnAt bool
}

func NewMockECBus(scenario string) *MockECBus {
	m := &MockECBus{
		Mem:       make(map[uint16]uint8),
		ISL:       make(map[uint8]uint16),
		IT8857:    map[uint8]uint8{0xB0: 0x00, 0xB1: 0x01},
		ACOKDelay: 400 * time.Millisecond,
		remMAh:    3820.0,
		smoothMA:  -1190.0,
		started:   time.Now(),
	}
	m.SetScenario(scenario)
	return m
}

func packU16LE(mem map[uint16]uint8, addr uint16, val uint16) {
	mem[addr] = uint8(val & 0xFF)
	mem[addr+1] = uint8((val >> 8) & 0xFF)
}

func (m *MockECBus) SetScenario(scenario string) {
	m.Scenario = scenario
	m.BrownoutMA = 0
	m.hasGPD0OnAt = false
	for k, v := range SignatureExpected {
		m.Mem[k] = v
	}
	defaults := map[uint16]uint8{
		0x200D: 0xC3,
		0x1600: 0x04, 0x1601: 0x90, 0x1602: 0xFE, 0x1603: 0xFE,
		0x1604: 0x7E, // GPD0=0
		0x1605: 0x9F, // PDIN# active (bit5=0)
		0x1606: 0xDF, 0x1607: 0x47, 0x1608: 0x7F, 0x1609: 0xB9,
		0x160A: 0xFF, // PD_INT# high
		0x160B: 0x00, 0x160C: 0x00, 0x160D: 0x5F, 0x1628: 0x40,
		0x0308: 0x08, 0x030E: 0x00, 0x035E: 0x00, 0x03B7: 0x02, 0x03BD: 0x00,
		0x0751: 0x01, 0x0754: 0x00, 0x0794: 0x80,
		0x05B1: 0, 0x05B2: 0, 0x05B3: 0, 0x05B4: 0, 0x05B5: 0, 0x05B7: 0,
		0x05BF: 0, 0x05C0: 0, 0x05C1: 0, 0x05C2: 0, 0x05C3: 0,
		0x0A90: 0, 0x0A91: 0, 0x0A92: 0, 0x0A93: 0,
		0x0344: 0x43, 0x0345: 0x00,
	}
	for k, v := range defaults {
		m.Mem[k] = v
	}
	packU16LE(m.Mem, 0x036A, 5845)
	packU16LE(m.Mem, 0x036C, 4630)

	m.ISL = map[uint8]uint16{
		ISLRegMfrID: ISLMfrIDExpected,
		ISLRegDevID: ISLDevIDExpected,
		0x14: 0x0000, 0x15: 0x4228, 0x37: 0x0040, 0x38: 0x0601,
		0x39: 0x0064, 0x3A: 0x0006, 0x3B: 0x17C0, 0x3C: 0xA240,
		0x3D: 0x022A, 0x3E: 0x2E00, 0x3F: 0x0200, 0x47: 0x1280,
		0x48: 0x3200, 0x4B: 0x0C00, 0x4C: 0xC080, 0x4D: 0x0116,
		0x4E: 0x0000,
	}
	m.IT8857 = map[uint8]uint8{0xB0: 0x00, 0xB1: 0x01}

	switch scenario {
	case "qc_5v":
		m.SourceV = 5.0
		m.BaseLoadW = 19.5
	case "qc_brownout":
		m.SourceV = 5.0
		m.BaseLoadW = 22.0
		m.BrownoutMA = 2100
	case "pps_11v":
		m.SourceV = 11.0
		m.BaseLoadW = 18.0
		m.Mem[0x0794] = 0xC1
		// SPR PPS APDO 3.3-11.0V / 4.5A = 0xC0DC215A (big-endian in XRAM[0x0A90..0x0A93])
		m.Mem[0x0A90], m.Mem[0x0A91], m.Mem[0x0A92], m.Mem[0x0A93] = 0xC0, 0xDC, 0x21, 0x5A
		m.IT8857[0xB1] = 0x0F
	case "pd_low_20w":
		m.SourceV = 9.0
		m.BaseLoadW = 14.0
		m.Mem[0x0794] = 0xC1
		m.Mem[0x1604] = 0x7F
		m.Mem[0x03B7] = 0x06
		m.Mem[0x03BD] = 0x06
		m.Mem[0x035E] = 0x01
		m.Mem[0x05B7] = 2
		m.Mem[0x05BF] = 20
		m.Mem[0x05B1] = 20
		m.Mem[0x05B2], m.Mem[0x05B3] = uint8(9000>>8), uint8(9000&0xFF)
		m.Mem[0x05B4], m.Mem[0x05B5] = uint8(2220>>8), uint8(2220&0xFF)
		m.ISL[0x14] = 600
		m.ISL[0x3A] = 0xC026
		m.ISL[0x3F] = 0x0200
		m.ISL[0x4D] = 0x4536
		m.IT8857[0xB1] = 0x0F
	case "pd_100w":
		m.SourceV = 20.0
		m.BaseLoadW = 24.0
		m.Mem[0x0794] = 0xC1
		m.Mem[0x1604] = 0xFF
		m.Mem[0x03B7] = 0x06
		m.Mem[0x03BD] = 0x12
		m.Mem[0x05B7] = 2
		m.Mem[0x05BF] = 100
		m.Mem[0x05B1] = 100
		m.Mem[0x05B2], m.Mem[0x05B3] = uint8(20000>>8), uint8(20000&0xFF)
		m.Mem[0x05B4], m.Mem[0x05B5] = uint8(5000>>8), uint8(5000&0xFF)
		m.ISL[0x14] = 0x1280
		m.ISL[0x3A] = 0xC046
		m.ISL[0x3F] = 0x1228
		m.ISL[0x47] = 0x1900
		m.ISL[0x4D] = 0x4556
		m.IT8857[0xB1] = 0x0F
	case "barrel":
		m.SourceV = 20.0
		m.BaseLoadW = 28.0
		m.Mem[0x1605] = 0xBF
		m.Mem[0x0794] = 0x00
		m.Mem[0x03BD] = 0x01
		m.IT8857[0xB1] = 0x00
	case "battery":
		m.SourceV = 0.0
		m.BaseLoadW = 15.0
		m.Mem[0x1605] = 0xBF
		m.Mem[0x0794] = 0x00
		m.Mem[0x0344] = 0x42
		m.IT8857[0xB1] = 0x00
	default:
		m.SourceV = 5.0
		m.BaseLoadW = 19.5
	}
	m.TickPhysics(0)
}

func (m *MockECBus) TickPhysics(dtSec float64) {
	t := time.Since(m.started).Seconds()
	ripple := 0.9*math.Sin(t*0.55) + 0.4*math.Cos(t*1.3)
	gpd0 := (m.Mem[0x1604] & 1) != 0
	if gpd0 && m.hasGPD0OnAt && (m.ISL[0x4D]&ISLInfo2ACOKBit) == 0 {
		if time.Since(m.gpd0OnAt) >= m.ACOKDelay {
			if m.BrownoutMA == 0 || int(m.ISL[0x3F]&0x1FFC) < m.BrownoutMA {
				m.ISL[0x3A] = 0xC026
				if m.SourceV < 16.0 {
					m.ISL[0x4D] = 0x4536
				} else {
					m.ISL[0x4D] = 0x4556
				}
			}
		}
	}
	acok := (m.ISL[0x4D] & ISLInfo2ACOKBit) != 0
	var inputW float64
	if m.Scenario == "barrel" {
		inputW = 62.0
	} else if gpd0 && acok {
		eff := 0.94
		if m.SourceV <= 5.5 {
			eff = 0.89
		}
		inputW = m.SourceV * (float64(m.ISL[0x3F]&0x1FFC) / 1000.0) * eff
	}
	loadW := math.Max(6.0, m.BaseLoadW+ripple)
	rawNetW := inputW - loadW
	if rawNetW > 0 && m.Scenario != "barrel" {
		maxChgW := (float64(m.ISL[0x14]&0x1FFC) / 1000.0) * 16.1
		if rawNetW > maxChgW {
			rawNetW = maxChgW
		}
	}
	baseOCV := 15100.0 + (m.remMAh/4630.0)*1200.0
	instMA := (rawNetW * 1000.0) / 15.6
	m.smoothMA = m.smoothMA*0.65 + instMA*0.35
	volt := int(math.Max(13200, math.Min(17200, baseOCV+instMA*0.085)))
	if dtSec > 0 {
		m.remMAh = math.Max(300, math.Min(4630, m.remMAh+(instMA*dtSec)/3600.0))
	}
	packU16LE(m.Mem, 0x0346, uint16(int16(math.Round(m.smoothMA))))
	packU16LE(m.Mem, 0x0348, uint16(math.Round(m.remMAh)))
	packU16LE(m.Mem, 0x034A, uint16(volt))
}

func (m *MockECBus) Read8(addr uint16) (uint8, error) {
	return m.Mem[addr], nil
}

func (m *MockECBus) Write8(addr uint16, val uint8) error {
	m.Mem[addr] = val
	if addr == 0x05BF {
		w := m.Mem[0x05BF]
		if w > 0 && m.Mem[0x05B7] == 0 {
			m.Mem[0x05B1] = w
			m.Mem[0x05B2] = m.Mem[0x05C0]
			m.Mem[0x05B3] = m.Mem[0x05C1]
			m.Mem[0x05B4] = m.Mem[0x05C2]
			m.Mem[0x05B5] = m.Mem[0x05C3]
			m.Mem[0x05B7] = 2
			m.Mem[0x1604] |= 0x01
			m.Mem[0x03B7] = 0x06
			if w < 45 {
				m.Mem[0x03BD] = 0x06
				m.Mem[0x035E] = 0x01
				m.ISL[0x3F] = 0x0200
				m.ISL[0x14] = 600
			} else {
				m.Mem[0x03BD] = 0x12
				m.Mem[0x035E] = 0x00
				m.ISL[0x3F] = 0x0850
				m.ISL[0x14] = 2400
			}
			m.ISL[0x3A] = 0x0006
			m.ISL[0x4D] = 0x0116
			m.gpd0OnAt = time.Now()
			m.hasGPD0OnAt = true
		} else if w == 0 && m.Mem[0x05B7] == 2 {
			m.Mem[0x05B1] = 0
			m.Mem[0x05B7] = 0
			m.Mem[0x1604] &= 0xFE
			m.Mem[0x03B7] = 0x02
			m.Mem[0x03BD] = 0x00
			m.Mem[0x035E] = 0x00
			m.ISL[0x3F] = 0x0200
			m.ISL[0x14] = 0x0000
			m.ISL[0x4B] = 0x0C00
			m.ISL[0x3A] = 0x0006
			m.ISL[0x4D] = 0x0116
			m.hasGPD0OnAt = false
		}
	}
	return nil
}

func (m *MockECBus) SMBus4ReadWord(addr8, reg uint8) (uint16, uint8, bool, error) {
	if addr8 != ISL9238Addr8 {
		return 0, 0x04, false, nil
	}
	if reg == ISLRegInfo2 {
		m.TickPhysics(0)
	}
	if reg == ISLRegInfo1 && m.DynamicVindpm && (m.ISL[ISLRegControl0]&ISLC0DisableVregBit) == 0 {
		aclA := float64(m.ISL[ISLRegACL1]&0x1FFC) / 1000.0
		vbusMV := (m.SourceV - aclA*m.VbusDroopOhm) * 1000.0
		vindpmMV := float64((m.ISL[ISLRegVINDPM]>>8)&0x3F) * 341.33
		info1 := m.ISL[ISLRegInfo1]
		if vbusMV <= vindpmMV {
			info1 |= ISLInfo1VindpmActBit
		} else {
			info1 &^= ISLInfo1VindpmActBit
		}
		return info1, 0x02, true, nil
	}
	return m.ISL[reg], 0x02, true, nil
}

func (m *MockECBus) SMBus4WriteWord(addr8, reg uint8, val uint16) (uint8, bool, error) {
	if addr8 != ISL9238Addr8 {
		return 0x04, false, nil
	}
	m.ISL[reg] = val
	if reg == ISLRegACL1 && m.BrownoutMA > 0 {
		if int(val&0x1FFC) >= m.BrownoutMA {
			m.ISL[0x4D] &^= ISLInfo2ACOKBit
			m.ISL[0x3A] = 0x0006
		} else if (m.Mem[0x1604] & 1) != 0 {
			m.ISL[0x4D] |= ISLInfo2ACOKBit
			m.ISL[0x3A] = 0xC026
		}
	}
	return 0x02, true, nil
}

func (m *MockECBus) SMBus4ReadByte(addr8, reg uint8) (uint8, uint8, bool, error) {
	if addr8 != IT8857Addr8 {
		return 0, 0x04, false, nil
	}
	return m.IT8857[reg], 0x02, true, nil
}

func (m *MockECBus) SMBus4WriteByte(addr8, reg, val uint8) (uint8, bool, error) {
	if addr8 != IT8857Addr8 {
		return 0x04, false, nil
	}
	m.IT8857[reg] = val
	if reg == IT8857RegVendorWCInt && (val&0x01) != 0 {
		m.IT8857[IT8857RegVendorInt] &^= IT8857AlertVDMBit
		m.Mem[0x160A] |= 0x02 // PD_INT# returns high
	}
	return 0x02, true, nil
}

func (m *MockECBus) Close() error { return nil }
