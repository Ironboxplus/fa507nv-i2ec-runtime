"""Unit tests for FA507NV USB-C runtime hotfix safety interlocks and ramp logic."""

from __future__ import annotations

import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "src"))

from probe_ec_i2ec_d2 import SIGNATURE_EXPECTED
from fa507nv_pd_hotfix import (
    HotfixController,
    ISL9238_ADDR8,
    ISL9238_DEV_ID_EXPECTED,
    ISL9238_INFO2_ACOK_BIT,
    ISL9238_MFR_ID_EXPECTED,
    ISL9238_REG_ACL1,
    ISL9238_REG_CHG_CUR,
    ISL9238_REG_DEV_ID,
    ISL9238_REG_INFO2,
    ISL9238_REG_MFR_ID,
    ISL9238_REG_VINDPM,
    read_ec_battery,
)


class FakeECBus:
    def __init__(self, simulate_brownout_ma: int | None = None, acok_delay_reads: int = 0) -> None:
        self.mem: dict[int, int] = dict(SIGNATURE_EXPECTED)
        self.mem.update({
            0x200D: 0xC3,  # I2EC RW
            0x1604: 0x3E,  # GPD0=0
            0x1605: 0x9F,  # PDIN# active (bit5=0)
            0x160A: 0xFF,  # PD_INT# high
            0x0308: 0x08,  # IT8857 present
            0x03B7: 0x02,
            0x03BD: 0x00,  # no barrel AC
            0x0754: 0x00,  # charger enabled
            0x0794: 0x81,  # QC/non-PD sink connected
            0x05B1: 0, 0x05B2: 0, 0x05B3: 0, 0x05B4: 0, 0x05B5: 0, 0x05B7: 0,
            0x05BF: 0, 0x05C0: 0, 0x05C1: 0, 0x05C2: 0, 0x05C3: 0,
        })
        self.isl: dict[int, int] = {
            ISL9238_REG_MFR_ID: ISL9238_MFR_ID_EXPECTED,
            ISL9238_REG_DEV_ID: ISL9238_DEV_ID_EXPECTED,
            ISL9238_REG_ACL1: 0x0200,
            ISL9238_REG_CHG_CUR: 0x0000,
            ISL9238_REG_VINDPM: 0x0C00,
            ISL9238_REG_INFO2: 0x0116,  # ACOK=0 while GPD0=0
        }
        self.simulate_brownout_ma = simulate_brownout_ma
        self.acok_delay_reads = acok_delay_reads
        self._info2_reads_since_on = 0

    def _simulate_ec_tick(self) -> None:
        # Mimic stock EC pd_state_machine (0x1BE64)
        w = self.mem[0x05BF]
        if w > 0 and self.mem[0x05B7] == 0:
            self.mem[0x05B1] = w
            self.mem[0x05B2] = self.mem[0x05C0]
            self.mem[0x05B3] = self.mem[0x05C1]
            self.mem[0x05B4] = self.mem[0x05C2]
            self.mem[0x05B5] = self.mem[0x05C3]
            self.mem[0x05B7] = 2
            self.mem[0x1604] |= 0x01  # GPD0 = 1
            self.mem[0x03B7] |= 0x04
            self.isl[ISL9238_REG_ACL1] = 0x0200 if w < 45 else 0x0850
            self._info2_reads_since_on = 0
            self.isl[ISL9238_REG_INFO2] = 0x4556 if self.acok_delay_reads == 0 else 0x0116
        elif w == 0 and self.mem[0x05B7] == 2:
            self.mem[0x05B1] = 0
            self.mem[0x05B7] = 0
            self.mem[0x1604] &= 0xFE  # GPD0 = 0
            self.mem[0x03B7] &= 0xFB
            self.isl[ISL9238_REG_ACL1] = 0x0200
            self.isl[ISL9238_REG_INFO2] = 0x0116  # ACOK=0
            self._info2_reads_since_on = 0

    def read8(self, addr: int) -> int:
        return self.mem.get(addr, 0)

    def write8(self, addr: int, val: int) -> None:
        self.mem[addr] = val & 0xFF
        if addr == 0x05BF:
            self._simulate_ec_tick()

    def smbus4_read_word(self, addr8: int, reg: int) -> tuple[int | None, int]:
        assert addr8 == ISL9238_ADDR8
        if reg == ISL9238_REG_INFO2 and (self.mem[0x1604] & 1) and self.acok_delay_reads > 0:
            self._info2_reads_since_on += 1
            if self._info2_reads_since_on > self.acok_delay_reads:
                self.isl[ISL9238_REG_INFO2] = 0x4556
        return self.isl.get(reg, 0), 0x02

    def smbus4_write_word(self, addr8: int, reg: int, val: int) -> tuple[bool, int]:
        assert addr8 == ISL9238_ADDR8
        self.isl[reg] = val & 0xFFFF
        if reg == ISL9238_REG_ACL1 and self.simulate_brownout_ma is not None:
            if (val & 0x1FFC) >= self.simulate_brownout_ma:
                self.isl[ISL9238_REG_INFO2] &= ~ISL9238_INFO2_ACOK_BIT
            else:
                self.isl[ISL9238_REG_INFO2] |= ISL9238_INFO2_ACOK_BIT
        return True, 0x02


def test_qc_soft_start_ramp_and_clean_revert():
    bus = FakeECBus()
    ctrl = HotfixController(bus=bus, target_ma=1800, vindpm_mv=4440, sleep_fn=lambda _: None)
    assert ctrl.verify_charger_ic()[0] is True
    res = ctrl.step()
    assert res["action"] == "injected_and_ramped"
    assert bus.read8(0x1604) & 1 == 1
    assert bus.isl[ISL9238_REG_ACL1] == 1800
    assert bus.isl[ISL9238_REG_VINDPM] == 0x0D00
    ctrl.revert("done")
    assert bus.read8(0x1604) & 1 == 0
    assert bus.read8(0x05BF) == 0


def test_brownout_backs_off_safely():
    bus = FakeECBus(simulate_brownout_ma=1200)
    ctrl = HotfixController(bus=bus, target_ma=1800, vindpm_mv=4440, sleep_fn=lambda _: None)
    res = ctrl.step()
    assert res["action"] == "injected_with_backoff"
    assert res["final_acl1_ma"] == 1024  # backed off before 1280 brownout
    assert bus.isl[ISL9238_REG_ACL1] == 1024


def test_yields_to_barrel_ac_and_high_power_pd():
    # Barrel AC active
    bus = FakeECBus()
    bus.mem[0x03BD] = 0x01
    ctrl = HotfixController(bus=bus, sleep_fn=lambda _: None)
    assert ctrl.step()["action"] == "idle_unsafe_or_barrel"
    assert bus.read8(0x05BF) == 0

    # High-power 100W PD active
    bus2 = FakeECBus()
    bus2.mem[0x05B7] = 2
    bus2.mem[0x05B1] = 100
    bus2.mem[0x1604] = 0x7F
    ctrl2 = HotfixController(bus=bus2, sleep_fn=lambda _: None)
    assert ctrl2.step()["action"] == "passthrough_high_power_pd"
    assert bus2.isl[ISL9238_REG_ACL1] == 0x0200  # untouched


def test_unplug_triggers_revert():
    bus = FakeECBus()
    ctrl = HotfixController(bus=bus, target_ma=1500, sleep_fn=lambda _: None)
    assert ctrl.step()["action"] == "injected_and_ramped"
    # Simulate unplug (PDIN# de-asserts & 0x0794 clears)
    bus.mem[0x1605] |= 0x20
    bus.mem[0x0794] = 0x00
    res = ctrl.step()
    assert res["action"] == "idle_unsafe_or_barrel"
    assert ctrl.active_injected is False
    assert bus.read8(0x1604) & 1 == 0


def test_delayed_acok_debounce_succeeds():
    # First read is before loop (1), plus 5 polls (1.25s) before ACOK asserts
    bus = FakeECBus(acok_delay_reads=6)
    ctrl = HotfixController(
        bus=bus, target_ma=1500, vindpm_mv=4440,
        acok_wait_s=3.0, acok_poll_s=0.25, sleep_fn=lambda _: None,
    )
    res = ctrl.step()
    assert res["action"] == "injected_and_ramped"
    assert len(res["wait_trace"]) == 6
    assert res["wait_trace"][-1]["acok"] is True
    assert bus.isl[ISL9238_REG_ACL1] == 1500


def test_persistent_no_acok_captures_diag_and_reverts():
    bus = FakeECBus(acok_delay_reads=999)
    ctrl = HotfixController(
        bus=bus, target_ma=1500, vindpm_mv=4440,
        acok_wait_s=1.0, acok_poll_s=0.25, sleep_fn=lambda _: None,
    )
    res = ctrl.step()
    assert res["action"] == "aborted_no_acok"
    assert len(res["wait_trace"]) == 4
    assert "diag_while_on" in res
    assert res["diag_while_on"]["gpios"]["0x1604"] == "0x3f"  # captured while GPD0 was still ON
    assert bus.read8(0x1604) & 1 == 0  # reverted afterwards


def test_read_ec_battery_signed_live_bytes():
    bus = FakeECBus()
    # Exact live capture from FA507NV.318 hotfix-test-log.json (ram_0344_034d)
    raw = [0x43, 0x00, 0x8D, 0xF3, 0xDF, 0x0E, 0x60, 0x3C]
    for i, b in enumerate(raw):
        bus.mem[0x0344 + i] = b
    bat = read_ec_battery(bus)
    assert bat["acin_flag"] is True
    assert bat["current_ma"] == -3187
    assert bat["rem_mah"] == 3807
    assert bat["voltage_mv"] == 15456
    assert bat["net_w"] == -49.26

    # Positive charging current (+1250 mA at 16000 mV = +20.0 W)
    bus.mem[0x0346], bus.mem[0x0347] = 0xE2, 0x04
    bus.mem[0x034A], bus.mem[0x034B] = 0x80, 0x3E
    bat_chg = read_ec_battery(bus)
    assert bat_chg["current_ma"] == 1250
    assert bat_chg["net_w"] == 20.0


def test_brownout_cap_persists_until_unplug():
    bus = FakeECBus(simulate_brownout_ma=1200)
    ctrl = HotfixController(bus=bus, target_ma=2500, vindpm_mv=4440, sleep_fn=lambda _: None)
    res1 = ctrl.step()
    assert res1["action"] == "injected_with_backoff"
    assert ctrl.learned_cap_ma == 1024
    # Simulate transient revert while still plugged in -> should stop at learned 1024 mA cleanly
    ctrl.revert("transient")
    res2 = ctrl.step()
    assert res2["action"] == "injected_and_ramped"
    assert res2["final_acl1_ma"] == 1024
    # Simulate unplug -> learned cap resets
    bus.mem[0x1605] |= 0x20
    bus.mem[0x0794] = 0x00
    assert ctrl.step()["action"] == "idle_unsafe_or_barrel"
    assert ctrl.learned_cap_ma is None
