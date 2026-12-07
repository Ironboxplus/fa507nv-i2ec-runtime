#!/usr/bin/env python3
"""FA507NV USB-C Low-Power / PPS / QC 5V Runtime Hot-Patch & Controlled Test Tool.

Architecture (verified by Ghidra 12.2 disassembly of FA507NV.318 EC + live SMBus4/I2EC reads):
  1. Transport: IT5570 Depth-2 I2EC (D2ADR=0x2E, D2DAT=0x2F) via signed PawnIO LpcIO.bin.
     - Verified on FA507NV.318: SPCTRL1 (0x200D) = 0xC3 (I2EC RW enabled by stock boot table 0x5757).
     - Zero contention with Windows ACPI.sys (never touches 0x62/0x66).
  2. Native State-Machine Trigger:
     - Stock EC pd_read_entry(0) skips IT8857 polling when PD_INT# (0x160A bit1) is high.
     - Writing a soft-start budget (0x05C0..0x05C3, 0x05BF=15W) triggers stock EC pd_state_machine
       (0x1BE64) to natively assert GPD0 (0x1604 bit0 -> PU5702 + PQ5701), soft-start ISL9238C
       at 0x3F=0x0200 (512 mA), set 0x03B7 bit2 (so EC stops overwriting 0x3F), and unlock 0x14.
     - Unplugging asserts PD_INT# low, so stock EC natively clears 0x05BF and turns off GPD0.
  3. Safe Current Ramp + Hardware VINDPM Guard:
     - Temporarily sets EC's native SMBus4 quiesce bit (0x030E bit1, always restored in finally)
       to verify ISL9238C (0x12, MfrID=0x0049, DevID=0x000C) ACOK (0x4D bit14), configure
       VINDPM (0x4B), and smoothly ramp AdapterCurrentLimit1 (0x3F, 1 mA/LSB at 20 mOhm PR3049)
       up to target current while checking ACOK after every step.

Safety guarantees:
  - Fail-closed if 9-byte IT5570 H2RAM signature or ISL9238C ID mismatches.
  - Yields immediately if barrel AC (0x03BD bit0) or standard >=45W PD (0x05B1>=45) is active.
  - Requires hardware PDIN# active (0x1605 bit5 == 0 -> VBUS >= 4.73V & Sink role) AND
    IT8857 Port B connected & not sourcing ((0x0794 & 0x88) == 0x80).
  - Never disables OVP, OCP, UVLO, OTP, or ROLE_RESULT# anti-backfeed interlock.
  - Always restores original state in --test mode and on Ctrl+C in --daemon mode.
"""

from __future__ import annotations

import argparse
import ctypes
import json
import signal
import subprocess
import sys
import time
from dataclasses import dataclass, field
from pathlib import Path
from typing import Protocol

from probe_ec_i2ec_d2 import (
    DEFAULT_LIB,
    DEFAULT_LPCIO,
    SIGNATURE_EXPECTED,
    PawnIOClient,
)

# Verified SMBus Channel 4 (MBCLK4/MBDATA4 -> ISL9238C 0x12, IT8857 0x98) from ec-code-318.bin @ 0x278F
SMBUS4_HOSTA = 0x1CA0
SMBUS4_HOCTL = 0x1CA1
SMBUS4_HOCMD = 0x1CA2
SMBUS4_TRASLA = 0x1CA3
SMBUS4_D0REG = 0x1CA4
SMBUS4_D1REG = 0x1CA6

EC_SMBUS4_PAUSE_ADDR = 0x030E
EC_SMBUS4_PAUSE_BIT = 0x02

ISL9238_ADDR8 = 0x12
IT8857_ADDR8 = 0x98
ISL9238_REG_CHG_CUR = 0x14
ISL9238_REG_MAX_VSYS = 0x15
ISL9238_REG_INFO1 = 0x3A
ISL9238_REG_ACL2 = 0x3B
ISL9238_REG_ACL1 = 0x3F
ISL9238_REG_ACPROCHOT = 0x47
ISL9238_REG_VINDPM = 0x4B
ISL9238_REG_INFO2 = 0x4D
ISL9238_REG_MFR_ID = 0xFE
ISL9238_REG_DEV_ID = 0xFF
ISL9238_DIAG_REGS = (
    0x14, 0x15, 0x37, 0x38, 0x39, 0x3A, 0x3B, 0x3C,
    0x3D, 0x3E, 0x3F, 0x47, 0x48, 0x4B, 0x4C, 0x4D, 0x4E,
)

ISL9238_MFR_ID_EXPECTED = 0x0049
ISL9238_DEV_ID_EXPECTED = 0x000C
ISL9238_INFO2_ACOK_BIT = 1 << 14

HARD_MAX_MA = 4500  # Board PR3049 / 100W cap is 4648 mA; stay below it.
SOFT_START_WATTS = 15
SOFT_START_MV = 5000
SOFT_START_MA = 1500

PROFILES: dict[str, dict[str, int]] = {
    "5v": {"target_ma": 1800, "vindpm_mv": 4440},
    "5v-3a": {"target_ma": 2800, "vindpm_mv": 4440},
    "9v": {"target_ma": 2000, "vindpm_mv": 8190},
    "12v": {"target_ma": 2000, "vindpm_mv": 10920},
    "pps-11v": {"target_ma": 3800, "vindpm_mv": 9500},
}


def _read_u16_le_stable(bus: ECBusProtocol, addr_lo: int) -> int:
    lo = bus.read8(addr_lo)
    hi = bus.read8(addr_lo + 1)
    lo2 = bus.read8(addr_lo)
    hi2 = bus.read8(addr_lo + 1)
    if hi != hi2:
        lo, hi = lo2, hi2
    return (hi << 8) | lo


def read_ec_battery(bus: ECBusProtocol) -> dict[str, int | float | bool]:
    """Read signed smart-battery telemetry directly from EC ACPI RAM (0x0344..0x034B, <1 ms).

    Verified against live FA507NV.318 WMI BatteryStatus & DSDT UPBS():
      0x0344 bit0 = ACIN flag
      0x0346..0x0347 = MBCT (signed int16 LE, mA; negative = discharging, positive = charging)
      0x0348..0x0349 = RCAP (uint16 LE, remaining capacity in mAh)
      0x034A..0x034B = MBVT (uint16 LE, voltage in mV)
    """
    acin_flag = bool(bus.read8(0x0344) & 0x01)
    raw_cur = _read_u16_le_stable(bus, 0x0346)
    cur_ma = raw_cur - 0x10000 if (raw_cur & 0x8000) else raw_cur
    rem_mah = _read_u16_le_stable(bus, 0x0348)
    volt_mv = _read_u16_le_stable(bus, 0x034A)
    net_w = round((cur_ma * volt_mv) / 1_000_000.0, 2)
    return {
        "acin_flag": acin_flag,
        "current_ma": cur_ma,
        "rem_mah": rem_mah,
        "voltage_mv": volt_mv,
        "net_w": net_w,
    }


class ECBusProtocol(Protocol):
    def read8(self, addr: int) -> int: ...
    def write8(self, addr: int, val: int) -> None: ...
    def smbus4_read_word(self, addr8: int, reg: int) -> tuple[int | None, int]: ...
    def smbus4_write_word(self, addr8: int, reg: int, val: int) -> tuple[bool, int]: ...


class IT5570LiveBus:
    """Verified Depth-2 I2EC + SMBus4 bus via signed PawnIO LpcIO.bin."""

    def __init__(self, client: PawnIOClient, sio_base: int = 0x2E) -> None:
        self.client = client
        self.client.call("ioctl_select_slot", [0 if sio_base == 0x2E else 1])

    def read8(self, addr: int) -> int:
        self.client.call("ioctl_superio_outb", [0x2E, 0x11])
        self.client.call("ioctl_superio_outb", [0x2F, (addr >> 8) & 0xFF])
        self.client.call("ioctl_superio_outb", [0x2E, 0x10])
        self.client.call("ioctl_superio_outb", [0x2F, addr & 0xFF])
        self.client.call("ioctl_superio_outb", [0x2E, 0x12])
        return self.client.call("ioctl_superio_inb", [0x2F], 1)[0] & 0xFF

    def write8(self, addr: int, val: int) -> None:
        self.client.call("ioctl_superio_outb", [0x2E, 0x11])
        self.client.call("ioctl_superio_outb", [0x2F, (addr >> 8) & 0xFF])
        self.client.call("ioctl_superio_outb", [0x2E, 0x10])
        self.client.call("ioctl_superio_outb", [0x2F, addr & 0xFF])
        self.client.call("ioctl_superio_outb", [0x2E, 0x12])
        self.client.call("ioctl_superio_outb", [0x2F, val & 0xFF])

    def _smbus4_wait_idle(self, timeout_s: float = 0.05) -> None:
        deadline = time.perf_counter() + timeout_s
        while time.perf_counter() < deadline:
            if (self.read8(SMBUS4_HOSTA) & 0x01) == 0:
                return
            time.sleep(0.001)
        raise TimeoutError(f"SMBus4 busy (HOSTA={self.read8(SMBUS4_HOSTA):#x})")

    def _smbus4_wait_done(self, timeout_s: float = 0.05) -> int:
        deadline = time.perf_counter() + timeout_s
        while time.perf_counter() < deadline:
            st = self.read8(SMBUS4_HOSTA)
            if st & 0x7E:
                self.write8(SMBUS4_HOSTA, 0xFE)
                return st
            time.sleep(0.001)
        st = self.read8(SMBUS4_HOSTA)
        self.write8(SMBUS4_HOSTA, 0xFE)
        raise TimeoutError(f"SMBus4 transfer timeout (HOSTA={st:#x})")

    def _release_smbus4_pause(self, fallback_030e: int) -> None:
        try:
            cur = self.read8(EC_SMBUS4_PAUSE_ADDR)
        except Exception:
            cur = fallback_030e
        self.write8(EC_SMBUS4_PAUSE_ADDR, cur & (~EC_SMBUS4_PAUSE_BIT & 0xFF))

    def smbus4_read_word(self, addr8: int, reg: int) -> tuple[int | None, int]:
        orig_030e = self.read8(EC_SMBUS4_PAUSE_ADDR)
        self.write8(EC_SMBUS4_PAUSE_ADDR, orig_030e | EC_SMBUS4_PAUSE_BIT)
        time.sleep(0.006)
        try:
            self._smbus4_wait_idle()
            self.write8(SMBUS4_HOSTA, 0xFE)
            self.write8(SMBUS4_TRASLA, (addr8 & 0xFE) | 0x01)
            self.write8(SMBUS4_HOCMD, reg & 0xFF)
            self.write8(SMBUS4_HOCTL, 0x4C)
            st = self._smbus4_wait_done()
            if st & 0x7C:
                return None, st
            lo = self.read8(SMBUS4_D0REG)
            hi = self.read8(SMBUS4_D1REG)
            return (hi << 8) | lo, st
        finally:
            self._release_smbus4_pause(orig_030e)

    def smbus4_read_byte(self, addr8: int, reg: int) -> tuple[int | None, int]:
        orig_030e = self.read8(EC_SMBUS4_PAUSE_ADDR)
        self.write8(EC_SMBUS4_PAUSE_ADDR, orig_030e | EC_SMBUS4_PAUSE_BIT)
        time.sleep(0.006)
        try:
            self._smbus4_wait_idle()
            self.write8(SMBUS4_HOSTA, 0xFE)
            self.write8(SMBUS4_TRASLA, (addr8 & 0xFE) | 0x01)
            self.write8(SMBUS4_HOCMD, reg & 0xFF)
            self.write8(SMBUS4_HOCTL, 0x48)  # START | BYTE_DATA
            st = self._smbus4_wait_done()
            if st & 0x7C:
                return None, st
            return self.read8(SMBUS4_D0REG), st
        finally:
            self._release_smbus4_pause(orig_030e)

    def smbus4_write_word(self, addr8: int, reg: int, val: int) -> tuple[bool, int]:
        orig_030e = self.read8(EC_SMBUS4_PAUSE_ADDR)
        self.write8(EC_SMBUS4_PAUSE_ADDR, orig_030e | EC_SMBUS4_PAUSE_BIT)
        time.sleep(0.006)
        try:
            self._smbus4_wait_idle()
            self.write8(SMBUS4_HOSTA, 0xFE)
            self.write8(SMBUS4_TRASLA, addr8 & 0xFE)  # bit0=0 -> WRITE
            self.write8(SMBUS4_HOCMD, reg & 0xFF)
            self.write8(SMBUS4_D0REG, val & 0xFF)
            self.write8(SMBUS4_D1REG, (val >> 8) & 0xFF)
            self.write8(SMBUS4_HOCTL, 0x4C)  # START | WORD_DATA
            st = self._smbus4_wait_done()
            return (st & 0x7C) == 0, st
        finally:
            self._release_smbus4_pause(orig_030e)


def encode_acl1_ma(ma: int) -> int:
    """Encode mA for ISL9238C AdapterCurrentLimit1 (0x3F) at 20 mOhm PR3049 (bits[12:2], 4 mA step)."""
    clamped = max(256, min(ma, HARD_MAX_MA))
    return clamped & 0x1FFC


def encode_vindpm_mv(mv: int) -> int:
    """Encode mV for ISL9238C InputVoltage (0x4B): bits[13:8] * 341.33 mV (min 0x0C00 ~4096 mV)."""
    steps = round(mv / 341.33)
    steps = max(12, min(steps, 54))  # 4.1V .. 18.4V
    return (steps & 0x3F) << 8


@dataclass
class ECState:
    sig_ok: bool
    spctrl1: int
    gpd0: bool
    pdin_active: bool
    pd_int_high: bool
    it8857_present: bool
    barrel_ac: bool
    chg_disabled: bool
    port_b: int
    state_05b7: int
    neg_w: int
    act_w: int
    act_mv: int
    act_ma: int
    flags_03b7: int

    @property
    def port_b_sink_connected(self) -> bool:
        # 0x81 = non-PD sink connected; 0xC1 = PD sink connected; bit3 = sourcing/OTG
        return (self.port_b & 0x88) == 0x80

    @property
    def hardware_safe_to_patch(self) -> bool:
        return (
            self.sig_ok
            and (self.spctrl1 & 0x03) == 0x03
            and self.it8857_present
            and not self.barrel_ac
            and not self.chg_disabled
            and self.pdin_active
            and self.port_b_sink_connected
        )


def read_ec_state(bus: ECBusProtocol) -> ECState:
    sig_ok = all(bus.read8(a) == exp for a, exp in SIGNATURE_EXPECTED.items())
    spctrl1 = bus.read8(0x200D)
    gpd = bus.read8(0x1604)
    gpe = bus.read8(0x1605)
    gpj = bus.read8(0x160A)
    r0308 = bus.read8(0x0308)
    r03b7 = bus.read8(0x03B7)
    r03bd = bus.read8(0x03BD)
    r0754 = bus.read8(0x0754)
    r0794 = bus.read8(0x0794)
    r05b1 = bus.read8(0x05B1)
    r05b2 = bus.read8(0x05B2)
    r05b3 = bus.read8(0x05B3)
    r05b4 = bus.read8(0x05B4)
    r05b5 = bus.read8(0x05B5)
    r05b7 = bus.read8(0x05B7)
    r05bf = bus.read8(0x05BF)
    return ECState(
        sig_ok=sig_ok,
        spctrl1=spctrl1,
        gpd0=bool(gpd & 0x01),
        pdin_active=(gpe & 0x20) == 0,
        pd_int_high=bool(gpj & 0x02),
        it8857_present=bool(r0308 & 0x08),
        barrel_ac=bool(r03bd & 0x01),
        chg_disabled=bool(r0754 & 0x40),
        port_b=r0794,
        state_05b7=r05b7,
        neg_w=r05bf,
        act_w=r05b1,
        act_mv=(r05b2 << 8) | r05b3,
        act_ma=(r05b4 << 8) | r05b5,
        flags_03b7=r03b7,
    )


@dataclass
class HotfixController:
    bus: ECBusProtocol
    target_ma: int = 1800
    vindpm_mv: int = 4440  # ~0x0D00 -> safe for 5V chargers without brownout
    ramp_step_ma: int = 256
    ramp_delay_s: float = 0.25
    acok_wait_s: float = 3.0
    acok_poll_s: float = 0.25
    sleep_fn: callable = time.sleep
    active_injected: bool = False
    applied_acl1_ma: int = 0
    learned_cap_ma: int | None = None
    history: list[str] = field(default_factory=list)

    def verify_charger_ic(self) -> tuple[bool, int | None, int | None]:
        mfr, _ = self.bus.smbus4_read_word(ISL9238_ADDR8, ISL9238_REG_MFR_ID)
        dev, _ = self.bus.smbus4_read_word(ISL9238_ADDR8, ISL9238_REG_DEV_ID)
        return (mfr == ISL9238_MFR_ID_EXPECTED and dev == ISL9238_DEV_ID_EXPECTED), mfr, dev

    def read_charger_status(self) -> dict:
        info1, _ = self.bus.smbus4_read_word(ISL9238_ADDR8, ISL9238_REG_INFO1)
        info2, _ = self.bus.smbus4_read_word(ISL9238_ADDR8, ISL9238_REG_INFO2)
        acl1, _ = self.bus.smbus4_read_word(ISL9238_ADDR8, ISL9238_REG_ACL1)
        chg, _ = self.bus.smbus4_read_word(ISL9238_ADDR8, ISL9238_REG_CHG_CUR)
        vindpm, _ = self.bus.smbus4_read_word(ISL9238_ADDR8, ISL9238_REG_VINDPM)
        return {
            "info1": f"{info1:#06x}" if info1 is not None else None,
            "info2": f"{info2:#06x}" if info2 is not None else None,
            "acok": bool(info2 & ISL9238_INFO2_ACOK_BIT) if info2 is not None else False,
            "state_bits": ((info2 >> 5) & 0x7) if info2 is not None else -1,
            "acl1_ma": (acl1 & 0x1FFC) if acl1 is not None else None,
            "chg_cur_ma": (chg & 0x1FFC) if chg is not None else None,
            "vindpm": f"{vindpm:#06x}" if vindpm is not None else None,
        }

    def read_diagnostic_dump(self) -> dict:
        isl_regs: dict[str, dict[str, str | None]] = {}
        for r in ISL9238_DIAG_REGS:
            val, st = self.bus.smbus4_read_word(ISL9238_ADDR8, r)
            isl_regs[f"{r:#04x}"] = {
                "val": f"{val:#06x}" if val is not None else None,
                "hosta": f"{st:#04x}",
            }
        it8857_regs: dict[str, dict[str, str | None]] = {}
        read_byte = getattr(self.bus, "smbus4_read_byte", None)
        if callable(read_byte):
            for r in (0xB0, 0xB1):
                val, st = read_byte(IT8857_ADDR8, r)
                it8857_regs[f"{r:#04x}"] = {
                    "val": f"{val:#04x}" if val is not None else None,
                    "hosta": f"{st:#04x}",
                }
        gpios = {f"{a:#06x}": f"{self.bus.read8(a):#04x}" for a in list(range(0x1600, 0x160E)) + [0x1628]}
        ec_flags = {
            f"{a:#06x}": f"{self.bus.read8(a):#04x}"
            for a in (0x035E, 0x03B7, 0x03BD, 0x0751, 0x0754, 0x0794, 0x05B1, 0x05B7, 0x05BF)
        }
        acpi_03 = [f"{self.bus.read8(a):02x}" for a in range(0x0344, 0x034E)]
        acpi_04 = [f"{self.bus.read8(a):02x}" for a in range(0x0444, 0x044E)]
        return {
            "isl9238c": isl_regs,
            "it8857": it8857_regs,
            "gpios": gpios,
            "ec_flags": ec_flags,
            "ram_0344_034d": " ".join(acpi_03),
            "ram_0444_044d": " ".join(acpi_04),
        }

    def revert(self, reason: str) -> None:
        """Cleanly revert injected budget so stock EC pd_turn_off_sink turns off GPD0 and resets ISL9238C."""
        if self.active_injected:
            self.bus.write8(0x05BF, 0)
            self.bus.write8(0x05C0, 0)
            self.bus.write8(0x05C1, 0)
            self.bus.write8(0x05C2, 0)
            self.bus.write8(0x05C3, 0)
            self.active_injected = False
            self.applied_acl1_ma = 0
            self.history.append(f"revert:{reason}")
            self.sleep_fn(0.15)
        elif self.applied_acl1_ma > 0:
            # For boosted fixed <45W PD, restore stock 0x0200 (512 mA)
            self.bus.smbus4_write_word(ISL9238_ADDR8, ISL9238_REG_ACL1, 0x0200)
            self.bus.smbus4_write_word(ISL9238_ADDR8, ISL9238_REG_VINDPM, 0x0C00)
            self.applied_acl1_ma = 0
            self.history.append(f"revert_acl1:{reason}")

    def _ramp_acl1(self, target_ma: int, vindpm_mv: int, start_ma: int = 512) -> tuple[bool, int, list[dict]]:
        """Set VINDPM first, then smoothly ramp ISL9238C 0x3F checking ACOK at every step."""
        trace: list[dict] = []
        vindpm_code = encode_vindpm_mv(vindpm_mv)
        ok, _ = self.bus.smbus4_write_word(ISL9238_ADDR8, ISL9238_REG_VINDPM, vindpm_code)
        if not ok:
            self.history.append("vindpm_write_failed")
            return False, 0, trace

        effective_target = min(target_ma, self.learned_cap_ma) if self.learned_cap_ma is not None else target_ma
        goal = encode_acl1_ma(effective_target)
        cur = encode_acl1_ma(start_ma)
        if goal <= cur:
            ok, _ = self.bus.smbus4_write_word(ISL9238_ADDR8, ISL9238_REG_ACL1, goal)
            if not ok:
                self.history.append(f"acl1_write_fail:{goal}")
                return False, cur, trace
            self.applied_acl1_ma = goal
            self.history.append(f"set_acl1:{goal}mA:vindpm={vindpm_code:#06x}")
            return True, goal, trace
        last_good = cur
        while cur < goal:
            nxt = min(cur + self.ramp_step_ma, goal)
            code = encode_acl1_ma(nxt)
            ok, _ = self.bus.smbus4_write_word(ISL9238_ADDR8, ISL9238_REG_ACL1, code)
            if not ok:
                self.history.append(f"acl1_write_fail:{code}")
                break
            rb, _ = self.bus.smbus4_read_word(ISL9238_ADDR8, ISL9238_REG_ACL1)
            if rb is None or (rb & 0x1FFC) != code:
                self.history.append(f"acl1_rb_mismatch:{code}!={rb}")
                break
            self.sleep_fn(self.ramp_delay_s)
            info1, _ = self.bus.smbus4_read_word(ISL9238_ADDR8, ISL9238_REG_INFO1)
            info2, _ = self.bus.smbus4_read_word(ISL9238_ADDR8, ISL9238_REG_INFO2)
            acok = bool(info2 & ISL9238_INFO2_ACOK_BIT) if info2 is not None else False
            ebat = read_ec_battery(self.bus)
            trace.append({
                "acl1_ma": code,
                "acok": acok,
                "info1": f"{info1:#06x}" if info1 is not None else None,
                "info2": f"{info2:#06x}" if info2 is not None else None,
                "bat_ma": ebat["current_ma"],
                "bat_mv": ebat["voltage_mv"],
                "net_w": ebat["net_w"],
            })
            if not acok:
                # Brownout/OCP detected: immediately step back and latch safe ceiling until unplug
                self.bus.smbus4_write_word(ISL9238_ADDR8, ISL9238_REG_ACL1, encode_acl1_ma(last_good))
                self.learned_cap_ma = last_good
                self.history.append(f"brownout_backoff:{nxt}->{last_good}")
                self.applied_acl1_ma = last_good
                return False, last_good, trace
            last_good = code
            cur = nxt

        self.applied_acl1_ma = last_good
        self.history.append(f"ramped:{last_good}mA:vindpm={vindpm_code:#06x}")
        return True, last_good, trace

    def apply_live_limits(self, target_ma: int, vindpm_mv: int) -> dict:
        """Update target_ma/vindpm_mv and smoothly adjust ISL9238C in-place if already active."""
        self.target_ma = max(256, min(int(target_ma), HARD_MAX_MA))
        self.vindpm_mv = max(4096, min(int(vindpm_mv), 18432))
        if not (self.active_injected or self.applied_acl1_ma > 0):
            self.history.append(f"config_updated:{self.target_ma}mA:{self.vindpm_mv}mV")
            return {"applied_now": False, "final_acl1_ma": self.applied_acl1_ma, "ramped_ok": True, "ramp_trace": []}
        st = read_ec_state(self.bus)
        if not st.hardware_safe_to_patch or not st.gpd0:
            self.revert("unsafe_on_reapply")
            return {"applied_now": False, "final_acl1_ma": 0, "ramped_ok": False, "ramp_trace": []}
        goal = self.target_ma
        if not self.active_injected and st.act_ma >= 1000:
            goal = min(goal, int(st.act_ma * 0.90))
        start_ma = self.applied_acl1_ma if self.applied_acl1_ma >= 256 else 512
        ok, final_ma, trace = self._ramp_acl1(goal, self.vindpm_mv, start_ma=start_ma)
        return {"applied_now": True, "final_acl1_ma": final_ma, "ramped_ok": ok, "ramp_trace": trace}

    def clear_learned_cap(self) -> None:
        if self.learned_cap_ma is not None:
            self.history.append(f"clear_cap:{self.learned_cap_ma}")
            self.learned_cap_ma = None

    def step(self) -> dict:
        st = read_ec_state(self.bus)
        if not st.hardware_safe_to_patch:
            if self.active_injected or self.applied_acl1_ma > 0:
                self.revert("unsafe_or_unplugged")
            if not st.pdin_active or not st.port_b_sink_connected:
                self.learned_cap_ma = None
            return {"action": "idle_unsafe_or_barrel", "ec": st.__dict__}

        # Case 1: Standard high-power PD (>=45W) already working natively -> never interfere!
        if st.state_05b7 == 2 and st.act_w >= 45 and not self.active_injected:
            return {"action": "passthrough_high_power_pd", "ec": st.__dict__}

        # Case 2: Cut-off PPS or Non-PD (QC/5V) -> EC zeroed budget & turned off GPD0!
        if st.neg_w == 0 and st.state_05b7 == 0 and not st.gpd0:
            # Soft-start via EC native state machine (0x1BE64) at 15W (sets 0x3F=512mA first!)
            self.bus.write8(0x05C0, (SOFT_START_MV >> 8) & 0xFF)
            self.bus.write8(0x05C1, SOFT_START_MV & 0xFF)
            self.bus.write8(0x05C2, (SOFT_START_MA >> 8) & 0xFF)
            self.bus.write8(0x05C3, SOFT_START_MA & 0xFF)
            self.bus.write8(0x05BF, SOFT_START_WATTS)
            self.active_injected = True
            self.history.append("inject_soft_start_15w")

            polls = max(1, round(self.acok_wait_s / max(self.acok_poll_s, 0.05)))
            wait_trace: list[dict] = []
            st2 = read_ec_state(self.bus)
            chg = self.read_charger_status()
            for idx in range(1, polls + 1):
                self.sleep_fn(self.acok_poll_s)
                st2 = read_ec_state(self.bus)
                chg = self.read_charger_status()
                wait_trace.append({
                    "poll": idx,
                    "t_wait_s": round(idx * self.acok_poll_s, 2),
                    "gpd0": st2.gpd0,
                    "r1604": f"{self.bus.read8(0x1604):#04x}",
                    "r1605": f"{self.bus.read8(0x1605):#04x}",
                    "state_05b7": st2.state_05b7,
                    "r03b7": f"{st2.flags_03b7:#04x}",
                    "r03bd": f"{self.bus.read8(0x03BD):#04x}",
                    "r035e": f"{self.bus.read8(0x035E):#04x}",
                    "info1": chg["info1"],
                    "info2": chg["info2"],
                    "acok": chg["acok"],
                    "state_bits": chg["state_bits"],
                    "acl1_ma": chg["acl1_ma"],
                    "chg_cur_ma": chg["chg_cur_ma"],
                })
                if not st2.hardware_safe_to_patch:
                    self.revert("unsafe_during_acok_wait")
                    return {
                        "action": "aborted_unplugged",
                        "ec": st2.__dict__,
                        "charger": chg,
                        "wait_trace": wait_trace,
                    }
                if st2.gpd0 and chg["acok"]:
                    self.history.append(f"acok_ready_poll:{idx}")
                    break

            if not st2.gpd0 or not chg["acok"]:
                diag_on = self.read_diagnostic_dump()
                self.revert(f"soft_start_no_acok(gpd0={st2.gpd0},info1={chg['info1']},info2={chg['info2']})")
                return {
                    "action": "aborted_no_acok",
                    "ec": st2.__dict__,
                    "charger": chg,
                    "wait_trace": wait_trace,
                    "diag_while_on": diag_on,
                }

            ramped_ok, final_ma, ramp_trace = self._ramp_acl1(self.target_ma, self.vindpm_mv)
            chg2 = self.read_charger_status()
            return {
                "action": "injected_and_ramped" if ramped_ok else "injected_with_backoff",
                "final_acl1_ma": final_ma,
                "ec": read_ec_state(self.bus).__dict__,
                "charger": chg2,
                "wait_trace": wait_trace,
                "ramp_trace": ramp_trace,
            }

        # Case 3: Native low-power Fixed PD (<45W) -> GPD0 already ON, but EC locked 0x3F=512mA!
        if st.state_05b7 == 2 and st.gpd0 and 0 < st.act_w < 45 and self.applied_acl1_ma == 0:
            chg = self.read_charger_status()
            if chg["acok"]:
                # Respect negotiated contract current * 90% if EC has valid act_ma, else self.target_ma
                contract_safe = int(st.act_ma * 0.90) if st.act_ma >= 1000 else self.target_ma
                goal_ma = min(contract_safe, self.target_ma if self.active_injected else HARD_MAX_MA)
                v_guard = max(4440, st.act_mv - 1000) if st.act_mv >= 5000 else self.vindpm_mv
                ramped_ok, final_ma, ramp_trace = self._ramp_acl1(goal_ma, v_guard)
                return {
                    "action": "boosted_low_power_pd" if ramped_ok else "boosted_with_backoff",
                    "final_acl1_ma": final_ma,
                    "ec": read_ec_state(self.bus).__dict__,
                    "charger": self.read_charger_status(),
                    "ramp_trace": ramp_trace,
                }

        # Steady-state supervision when active
        if self.active_injected or self.applied_acl1_ma > 0:
            chg = self.read_charger_status()
            if not chg["acok"]:
                self.revert(f"lost_acok({chg['info2']})")
                return {"action": "reverted_lost_acok", "ec": st.__dict__, "charger": chg}
            return {"action": "holding", "ec": st.__dict__, "charger": chg}

        return {"action": "idle", "ec": st.__dict__}


def sample_battery_once() -> dict:
    ps = (
        "Get-CimInstance -Namespace root\\wmi -ClassName BatteryStatus | "
        "Select-Object PowerOnline,Charging,Discharging,ChargeRate,DischargeRate,RemainingCapacity,Voltage | "
        "ConvertTo-Json -Compress"
    )
    r = subprocess.run(["powershell", "-NoProfile", "-Command", ps], capture_output=True, text=True, timeout=10)
    return json.loads(r.stdout.strip()) if r.stdout.strip() else {}


def is_admin() -> bool:
    try:
        return bool(ctypes.windll.shell32.IsUserAnAdmin())
    except Exception:
        return False


def relaunch_as_admin() -> None:
    params = " ".join(f'"{a}"' if " " in a else a for a in sys.argv)
    rc = ctypes.windll.shell32.ShellExecuteW(None, "runas", sys.executable, params, None, 1)
    if rc <= 32:
        raise PermissionError(f"UAC elevation cancelled or failed (code={rc})")


def main() -> int:
    parser = argparse.ArgumentParser(description="FA507NV USB-C PPS/QC/Low-Power PD Runtime Hot-Patch")
    parser.add_argument("--library", type=Path, default=DEFAULT_LIB)
    parser.add_argument("--module", type=Path, default=DEFAULT_LPCIO)
    parser.add_argument("--mode", choices=["test", "daemon"], default="test",
                        help="test = controlled experiment + auto-revert (default); daemon = continuous")
    parser.add_argument("--profile", choices=sorted(PROFILES.keys()), default=None,
                        help="Preset profile: 5v (1.8A), 5v-3a (2.8A), 9v (2.0A), 12v (2.0A), pps-11v (3.8A)")
    parser.add_argument("--duration", type=float, default=20.0, help="Seconds to hold in --mode test")
    parser.add_argument("--target-ma", type=int, default=None,
                        help="Override target input current limit in mA (default 1800 or profile value)")
    parser.add_argument("--vindpm-mv", type=int, default=None,
                        help="Override ISL9238C VINDPM guard voltage in mV (default 4440 or profile value)")
    parser.add_argument("--acok-wait", type=float, default=3.0,
                        help="Max seconds to wait for ISL9238C ACOK debounce after GPD0=1 (default 3.0s)")
    parser.add_argument("--ramp-delay", type=float, default=0.35,
                        help="Seconds between 256mA ramp steps (default 0.35s)")
    parser.add_argument("--log", type=Path, default=Path(__file__).resolve().parent / "hotfix-test-log.json")
    parser.add_argument("--status-file", type=Path, default=None,
                        help="Optional atomic JSON status file written each daemon tick (for UI IPC)")
    args = parser.parse_args()

    preset = PROFILES[args.profile] if args.profile else PROFILES["5v"]
    target_ma = args.target_ma if args.target_ma is not None else preset["target_ma"]
    vindpm_mv = args.vindpm_mv if args.vindpm_mv is not None else preset["vindpm_mv"]

    if not is_admin():
        print("Requesting Administrator privileges via UAC...")
        relaunch_as_admin()
        return 0

    stop_flag = {"stop": False}

    def handle_sig(_signum, _frame):
        stop_flag["stop"] = True

    signal.signal(signal.SIGINT, handle_sig)
    signal.signal(signal.SIGTERM, handle_sig)

    log_data: dict = {
        "mode": args.mode,
        "profile": args.profile or "custom/5v",
        "target_ma": target_ma,
        "vindpm_mv": vindpm_mv,
        "started": time.strftime("%Y-%m-%d %H:%M:%S"),
        "samples": [],
    }

    with PawnIOClient(args.library, args.module) as client:
        bus = IT5570LiveBus(client)
        ctrl = HotfixController(
            bus=bus,
            target_ma=target_ma,
            vindpm_mv=vindpm_mv,
            ramp_delay_s=args.ramp_delay,
            acok_wait_s=args.acok_wait,
        )

        ic_ok, mfr, dev = ctrl.verify_charger_ic()
        log_data["isl9238c_id"] = {"ok": ic_ok, "mfr": f"{mfr:#06x}" if mfr is not None else None,
                                   "dev": f"{dev:#06x}" if dev is not None else None}
        if not ic_ok:
            raise RuntimeError(f"ISL9238C ID check failed: mfr={mfr}, dev={dev}")

        print(f"=== FA507NV USB-C 热补丁 [{args.mode}] | ISL9238C=OK (0x0049/0x000C) | 目标限流={target_ma}mA | VINDPM={vindpm_mv}mV ===")

        if args.mode == "test":
            input(f"\n请确认当前已插上【QC / PPS / 低功率充电头】（并拔掉 135W），按 Enter 开始 {args.duration:.0f} 秒受控测试...")
            print("\n[阶段 1/3] 采样补丁前 4 秒基线（不写任何寄存器，EC 带符号电池直读）...")
            ec0 = read_ec_state(bus)
            chg0 = ctrl.read_charger_status()
            diag0 = ctrl.read_diagnostic_dump()
            base_samples: list[dict] = []
            for _ in range(5):
                base_samples.append(read_ec_battery(bus))
                time.sleep(0.8)
            avg_base_w = round(sum(s["net_w"] for s in base_samples) / len(base_samples), 2)
            avg_base_mv = round(sum(s["voltage_mv"] for s in base_samples) / len(base_samples))
            log_data["baseline"] = {
                "ec": ec0.__dict__,
                "charger": chg0,
                "diag": diag0,
                "ec_bat_samples": base_samples,
                "avg_net_w": avg_base_w,
                "avg_voltage_mv": avg_base_mv,
            }
            print(
                f"  基线: GPD0={ec0.gpd0} ACOK={chg0['acok']} info1={chg0['info1']} info2={chg0['info2']} "
                f"ACL1={chg0['acl1_ma']}mA | 电池净功率={avg_base_w:+.2f}W ({base_samples[-1]['current_ma']:+d}mA, {avg_base_mv}mV, {base_samples[-1]['rem_mah']}mAh)"
            )

            print(f"\n[阶段 2/3] 启动热补丁（ACOK 等待上限 {args.acok_wait:.1f}s，持续 {args.duration:.0f}s，拔出或 Ctrl+C 立即自动恢复）...")
            try:
                t_start = time.perf_counter()
                while not stop_flag["stop"] and (time.perf_counter() - t_start) < args.duration:
                    res = ctrl.step()
                    ebat = read_ec_battery(bus)
                    elapsed = round(time.perf_counter() - t_start, 2)
                    chg = res.get("charger") or ctrl.read_charger_status()
                    ec = res["ec"]
                    row = {"t": elapsed, "action": res["action"], "gpd0": ec["gpd0"],
                           "state_05b7": ec["state_05b7"], "act_w": ec["act_w"],
                           "charger": chg, "ec_battery": ebat}
                    if "wait_trace" in res:
                        row["wait_trace"] = res["wait_trace"]
                    if "ramp_trace" in res:
                        row["ramp_trace"] = res["ramp_trace"]
                    if "diag_while_on" in res:
                        row["diag_while_on"] = res["diag_while_on"]
                    log_data["samples"].append(row)
                    print(
                        f"  t={elapsed:5.1f}s | {res['action']:22s} | GPD0={ec['gpd0']} ec_st={ec['state_05b7']} "
                        f"ACOK={chg['acok']} ic_st={chg['state_bits']} info1={chg['info1']} info2={chg['info2']} "
                        f"ACL1={chg['acl1_ma']}mA ChgCur={chg['chg_cur_ma']}mA "
                        f"| 净功率={ebat['net_w']:+.2f}W ({ebat['current_ma']:+d}mA, {ebat['voltage_mv']}mV, {ebat['rem_mah']}mAh)"
                    )
                    if "ramp_trace" in res:
                        steps_str = " -> ".join(
                            f"{s['acl1_ma']}mA({'OK' if s['acok'] else 'DROP'}:{s['net_w']:+.1f}W)"
                            for s in res["ramp_trace"]
                        )
                        print(f"    -> 爬坡轨迹: {steps_str}")
                    if "wait_trace" in res and res["action"] == "aborted_no_acok":
                        last = res["wait_trace"][-1]
                        print(
                            f"    -> 等待 {last['t_wait_s']}s ({len(res['wait_trace'])}次采样) 仍无 ACOK: "
                            f"0x1604={last['r1604']} 0x1605={last['r1605']} 0x03b7={last['r03b7']} "
                            f"0x03bd={last['r03bd']} 0x035e={last['r035e']} info1={last['info1']} info2={last['info2']}"
                        )
                    if res["action"].startswith(("aborted_", "reverted_")):
                        break
                    time.sleep(1.5)
            finally:
                print("\n[阶段 3/3] 自动恢复原状态...")
                ctrl.revert("test_complete")
                ec_after = read_ec_state(bus)
                chg_after = ctrl.read_charger_status()
                bat_after = read_ec_battery(bus)
                log_data["after_revert"] = {
                    "ec": ec_after.__dict__,
                    "charger": chg_after,
                    "ec_battery": bat_after,
                    "learned_cap_ma": ctrl.learned_cap_ma,
                    "history": ctrl.history,
                }
                print(
                    f"  恢复后: GPD0={ec_after.gpd0} ec_st={ec_after.state_05b7} ACOK={chg_after['acok']} "
                    f"ACL1={chg_after['acl1_ma']}mA | 净功率={bat_after['net_w']:+.2f}W ({bat_after['voltage_mv']}mV)"
                )
                args.log.write_text(json.dumps(log_data, indent=2, ensure_ascii=False), encoding="utf-8")
                print(f"  完整测试日志已保存: {args.log}")
            input("\n测试结束！按 Enter 关闭窗口...")
        else:
            print("守护模式运行中（按 Ctrl+C 安全恢复并退出）...")
            try:
                while not stop_flag["stop"]:
                    res = ctrl.step()
                    act = res["action"]
                    if args.status_file is not None:
                        snap = {
                            "timestamp": time.strftime("%Y-%m-%d %H:%M:%S"),
                            "action": act,
                            "profile": args.profile or "custom/5v",
                            "target_ma": target_ma,
                            "learned_cap_ma": ctrl.learned_cap_ma,
                            "applied_acl1_ma": ctrl.applied_acl1_ma,
                            "vindpm_mv": vindpm_mv,
                            "ec": res["ec"],
                            "charger": res.get("charger") or ctrl.read_charger_status(),
                            "ec_battery": read_ec_battery(bus),
                        }
                        tmp = args.status_file.with_suffix(".tmp")
                        tmp.write_text(json.dumps(snap, ensure_ascii=False), encoding="utf-8")
                        tmp.replace(args.status_file)
                    if act not in ("idle", "holding", "passthrough_high_power_pd", "idle_unsafe_or_barrel"):
                        ebat = read_ec_battery(bus)
                        print(f"[{time.strftime('%H:%M:%S')}] {act} | 净功率={ebat['net_w']:+.2f}W | history={ctrl.history[-2:]}")
                    time.sleep(0.5)
            finally:
                ctrl.revert("daemon_exit")
                print("已安全恢复 EC 原始状态并退出。")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except Exception as exc:
        print(f"error: {type(exc).__name__}: {exc}", file=sys.stderr)
        if is_admin():
            input("发生错误，按 Enter 关闭窗口...")
        raise SystemExit(1)
