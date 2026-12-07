#!/usr/bin/env python3
"""FA507NV USB-C Power Console — Elevated Localhost Daemon & REST API.

Serves strictly on 127.0.0.1 (default port 18787) for the Flutter Windows desktop UI.
Supports:
  - --mode live : real IT5570 Depth-2 I2EC + SMBus4 via signed PawnIO LpcIO.bin (Admin)
  - --mode mock : realistic in-memory EC/ISL9238C simulator for UI preview & automated tests

Safety guarantees:
  - Single RLock serializes every I2EC / SMBus4 call.
  - All current / voltage inputs strictly clamped (256..4500 mA, 4096..18432 mV).
  - Clean auto-revert on disabled toggle, unplug, barrel AC, SIGINT/SIGTERM, or Windows shutdown.
"""

from __future__ import annotations

import argparse
import collections
import ctypes
import http.server
import json
import math
import os
import signal
import subprocess
import sys
import threading
import time
import urllib.parse
from pathlib import Path
from typing import Any

HERE = Path(__file__).resolve().parent
if str(HERE) not in sys.path:
    sys.path.insert(0, str(HERE))

from fa507nv_pd_hotfix import (
    DEFAULT_LIB,
    DEFAULT_LPCIO,
    HARD_MAX_MA,
    ISL9238_ADDR8,
    ISL9238_DEV_ID_EXPECTED,
    ISL9238_INFO2_ACOK_BIT,
    ISL9238_MFR_ID_EXPECTED,
    ISL9238_REG_ACL1,
    ISL9238_REG_ACL2,
    ISL9238_REG_ACPROCHOT,
    ISL9238_REG_CHG_CUR,
    ISL9238_REG_DEV_ID,
    ISL9238_REG_INFO1,
    ISL9238_REG_INFO2,
    ISL9238_REG_MAX_VSYS,
    ISL9238_REG_MFR_ID,
    ISL9238_REG_VINDPM,
    IT8857_ADDR8,
    PROFILES,
    ECState,
    HotfixController,
    IT5570LiveBus,
    is_admin,
    read_ec_battery,
    read_ec_state,
    relaunch_as_admin,
)
from probe_ec_i2ec_d2 import SIGNATURE_EXPECTED, PawnIOClient

TASK_NAME = "FA507NV_USB_C_Hotfix_Daemon"
DEFAULT_PORT = 18787
DEFAULT_CONFIG_PATH = HERE / "hotfix-config.json"
REPORTS_DIR = HERE / "reports"
SERVICE_VERSION = "1.0.0"

PROFILE_META: dict[str, dict[str, Any]] = {
    "5v": {
        "id": "5v",
        "title": "5V 通用",
        "subtitle": "安全默认 · 普通 A→C / 未知 QC 头",
        "nominal_v": 5.0,
        "target_ma": PROFILES["5v"]["target_ma"],
        "vindpm_mv": PROFILES["5v"]["vindpm_mv"],
        "est_w": 9.0,
    },
    "5v-3a": {
        "id": "5v-3a",
        "title": "5V 3A 满载",
        "subtitle": "优质 QC / 5V 3A 头 · 已实机验证",
        "nominal_v": 5.0,
        "target_ma": PROFILES["5v-3a"]["target_ma"],
        "vindpm_mv": PROFILES["5v-3a"]["vindpm_mv"],
        "est_w": 14.0,
    },
    "9v": {
        "id": "9v",
        "title": "9V 诱骗",
        "subtitle": "外置 QC 9V 诱骗线 / 低功率 9V",
        "nominal_v": 9.0,
        "target_ma": PROFILES["9v"]["target_ma"],
        "vindpm_mv": PROFILES["9v"]["vindpm_mv"],
        "est_w": 18.0,
    },
    "12v": {
        "id": "12v",
        "title": "12V 诱骗",
        "subtitle": "外置 QC 12V 诱骗线 / 12V 输入",
        "nominal_v": 12.0,
        "target_ma": PROFILES["12v"]["target_ma"],
        "vindpm_mv": PROFILES["12v"]["vindpm_mv"],
        "est_w": 24.0,
    },
    "pps-11v": {
        "id": "pps-11v",
        "title": "PPS 11V",
        "subtitle": "11V/4.5A APDO · 实机插头后待验证",
        "nominal_v": 11.0,
        "target_ma": PROFILES["pps-11v"]["target_ma"],
        "vindpm_mv": PROFILES["pps-11v"]["vindpm_mv"],
        "est_w": 41.8,
    },
}


def read_os_power_status() -> dict[str, Any]:
    """Read Windows battery percentage and AC online flag in <0.1 ms (no PowerShell)."""
    if os.name != "nt":
        return {"available": False, "ac_online": None, "percent": None, "battery_flag": None}

    class SYSTEM_POWER_STATUS(ctypes.Structure):
        _fields_ = [
            ("ACLineStatus", ctypes.c_ubyte),
            ("BatteryFlag", ctypes.c_ubyte),
            ("BatteryLifePercent", ctypes.c_ubyte),
            ("SystemStatusFlag", ctypes.c_ubyte),
            ("BatteryLifeTime", ctypes.c_uint32),
            ("BatteryFullLifeTime", ctypes.c_uint32),
        ]

    st = SYSTEM_POWER_STATUS()
    if not ctypes.windll.kernel32.GetSystemPowerStatus(ctypes.byref(st)):
        return {"available": False, "ac_online": None, "percent": None, "battery_flag": None}
    return {
        "available": True,
        "ac_online": st.ACLineStatus == 1,
        "percent": None if st.BatteryLifePercent == 255 else int(st.BatteryLifePercent),
        "battery_flag": int(st.BatteryFlag),
        "saver_mode": bool(st.SystemStatusFlag & 1),
    }


def query_autostart_task() -> dict[str, Any]:
    """Query Windows Scheduled Task status without requiring elevation."""
    if os.name != "nt":
        return {"installed": False, "state": "unsupported", "task_name": TASK_NAME}
    try:
        proc = subprocess.run(
            ["schtasks", "/Query", "/TN", TASK_NAME, "/FO", "LIST"],
            capture_output=True,
            text=True,
            timeout=3,
            check=False,
        )
        if proc.returncode != 0:
            return {"installed": False, "state": "not_installed", "task_name": TASK_NAME}
        status_line = ""
        for line in proc.stdout.splitlines():
            low = line.lower()
            if low.startswith("status:") or line.startswith("状态:"):
                status_line = line.split(":", 1)[1].strip()
                break
        return {
            "installed": True,
            "state": status_line or "Ready",
            "task_name": TASK_NAME,
        }
    except Exception as exc:
        return {"installed": False, "state": f"error:{exc}", "task_name": TASK_NAME}


def decode_ic_state_label(state_bits: int, acok: bool) -> str:
    if not acok or state_bits == 0:
        return "待机 / 纯电池"
    mapping = {
        1: "Boost 升压",
        2: "Buck 降压充电",
        3: "直通供 VSYS",
        4: "Buck-Boost",
        5: "OTG 反向",
    }
    return mapping.get(state_bits, f"模式 {state_bits}")


def classify_charger(ec: ECState, chg: dict[str, Any], active_injected: bool, applied_acl1_ma: int) -> dict[str, str]:
    if ec.barrel_ac:
        return {
            "code": "barrel_ac",
            "label": "圆口电源已接管（安全让权）",
            "detail": "检测到 0x03BD bit0 = 1，热补丁自动保持休眠，不干预原装供电。",
            "tone": "cyan",
        }
    if ec.port_b & 0x08:
        return {
            "code": "sourcing_otg",
            "label": "USB-C 反向供电 (OTG)",
            "detail": "Port B 处于 Source 角色（0x0794 bit3=1），硬件防倒灌互锁生效，禁止注入。",
            "tone": "slate",
        }
    if not ec.pdin_active or (ec.port_b & 0x80) == 0:
        return {
            "code": "battery_only",
            "label": "纯电池运行（未接 USB-C）",
            "detail": "未检测到 VBUS ≥ 4.73V 输入，守护进程低开销待命中。",
            "tone": "slate",
        }
    if ec.state_05b7 == 2 and ec.act_w >= 45 and not active_injected:
        return {
            "code": "pd_high_power",
            "label": f"高功率 PD 原生直通 ({ec.act_w}W)",
            "detail": f"原厂 EC 正常协商 {ec.act_mv}mV / {ec.act_ma}mA，热补丁自动直通零干预。",
            "tone": "cyan",
        }
    is_pd_contract = bool(ec.port_b & 0x40)
    if active_injected and ec.gpd0 and chg.get("acok"):
        if is_pd_contract:
            return {
                "code": "patched_pps",
                "label": f"PPS 合约已接管 · {chg.get('acl1_ma', 0)} mA",
                "detail": "绕过 EC APDO 清零分支，已开启 GPD0 与 VINDPM 保护并保持 ACOK 正常。",
                "tone": "emerald",
            }
        return {
            "code": "patched_5v_qc",
            "label": f"QC / 5V 升压供电中 · {chg.get('acl1_ma', 0)} mA",
            "detail": "GPD0 与 ISL9238C Boost 已接通；A→C 无 D+/D- 发码芯片默认 5V（外接诱骗线可吃 9/12V）。",
            "tone": "emerald",
        }
    if applied_acl1_ma > 0 and ec.gpd0 and chg.get("acok"):
        return {
            "code": "boosted_pd_low",
            "label": f"低功率 PD 已提流 ({ec.act_w}W · {chg.get('acl1_ma', 0)} mA)",
            "detail": f"保留原厂 {ec.act_mv}mV/{ec.act_ma}mA 合约，已解除 EC 锁死的 512mA 限流。",
            "tone": "emerald",
        }
    if not ec.gpd0 and ec.state_05b7 == 0:
        if is_pd_contract:
            return {
                "code": "cutoff_pps",
                "label": "PPS 被 EC 切断（假充电）",
                "detail": "PDIN# 为真导致系统显示在充，但 EC 将 APDO 预算清零并拉低 GPD0。打开热补丁即可恢复。",
                "tone": "coral",
            }
        return {
            "code": "cutoff_qc_5v",
            "label": "QC / 5V 被 EC 切断（假充电）",
            "detail": "VBUS ≥ 4.73V 触发假充电图标，但 GPD0=0 / ACOK=0 实际纯耗电池。打开热补丁即可接管。",
            "tone": "coral",
        }
    if ec.gpd0 and 0 < ec.act_w < 45 and (chg.get("acl1_ma") or 0) <= 512:
        return {
            "code": "pd_low_locked",
            "label": f"低功率 PD 被锁 512 mA ({ec.act_w}W)",
            "detail": "GPD0 已开但原厂表将 ACL1 锁在 512 mA。打开热补丁可平滑提到合约电流的 90%。",
            "tone": "amber",
        }
    return {
        "code": "transitioning",
        "label": "状态切换 / 等待 ACOK 去抖",
        "detail": "ISL9238C 上电去抖约 1.25 秒，正在校验 ACOK (0x4D bit14)。",
        "tone": "amber",
    }


def _pack_u16_le(mem: dict[int, int], addr: int, val: int) -> None:
    u = val & 0xFFFF
    mem[addr] = u & 0xFF
    mem[addr + 1] = (u >> 8) & 0xFF


class MockECBus:
    """Realistic in-memory FA507NV IT5570 + IT8857 + ISL9238C simulator."""

    def __init__(self, scenario: str = "qc_5v") -> None:
        self.mem: dict[int, int] = dict(SIGNATURE_EXPECTED)
        self.isl: dict[int, int] = {
            ISL9238_REG_MFR_ID: ISL9238_MFR_ID_EXPECTED,
            ISL9238_REG_DEV_ID: ISL9238_DEV_ID_EXPECTED,
            0x14: 0x0000,
            0x15: 0x4228,
            0x37: 0x0040,
            0x38: 0x0601,
            0x39: 0x0064,
            0x3A: 0x0006,
            0x3B: 0x17C0,
            0x3C: 0xA240,
            0x3D: 0x022A,
            0x3E: 0x2E00,
            0x3F: 0x0200,
            0x47: 0x1280,
            0x48: 0x3200,
            0x4B: 0x0C00,
            0x4C: 0xC080,
            0x4D: 0x0116,
            0x4E: 0x0000,
        }
        self.it8857: dict[int, int] = {0xB0: 0x00, 0xB1: 0x01}
        self.scenario = scenario
        self.base_load_w = 18.5
        self.source_v = 5.0
        self.brownout_ma: int | None = None
        self._rem_mah = 3820.0
        self._smooth_ma = -1190.0
        self._t0 = time.monotonic()
        self._gpd0_on_at: float | None = None
        self.set_scenario(scenario)

    def set_scenario(self, scenario: str) -> None:
        self.scenario = scenario
        self.brownout_ma = None
        self._gpd0_on_at = None
        self.mem.update({
            0x200D: 0xC3,
            0x1600: 0x04, 0x1601: 0x90, 0x1602: 0xFE, 0x1603: 0xFE,
            0x1604: 0x7E,  # GPD0=0
            0x1605: 0x9F,  # PDIN# active (bit5=0)
            0x1606: 0xDF, 0x1607: 0x47, 0x1608: 0x7F, 0x1609: 0xB9,
            0x160A: 0xFF,  # PD_INT# high
            0x160B: 0x00, 0x160C: 0x00, 0x160D: 0x5F, 0x1628: 0x40,
            0x0308: 0x08, 0x030E: 0x00, 0x035E: 0x00, 0x03B7: 0x02, 0x03BD: 0x00,
            0x0751: 0x01, 0x0754: 0x00, 0x0794: 0x80,
            0x05B1: 0, 0x05B2: 0, 0x05B3: 0, 0x05B4: 0, 0x05B5: 0, 0x05B7: 0,
            0x05BF: 0, 0x05C0: 0, 0x05C1: 0, 0x05C2: 0, 0x05C3: 0,
            0x0344: 0x43, 0x0345: 0x00,
        })
        _pack_u16_le(self.mem, 0x036A, 5845)  # MDCP ~90Wh
        _pack_u16_le(self.mem, 0x036C, 4630)  # MBCP ~73.5Wh
        self.isl.update({0x14: 0x0000, 0x3A: 0x0006, 0x3F: 0x0200, 0x47: 0x1280, 0x4B: 0x0C00, 0x4D: 0x0116})
        self.it8857 = {0xB0: 0x00, 0xB1: 0x01}

        if scenario == "qc_5v":
            self.source_v = 5.0
            self.base_load_w = 19.5
        elif scenario == "qc_brownout":
            self.source_v = 5.0
            self.base_load_w = 22.0
            self.brownout_ma = 2100
        elif scenario == "pps_11v":
            self.source_v = 11.0
            self.base_load_w = 18.0
            self.mem[0x0794] = 0xC1
            self.it8857[0xB1] = 0x0F
        elif scenario == "pd_low_20w":
            self.source_v = 9.0
            self.base_load_w = 14.0
            self.mem[0x0794] = 0xC1
            self.mem[0x1604] = 0x7F
            self.mem[0x03B7] = 0x06
            self.mem[0x03BD] = 0x06
            self.mem[0x035E] = 0x01
            self.mem[0x05B7] = 2
            self.mem[0x05BF] = 20
            self.mem[0x05B1] = 20
            self.mem[0x05B2], self.mem[0x05B3] = (9000 >> 8), (9000 & 0xFF)
            self.mem[0x05B4], self.mem[0x05B5] = (2220 >> 8), (2220 & 0xFF)
            self.isl.update({0x14: 600, 0x3A: 0xC026, 0x3F: 0x0200, 0x4D: 0x4536})
            self.it8857[0xB1] = 0x0F
        elif scenario == "pd_100w":
            self.source_v = 20.0
            self.base_load_w = 24.0
            self.mem[0x0794] = 0xC1
            self.mem[0x1604] = 0xFF
            self.mem[0x03B7] = 0x06
            self.mem[0x03BD] = 0x12
            self.mem[0x05B7] = 2
            self.mem[0x05BF] = 100
            self.mem[0x05B1] = 100
            self.mem[0x05B2], self.mem[0x05B3] = (20000 >> 8), (20000 & 0xFF)
            self.mem[0x05B4], self.mem[0x05B5] = (5000 >> 8), (5000 & 0xFF)
            self.isl.update({0x14: 0x1280, 0x3A: 0xC046, 0x3F: 0x1228, 0x47: 0x1900, 0x4D: 0x4556})
            self.it8857[0xB1] = 0x0F
        elif scenario == "barrel":
            self.source_v = 20.0
            self.base_load_w = 28.0
            self.mem[0x1605] = 0xBF
            self.mem[0x0794] = 0x00
            self.mem[0x03BD] = 0x01
            self.it8857[0xB1] = 0x00
        elif scenario == "battery":
            self.source_v = 0.0
            self.base_load_w = 15.0
            self.mem[0x1605] = 0xBF  # PDIN# inactive
            self.mem[0x0794] = 0x00
            self.mem[0x0344] = 0x42
            self.it8857[0xB1] = 0x00
        self.tick_physics(0.0)

    def tick_physics(self, dt_s: float) -> None:
        t = time.monotonic() - self._t0
        ripple_w = 0.9 * math.sin(t * 0.55) + 0.4 * math.cos(t * 1.3)
        gpd0 = bool(self.mem[0x1604] & 1)
        if gpd0 and self._gpd0_on_at is not None and (self.isl[0x4D] & ISL9238_INFO2_ACOK_BIT) == 0:
            if (time.monotonic() - self._gpd0_on_at) >= 0.45:
                if self.brownout_ma is None or (self.isl[0x3F] & 0x1FFC) < self.brownout_ma:
                    self.isl[0x3A] = 0xC026
                    self.isl[0x4D] = 0x4536 if self.source_v < 16.0 else 0x4556
        acok = bool(self.isl[0x4D] & ISL9238_INFO2_ACOK_BIT)
        if self.scenario == "barrel":
            input_w = 62.0
        elif gpd0 and acok:
            acl_a = (self.isl[0x3F] & 0x1FFC) / 1000.0
            eff = 0.89 if self.source_v <= 5.5 else 0.94
            input_w = self.source_v * acl_a * eff
        else:
            input_w = 0.0
        load_w = max(6.0, self.base_load_w + ripple_w)
        raw_net_w = input_w - load_w
        if raw_net_w > 0 and self.scenario != "barrel":
            max_chg_w = ((self.isl[0x14] & 0x1FFC) / 1000.0) * 16.1
            raw_net_w = min(raw_net_w, max_chg_w)
        base_ocv_mv = 15100 + (self._rem_mah / 4630.0) * 1200.0
        inst_ma = (raw_net_w * 1000.0) / 15.6
        self._smooth_ma = self._smooth_ma * 0.65 + inst_ma * 0.35
        volt_mv = int(max(13200, min(17200, base_ocv_mv + inst_ma * 0.085)))
        if dt_s > 0:
            self._rem_mah = max(300.0, min(4630.0, self._rem_mah + (inst_ma * dt_s) / 3600.0))
        _pack_u16_le(self.mem, 0x0346, int(round(self._smooth_ma)))
        _pack_u16_le(self.mem, 0x0348, int(round(self._rem_mah)))
        _pack_u16_le(self.mem, 0x034A, volt_mv)

    def read8(self, addr: int) -> int:
        return self.mem.get(addr, 0)

    def write8(self, addr: int, val: int) -> None:
        self.mem[addr] = val & 0xFF
        if addr == 0x05BF:
            w = self.mem[0x05BF]
            if w > 0 and self.mem[0x05B7] == 0:
                self.mem[0x05B1] = w
                self.mem[0x05B2] = self.mem[0x05C0]
                self.mem[0x05B3] = self.mem[0x05C1]
                self.mem[0x05B4] = self.mem[0x05C2]
                self.mem[0x05B5] = self.mem[0x05C3]
                self.mem[0x05B7] = 2
                self.mem[0x1604] |= 0x01
                self.mem[0x03B7] = 0x06
                self.mem[0x03BD] = 0x06 if w < 45 else 0x12
                self.mem[0x035E] = 0x01 if w < 45 else 0x00
                self.isl[0x3F] = 0x0200 if w < 45 else 0x0850
                self.isl[0x14] = 600 if w < 45 else 2400
                self.isl[0x3A] = 0x0006
                self.isl[0x4D] = 0x0116
                self._gpd0_on_at = time.monotonic()
            elif w == 0 and self.mem[0x05B7] == 2:
                self.mem[0x05B1] = 0
                self.mem[0x05B7] = 0
                self.mem[0x1604] &= 0xFE
                self.mem[0x03B7] = 0x02
                self.mem[0x03BD] = 0x00
                self.mem[0x035E] = 0x00
                self.isl[0x3F] = 0x0200
                self.isl[0x14] = 0x0000
                self.isl[0x4B] = 0x0C00
                self.isl[0x3A] = 0x0006
                self.isl[0x4D] = 0x0116
                self._gpd0_on_at = None

    def smbus4_read_word(self, addr8: int, reg: int) -> tuple[int | None, int]:
        if addr8 != ISL9238_ADDR8:
            return None, 0x04
        if reg == ISL9238_REG_INFO2:
            self.tick_physics(0.0)
        return self.isl.get(reg, 0), 0x02

    def smbus4_write_word(self, addr8: int, reg: int, val: int) -> tuple[bool, int]:
        if addr8 != ISL9238_ADDR8:
            return False, 0x04
        self.isl[reg] = val & 0xFFFF
        if reg == ISL9238_REG_ACL1 and self.brownout_ma is not None:
            if (val & 0x1FFC) >= self.brownout_ma:
                self.isl[0x4D] &= ~ISL9238_INFO2_ACOK_BIT
                self.isl[0x3A] = 0x0006
            elif self.mem[0x1604] & 1:
                self.isl[0x4D] |= ISL9238_INFO2_ACOK_BIT
                self.isl[0x3A] = 0xC026
        return True, 0x02

    def smbus4_read_byte(self, addr8: int, reg: int) -> tuple[int | None, int]:
        if addr8 != IT8857_ADDR8:
            return None, 0x04
        return self.it8857.get(reg, 0), 0x02


class HotfixDaemon:
    """Thread-safe controller runner with ring buffer history and config persistence."""

    def __init__(
        self,
        bus: Any,
        mode: str,
        config_path: Path = DEFAULT_CONFIG_PATH,
        poll_interval_s: float = 0.5,
        acok_poll_s: float = 0.25,
        ramp_delay_s: float = 0.30,
    ) -> None:
        self.bus = bus
        self.mode = mode
        self.config_path = config_path
        self.poll_interval_s = poll_interval_s
        self.lock = threading.RLock()
        self.started_at = time.time()
        self._stop_evt = threading.Event()
        self._thread: threading.Thread | None = None
        self._shutdown_callback: Any = None

        self.config = self._load_config()
        self.ctrl = HotfixController(
            bus=bus,
            target_ma=self.config["target_ma"],
            vindpm_mv=self.config["vindpm_mv"],
            acok_wait_s=self.config["acok_wait_s"],
            acok_poll_s=acok_poll_s,
            ramp_delay_s=ramp_delay_s,
        )
        ok, mfr, dev = self.ctrl.verify_charger_ic()
        self.ic_id = {
            "ok": ok,
            "mfr": f"{mfr:#06x}" if mfr is not None else None,
            "dev": f"{dev:#06x}" if dev is not None else None,
        }
        if not ok:
            raise RuntimeError(f"ISL9238C ID mismatch: mfr={mfr}, dev={dev}")

        self.history: collections.deque[dict[str, Any]] = collections.deque(maxlen=240)
        self.events: collections.deque[dict[str, Any]] = collections.deque(maxlen=120)
        self._last_action = "starting"
        self._last_it8857_t = 0.0
        self._cached_it8857: dict[str, str | None] = {"0xb0": None, "0xb1": None}
        self._latest_status: dict[str, Any] = {}
        self._last_error: str | None = None
        self._test_state: dict[str, Any] = {"running": False, "phase": "idle", "last_report": None}
        self._record_event("info", f"守护启动 ({mode}) · ISL9238C OK ({self.ic_id['mfr']}/{self.ic_id['dev']})")
        self._tick_once()

    def _load_config(self) -> dict[str, Any]:
        default = {
            "enabled": True,
            "profile": "5v",
            "target_ma": PROFILES["5v"]["target_ma"],
            "vindpm_mv": PROFILES["5v"]["vindpm_mv"],
            "acok_wait_s": 3.0,
        }
        if self.config_path.exists():
            try:
                raw = json.loads(self.config_path.read_text(encoding="utf-8"))
                prof = raw.get("profile", default["profile"])
                if prof not in PROFILES and prof != "custom":
                    prof = "5v"
                default["enabled"] = bool(raw.get("enabled", True))
                default["profile"] = prof
                default["target_ma"] = max(256, min(int(raw.get("target_ma", default["target_ma"])), HARD_MAX_MA))
                default["vindpm_mv"] = max(4096, min(int(raw.get("vindpm_mv", default["vindpm_mv"])), 18432))
                default["acok_wait_s"] = max(0.5, min(float(raw.get("acok_wait_s", 3.0)), 8.0))
            except Exception:
                pass
        return default

    def _save_config(self) -> None:
        try:
            self.config_path.parent.mkdir(parents=True, exist_ok=True)
            tmp = self.config_path.with_suffix(".tmp")
            tmp.write_text(json.dumps(self.config, indent=2, ensure_ascii=False), encoding="utf-8")
            tmp.replace(self.config_path)
        except Exception as exc:
            self._record_event("warn", f"保存配置失败: {exc}")

    def _record_event(self, level: str, message: str) -> None:
        self.events.append({
            "ts": time.strftime("%H:%M:%S"),
            "epoch": round(time.time(), 2),
            "level": level,
            "message": message,
        })

    def _sync_ctrl_history(self, prev_len: int) -> None:
        for item in self.ctrl.history[prev_len:]:
            level = "warn" if ("backoff" in item or "fail" in item or "no_acok" in item) else "ok"
            if item.startswith("revert:"):
                level = "info"
            self._record_event(level, item)

    def _read_extra_charger_words(self) -> dict[str, Any]:
        chg = self.ctrl.read_charger_status()
        max_vsys, _ = self.bus.smbus4_read_word(ISL9238_ADDR8, ISL9238_REG_MAX_VSYS)
        acprochot, _ = self.bus.smbus4_read_word(ISL9238_ADDR8, ISL9238_REG_ACPROCHOT)
        acl2, _ = self.bus.smbus4_read_word(ISL9238_ADDR8, ISL9238_REG_ACL2)
        vindpm_raw = int(chg["vindpm"], 16) if chg.get("vindpm") else 0x0C00
        chg["vindpm_mv_approx"] = round(((vindpm_raw >> 8) & 0x3F) * 341.33)
        chg["max_vsys_mv"] = (max_vsys & 0x7FF8) if max_vsys is not None else None
        chg["acprochot_ma"] = (acprochot & 0x1FFC) if acprochot is not None else None
        chg["acl2_ma"] = (acl2 & 0x1FFC) if acl2 is not None else None
        chg["state_label"] = decode_ic_state_label(chg["state_bits"], chg["acok"])
        return chg

    def _read_battery_full(self) -> dict[str, Any]:
        ebat = read_ec_battery(self.bus)
        os_pwr = read_os_power_status()
        mdcp = self.bus.read8(0x036A) | (self.bus.read8(0x036B) << 8)
        mbcp = self.bus.read8(0x036C) | (self.bus.read8(0x036D) << 8)
        if self.mode == "mock":
            pct = max(0, min(100, round(ebat["rem_mah"] * 100.0 / max(mbcp, 1))))
            os_ac = bool(self.bus.read8(0x0344) & 1) and (self.bus.read8(0x035E) == 0)
            os_pwr = {"available": True, "ac_online": os_ac, "percent": pct, "battery_flag": 0, "saver_mode": False}
        else:
            if os_pwr.get("percent") is None and mbcp > 0:
                os_pwr["percent"] = max(0, min(100, round(ebat["rem_mah"] * 100.0 / mbcp)))
        ebat["full_mah"] = mbcp if 500 <= mbcp <= 15000 else None
        ebat["design_mah"] = mdcp if 500 <= mdcp <= 15000 else None
        ebat["percent"] = os_pwr.get("percent")
        ebat["os_ac_online"] = os_pwr.get("ac_online")
        return ebat

    def _tick_once(self) -> None:
        with self.lock:
            try:
                if isinstance(self.bus, MockECBus):
                    self.bus.tick_physics(self.poll_interval_s)
                prev_hist = len(self.ctrl.history)
                if self._test_state["running"]:
                    act = f"test:{self._test_state['phase']}"
                elif self.config["enabled"]:
                    res = self.ctrl.step()
                    act = res["action"]
                else:
                    if self.ctrl.active_injected or self.ctrl.applied_acl1_ma > 0:
                        self.ctrl.revert("user_disabled")
                    act = "paused_by_user"
                self._sync_ctrl_history(prev_hist)
                self._last_action = act
                self._last_error = None

                ec = read_ec_state(self.bus)
                chg = self._read_extra_charger_words()
                bat = self._read_battery_full()

                now_mono = time.monotonic()
                if now_mono - self._last_it8857_t >= 2.0:
                    rb = getattr(self.bus, "smbus4_read_byte", None)
                    if callable(rb):
                        b0, _ = rb(IT8857_ADDR8, 0xB0)
                        b1, _ = rb(IT8857_ADDR8, 0xB1)
                        self._cached_it8857 = {
                            "0xb0": f"{b0:#04x}" if b0 is not None else None,
                            "0xb1": f"{b1:#04x}" if b1 is not None else None,
                        }
                    self._last_it8857_t = now_mono

                r035e = self.bus.read8(0x035E)
                r03bd = self.bus.read8(0x03BD)
                r1604 = self.bus.read8(0x1604)
                r1605 = self.bus.read8(0x1605)
                r160a = self.bus.read8(0x160A)
                r030e = self.bus.read8(0x030E)

                ec_dict = dict(ec.__dict__)
                ec_dict.update({
                    "port_b_hex": f"{ec.port_b:#04x}",
                    "flags_03b7_hex": f"{ec.flags_03b7:#04x}",
                    "spctrl1_hex": f"{ec.spctrl1:#04x}",
                    "r035e_noac": bool(r035e & 1),
                    "r035e_hex": f"{r035e:#04x}",
                    "r03bd_hex": f"{r03bd:#04x}",
                    "r1604_hex": f"{r1604:#04x}",
                    "r1605_hex": f"{r1605:#04x}",
                    "r160a_hex": f"{r160a:#04x}",
                    "smbus4_paused": bool(r030e & 0x02),
                    "port_b_sink_connected": ec.port_b_sink_connected,
                    "hardware_safe_to_patch": ec.hardware_safe_to_patch,
                })

                classification = classify_charger(ec, chg, self.ctrl.active_injected, self.ctrl.applied_acl1_ma)
                est_input_v = (
                    ec.act_mv / 1000.0
                    if (ec.act_mv >= 4500 and not self.ctrl.active_injected)
                    else PROFILE_META.get(self.config["profile"], {}).get("nominal_v", 5.0)
                )
                est_input_w = round(est_input_v * (chg["acl1_ma"] or 0) / 1000.0, 1) if (ec.gpd0 and chg["acok"]) else 0.0

                ts_epoch = round(time.time(), 2)
                point = {
                    "t": ts_epoch,
                    "ts": time.strftime("%H:%M:%S"),
                    "net_w": bat["net_w"],
                    "current_ma": bat["current_ma"],
                    "voltage_mv": bat["voltage_mv"],
                    "rem_mah": bat["rem_mah"],
                    "percent": bat["percent"],
                    "acl1_ma": chg["acl1_ma"] or 0,
                    "chg_cur_ma": chg["chg_cur_ma"] or 0,
                    "acok": chg["acok"],
                    "gpd0": ec.gpd0,
                    "ic_state": chg["state_bits"],
                    "est_input_w": est_input_w,
                }
                self.history.append(point)

                self._latest_status = {
                    "version": SERVICE_VERSION,
                    "mode": self.mode,
                    "mock_scenario": self.bus.scenario if isinstance(self.bus, MockECBus) else None,
                    "is_admin": is_admin(),
                    "timestamp": time.strftime("%Y-%m-%d %H:%M:%S"),
                    "epoch": ts_epoch,
                    "uptime_s": round(time.time() - self.started_at, 1),
                    "action": act,
                    "error": None,
                    "isl9238c_id": self.ic_id,
                    "config": dict(self.config),
                    "controller": {
                        "active_injected": self.ctrl.active_injected,
                        "applied_acl1_ma": self.ctrl.applied_acl1_ma,
                        "learned_cap_ma": self.ctrl.learned_cap_ma,
                        "est_input_v": est_input_v,
                        "est_input_w": est_input_w,
                    },
                    "classification": classification,
                    "ec": ec_dict,
                    "charger": chg,
                    "it8857": dict(self._cached_it8857),
                    "battery": bat,
                    "interlocks": {
                        "h2ram_signature": ec.sig_ok,
                        "i2ec_rw": (ec.spctrl1 & 0x03) == 0x03,
                        "isl9238c_id": self.ic_id["ok"],
                        "it8857_present": ec.it8857_present,
                        "no_barrel_ac": not ec.barrel_ac,
                        "not_sourcing_otg": (ec.port_b & 0x08) == 0,
                        "pdin_active": ec.pdin_active,
                        "smbus4_lock_clean": not bool(r030e & 0x02),
                    },
                    "profiles": list(PROFILE_META.values()),
                    "test_state": dict(self._test_state),
                    "events": list(self.events)[-30:],
                }
            except Exception as exc:
                self._last_error = f"{type(exc).__name__}: {exc}"
                self._record_event("error", f"轮询异常: {self._last_error}")
                if self._latest_status:
                    self._latest_status["error"] = self._last_error

    def _run_loop(self) -> None:
        while not self._stop_evt.wait(self.poll_interval_s):
            self._tick_once()

    def start(self) -> None:
        if self._thread is None:
            self._thread = threading.Thread(target=self._run_loop, name="hotfix-loop", daemon=True)
            self._thread.start()

    def stop(self, reason: str = "daemon_stop") -> None:
        self._stop_evt.set()
        if self._thread is not None:
            self._thread.join(timeout=3.0)
            self._thread = None
        with self.lock:
            try:
                prev = len(self.ctrl.history)
                self.ctrl.revert(reason)
                self._sync_ctrl_history(prev)
            except Exception as exc:
                self._record_event("error", f"退出恢复异常: {exc}")

    def get_status(self) -> dict[str, Any]:
        with self.lock:
            return json.loads(json.dumps(self._latest_status))

    def get_history(self, limit: int = 180) -> list[dict[str, Any]]:
        limit = max(1, min(int(limit), 240))
        with self.lock:
            items = list(self.history)
            return items[-limit:]

    def get_diag(self) -> dict[str, Any]:
        with self.lock:
            dump = self.ctrl.read_diagnostic_dump()
            dump["timestamp"] = time.strftime("%Y-%m-%d %H:%M:%S")
            dump["mode"] = self.mode
            dump["isl9238c_id"] = self.ic_id
            return dump

    def update_config(self, payload: dict[str, Any]) -> dict[str, Any]:
        with self.lock:
            prev_hist = len(self.ctrl.history)
            if "profile" in payload and payload["profile"] is not None:
                prof = str(payload["profile"])
                if prof in PROFILES:
                    self.config["profile"] = prof
                    if "target_ma" not in payload:
                        self.config["target_ma"] = PROFILES[prof]["target_ma"]
                    if "vindpm_mv" not in payload:
                        self.config["vindpm_mv"] = PROFILES[prof]["vindpm_mv"]
                elif prof == "custom":
                    self.config["profile"] = "custom"
                else:
                    raise ValueError(f"Unknown profile: {prof}")

            if "target_ma" in payload and payload["target_ma"] is not None:
                self.config["target_ma"] = max(256, min(int(payload["target_ma"]), HARD_MAX_MA))
            if "vindpm_mv" in payload and payload["vindpm_mv"] is not None:
                self.config["vindpm_mv"] = max(4096, min(int(payload["vindpm_mv"]), 18432))
            if "acok_wait_s" in payload and payload["acok_wait_s"] is not None:
                val = max(0.5, min(float(payload["acok_wait_s"]), 8.0))
                self.config["acok_wait_s"] = val
                self.ctrl.acok_wait_s = val
            if "enabled" in payload and payload["enabled"] is not None:
                self.config["enabled"] = bool(payload["enabled"])

            # Detect whether explicit custom numbers differ from selected preset
            p = self.config["profile"]
            if p in PROFILES:
                if (self.config["target_ma"] != PROFILES[p]["target_ma"]
                        or self.config["vindpm_mv"] != PROFILES[p]["vindpm_mv"]):
                    self.config["profile"] = "custom"

            self._save_config()
            if not self.config["enabled"]:
                self.ctrl.target_ma = self.config["target_ma"]
                self.ctrl.vindpm_mv = self.config["vindpm_mv"]
                self.ctrl.revert("user_disabled")
                self._record_event("info", "用户暂停热补丁，已恢复原厂 EC 状态")
                apply_res = {"applied_now": False, "reverted": True}
            else:
                apply_res = self.ctrl.apply_live_limits(self.config["target_ma"], self.config["vindpm_mv"])
                self._record_event(
                    "info",
                    f"配置更新: 档位={self.config['profile']} 目标={self.config['target_ma']}mA VINDPM={self.config['vindpm_mv']}mV",
                )
            self._sync_ctrl_history(prev_hist)
        self._tick_once()
        return {"ok": True, "config": dict(self.config), "apply": apply_res, "status": self.get_status()}

    def action_revert(self) -> dict[str, Any]:
        with self.lock:
            self.config["enabled"] = False
            self._save_config()
            prev = len(self.ctrl.history)
            self.ctrl.revert("manual_emergency_revert")
            self._sync_ctrl_history(prev)
            self._record_event("warn", "已执行一键安全回滚（GPD0=0 / 512mA）并暂停补丁")
        self._tick_once()
        return {"ok": True, "status": self.get_status()}

    def action_reset_cap(self) -> dict[str, Any]:
        with self.lock:
            prev = len(self.ctrl.history)
            self.ctrl.clear_learned_cap()
            self._sync_ctrl_history(prev)
            self._record_event("info", "已清除掉压上限记忆")
        self._tick_once()
        return {"ok": True, "status": self.get_status()}

    def action_export_report(self) -> dict[str, Any]:
        REPORTS_DIR.mkdir(parents=True, exist_ok=True)
        fname = f"snapshot-{time.strftime('%Y%m%d-%H%M%S')}.json"
        out = REPORTS_DIR / fname
        payload = {
            "status": self.get_status(),
            "diag": self.get_diag(),
            "history": self.get_history(240),
            "events": list(self.events),
        }
        out.write_text(json.dumps(payload, indent=2, ensure_ascii=False), encoding="utf-8")
        self._record_event("ok", f"已导出诊断报告: {out.name}")
        return {"ok": True, "path": str(out), "filename": out.name}

    def action_start_test(self, duration_s: float = 15.0) -> dict[str, Any]:
        duration_s = max(4.0, min(float(duration_s), 60.0))
        with self.lock:
            if self._test_state["running"]:
                return {"ok": False, "error": "受控测试已在运行中"}
            self._test_state = {
                "running": True,
                "phase": "baseline",
                "duration_s": duration_s,
                "started": time.strftime("%H:%M:%S"),
                "progress": 0.0,
                "summary": None,
                "last_report": self._test_state.get("last_report"),
            }
        threading.Thread(target=self._run_controlled_test, args=(duration_s,), daemon=True).start()
        return {"ok": True, "test_state": dict(self._test_state)}

    def _run_controlled_test(self, duration_s: float) -> None:
        prev_enabled = self.config["enabled"]
        report: dict[str, Any] = {
            "mode": self.mode,
            "profile": self.config["profile"],
            "target_ma": self.config["target_ma"],
            "vindpm_mv": self.config["vindpm_mv"],
            "duration_s": duration_s,
            "started": time.strftime("%Y-%m-%d %H:%M:%S"),
            "baseline_samples": [],
            "active_samples": [],
        }
        try:
            self._record_event("info", f"开始 {duration_s:.0f}s 受控对比测试（基线 → 爬坡 → 自动回滚）")
            with self.lock:
                self.ctrl.revert("test_prepare")
                report["diag_baseline"] = self.ctrl.read_diagnostic_dump()
            for i in range(4):
                if self._stop_evt.is_set():
                    return
                with self.lock:
                    if isinstance(self.bus, MockECBus):
                        self.bus.tick_physics(0.5)
                    report["baseline_samples"].append(read_ec_battery(self.bus))
                    self._test_state["progress"] = round(0.15 * (i + 1) / 4, 2)
                time.sleep(0.5)
            base_w = round(sum(x["net_w"] for x in report["baseline_samples"]) / max(len(report["baseline_samples"]), 1), 2)
            base_mv = round(sum(x["voltage_mv"] for x in report["baseline_samples"]) / max(len(report["baseline_samples"]), 1))
            report["baseline_avg_w"] = base_w
            report["baseline_avg_mv"] = base_mv

            with self.lock:
                self._test_state["phase"] = "ramping"
                step_res = self.ctrl.step()
                report["inject_result"] = {
                    "action": step_res["action"],
                    "final_acl1_ma": step_res.get("final_acl1_ma"),
                    "wait_trace": step_res.get("wait_trace"),
                    "ramp_trace": step_res.get("ramp_trace"),
                }
            if step_res["action"].startswith(("aborted_", "idle_")):
                summary = f"未注入 ({step_res['action']})"
            else:
                with self.lock:
                    self._test_state["phase"] = "holding"
                t0 = time.monotonic()
                while not self._stop_evt.is_set() and (time.monotonic() - t0) < duration_s:
                    elapsed = time.monotonic() - t0
                    with self.lock:
                        if isinstance(self.bus, MockECBus):
                            self.bus.tick_physics(0.8)
                        st_res = self.ctrl.step()
                        ebat = read_ec_battery(self.bus)
                        chg = self.ctrl.read_charger_status()
                        report["active_samples"].append({
                            "t": round(elapsed, 2),
                            "action": st_res["action"],
                            "acl1_ma": chg["acl1_ma"],
                            "acok": chg["acok"],
                            "net_w": ebat["net_w"],
                            "voltage_mv": ebat["voltage_mv"],
                            "rem_mah": ebat["rem_mah"],
                        })
                        self._test_state["progress"] = round(0.2 + 0.75 * min(1.0, elapsed / duration_s), 2)
                        if st_res["action"].startswith(("aborted_", "reverted_")):
                            break
                    time.sleep(0.8)
                end_w = report["active_samples"][-1]["net_w"] if report["active_samples"] else base_w
                peak_mv = max((x["voltage_mv"] for x in report["active_samples"]), default=base_mv)
                final_ma = report["active_samples"][-1]["acl1_ma"] if report["active_samples"] else 0
                delta_w = round(end_w - base_w, 2)
                summary = f"ACL1={final_ma}mA · 净功率 {base_w:+.1f}W → {end_w:+.1f}W ({delta_w:+.1f}W) · Vbat峰值 {peak_mv - base_mv:+d}mV"

            with self.lock:
                self._test_state["phase"] = "reverting"
                self.ctrl.revert("controlled_test_done")
            REPORTS_DIR.mkdir(parents=True, exist_ok=True)
            out = REPORTS_DIR / f"test-{time.strftime('%Y%m%d-%H%M%S')}.json"
            report["summary"] = summary
            out.write_text(json.dumps(report, indent=2, ensure_ascii=False), encoding="utf-8")
            with self.lock:
                self.config["enabled"] = prev_enabled
                self._test_state = {
                    "running": False,
                    "phase": "done",
                    "progress": 1.0,
                    "summary": summary,
                    "last_report": str(out),
                    "finished": time.strftime("%H:%M:%S"),
                }
            self._record_event("ok", f"受控测试完成: {summary}")
        except Exception as exc:
            with self.lock:
                self.ctrl.revert("test_error")
                self._test_state = {
                    "running": False,
                    "phase": "error",
                    "progress": 0.0,
                    "summary": str(exc),
                    "last_report": None,
                }
            self._record_event("error", f"受控测试异常: {exc}")

    def set_mock_scenario(self, scenario: str) -> dict[str, Any]:
        if not isinstance(self.bus, MockECBus):
            raise RuntimeError("仅 mock 模式支持切换模拟场景")
        allowed = {"qc_5v", "qc_brownout", "pps_11v", "pd_low_20w", "pd_100w", "barrel", "battery"}
        if scenario not in allowed:
            raise ValueError(f"Unsupported scenario: {scenario}")
        with self.lock:
            self.ctrl.active_injected = False
            self.ctrl.applied_acl1_ma = 0
            self.ctrl.learned_cap_ma = None
            self.bus.set_scenario(scenario)
            self._record_event("info", f"[模拟] 切换充电场景 → {scenario}")
        self._tick_once()
        return {"ok": True, "scenario": scenario, "status": self.get_status()}


def make_handler(daemon: HotfixDaemon, shutdown_fn: Any) -> type[http.server.BaseHTTPRequestHandler]:
    class Handler(http.server.BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"

        def log_message(self, format: str, *args: Any) -> None:
            return  # Quiet stdout for pythonw.exe daemon mode

        def _send_json(self, code: int, body: dict[str, Any]) -> None:
            raw = json.dumps(body, ensure_ascii=False).encode("utf-8")
            self.send_response(code)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Content-Length", str(len(raw)))
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            self.wfile.write(raw)

        def _read_json(self) -> dict[str, Any]:
            length = int(self.headers.get("Content-Length", "0") or "0")
            if length <= 0:
                return {}
            if length > 65536:
                raise ValueError("Request body too large")
            return json.loads(self.rfile.read(length).decode("utf-8"))

        def do_GET(self) -> None:
            parsed = urllib.parse.urlparse(self.path)
            path = parsed.path
            qs = urllib.parse.parse_qs(parsed.query)
            try:
                if path == "/api/health":
                    self._send_json(200, {"ok": True, "version": SERVICE_VERSION, "mode": daemon.mode})
                elif path == "/api/status":
                    self._send_json(200, daemon.get_status())
                elif path == "/api/history":
                    limit = int(qs.get("limit", ["180"])[0])
                    self._send_json(200, {"samples": daemon.get_history(limit)})
                elif path == "/api/diag":
                    self._send_json(200, daemon.get_diag())
                elif path == "/api/service/autostart":
                    self._send_json(200, query_autostart_task())
                else:
                    self._send_json(404, {"ok": False, "error": "not_found"})
            except Exception as exc:
                self._send_json(500, {"ok": False, "error": f"{type(exc).__name__}: {exc}"})

        def do_POST(self) -> None:
            parsed = urllib.parse.urlparse(self.path)
            path = parsed.path
            try:
                body = self._read_json()
                if path == "/api/config":
                    self._send_json(200, daemon.update_config(body))
                elif path == "/api/action/revert":
                    self._send_json(200, daemon.action_revert())
                elif path == "/api/action/reset-cap":
                    self._send_json(200, daemon.action_reset_cap())
                elif path == "/api/action/export":
                    self._send_json(200, daemon.action_export_report())
                elif path == "/api/action/test":
                    dur = float(body.get("duration_s", 15.0))
                    self._send_json(200, daemon.action_start_test(dur))
                elif path == "/api/mock/scenario":
                    self._send_json(200, daemon.set_mock_scenario(str(body.get("scenario", "qc_5v"))))
                elif path == "/api/action/shutdown":
                    self._send_json(200, {"ok": True, "message": "reverting_and_stopping"})
                    threading.Thread(target=shutdown_fn, daemon=True).start()
                else:
                    self._send_json(404, {"ok": False, "error": "not_found"})
            except ValueError as exc:
                self._send_json(400, {"ok": False, "error": str(exc)})
            except Exception as exc:
                self._send_json(500, {"ok": False, "error": f"{type(exc).__name__}: {exc}"})

    return Handler


def install_windows_ctrl_handler(on_close: Any) -> Any:
    if os.name != "nt":
        return None
    HANDLER_ROUTINE = ctypes.WINFUNCTYPE(ctypes.c_bool, ctypes.c_uint32)

    @HANDLER_ROUTINE
    def _cb(ctrl_type: int) -> bool:
        if ctrl_type in (0, 1, 2, 5, 6):  # CTRL_C, BREAK, CLOSE, LOGOFF, SHUTDOWN
            threading.Thread(target=on_close, daemon=True).start()
            return True
        return False

    ctypes.windll.kernel32.SetConsoleCtrlHandler(_cb, True)
    return _cb  # keep ref alive


def main() -> int:
    parser = argparse.ArgumentParser(description="FA507NV USB-C Power Console Local HTTP Daemon")
    parser.add_argument("--mode", choices=["live", "mock"], default="live")
    parser.add_argument("--scenario", default="qc_5v", help="Initial scenario for --mode mock")
    parser.add_argument("--port", type=int, default=DEFAULT_PORT)
    parser.add_argument("--config", type=Path, default=DEFAULT_CONFIG_PATH)
    parser.add_argument("--library", type=Path, default=DEFAULT_LIB)
    parser.add_argument("--module", type=Path, default=DEFAULT_LPCIO)
    parser.add_argument("--no-elevate", action="store_true", help="Do not trigger UAC relaunch")
    args = parser.parse_args()

    if args.mode == "live" and not is_admin():
        if args.no_elevate:
            print("error: Administrator privileges required for --mode live", file=sys.stderr)
            return 2
        relaunch_as_admin()
        return 0

    server_ref: list[http.server.ThreadingHTTPServer] = []
    client_ctx = None

    def trigger_shutdown() -> None:
        if server_ref:
            try:
                server_ref[0].shutdown()
            except Exception:
                pass

    signal.signal(signal.SIGINT, lambda *_: trigger_shutdown())
    signal.signal(signal.SIGTERM, lambda *_: trigger_shutdown())
    _ctrl_ref = install_windows_ctrl_handler(trigger_shutdown)

    if args.mode == "mock":
        bus: Any = MockECBus(scenario=args.scenario)
    else:
        client_ctx = PawnIOClient(args.library, args.module)
        client_ctx.__enter__()
        bus = IT5570LiveBus(client_ctx)

    daemon = HotfixDaemon(bus=bus, mode=args.mode, config_path=args.config)
    daemon.start()
    httpd = http.server.ThreadingHTTPServer(("127.0.0.1", args.port), make_handler(daemon, trigger_shutdown))
    httpd.daemon_threads = True
    server_ref.append(httpd)
    print(f"[FA507NV Power Daemon] mode={args.mode} listening on http://127.0.0.1:{args.port}", flush=True)
    try:
        httpd.serve_forever(poll_interval=0.25)
    finally:
        httpd.server_close()
        daemon.stop("service_exit")
        if client_ctx is not None:
            client_ctx.__exit__(None, None, None)
        print("[FA507NV Power Daemon] cleanly reverted and stopped.", flush=True)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
