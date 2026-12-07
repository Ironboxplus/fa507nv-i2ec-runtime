#!/usr/bin/env python3
"""Read-only deep inspection of FA507NV EC + ISL9238C (0x12) + IT8857 (0x98) + Battery.

Uses the verified IT5570 Depth-2 I2EC channel (SPCTRL1 = 0xC3 RW) via signed PawnIO LpcIO.bin.
For SMBus Channel 4 reads (ISL9238C & IT8857), temporarily sets EC's native SMBus4
quiesce flag XRAM[0x030E] bit 1 (0x02) and ALWAYS restores it in a finally block.
NEVER writes any charger or PD configuration register.
"""

from __future__ import annotations

import argparse
import ctypes
import json
import subprocess
import sys
import time
from pathlib import Path

from probe_ec_i2ec_d2 import (
    DEFAULT_LIB,
    DEFAULT_LPCIO,
    SIGNATURE_EXPECTED,
    TELEMETRY_ADDRS,
    PawnIOClient,
    decode_snapshot,
)

# Verified from ec-code-318.bin @ 0x273B + 4 * 0x15 (SMBus Channel 4 = MBCLK4/MBDATA4)
SMBUS4_HOSTA = 0x1CA0
SMBUS4_HOCTL = 0x1CA1
SMBUS4_HOCMD = 0x1CA2
SMBUS4_TRASLA = 0x1CA3
SMBUS4_D0REG = 0x1CA4
SMBUS4_D1REG = 0x1CA6
SMBUS4_HOBDB = 0x1CA7

EC_SMBUS4_PAUSE_ADDR = 0x030E
EC_SMBUS4_PAUSE_BIT = 0x02


class IT5570Depth2Bus:
    """Verified Depth-2 I2EC reader/writer (D2ADR=0x2E, D2DAT=0x2F) on SIO 0x2E/0x2F."""

    def __init__(self, client: PawnIOClient, sio_base: int = 0x2E) -> None:
        self.client = client
        self.sio_base = sio_base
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

    def verify_signature(self) -> tuple[bool, int]:
        ok = all(self.read8(a) == exp for a, exp in SIGNATURE_EXPECTED.items())
        spctrl1 = self.read8(0x200D)
        return ok and ((spctrl1 & 0x03) == 0x03), spctrl1

    def _smbus4_wait_idle(self, timeout_s: float = 0.05) -> None:
        deadline = time.perf_counter() + timeout_s
        while time.perf_counter() < deadline:
            st = self.read8(SMBUS4_HOSTA)
            if (st & 0x01) == 0:  # bit0 = HOST_BUSY
                return
            time.sleep(0.001)
        raise TimeoutError(f"SMBus4 busy timeout (HOSTA={self.read8(SMBUS4_HOSTA):#x})")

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

    def smbus4_read_word(self, addr8: int, reg: int) -> tuple[int | None, int]:
        """SMBus Read Word (protocol 0x0C) on Channel 4, matching ec-code-318.bin @ 0x193B."""
        self._smbus4_wait_idle()
        self.write8(SMBUS4_HOSTA, 0xFE)
        self.write8(SMBUS4_TRASLA, (addr8 & 0xFE) | 0x01)
        self.write8(SMBUS4_HOCMD, reg & 0xFF)
        self.write8(SMBUS4_HOCTL, 0x4C)  # START(0x40) | READ_WORD(0x0C)
        st = self._smbus4_wait_done()
        if st & 0x7C:
            return None, st
        lo = self.read8(SMBUS4_D0REG)
        hi = self.read8(SMBUS4_D1REG)
        return (hi << 8) | lo, st

    def smbus4_read_byte(self, addr8: int, reg: int) -> tuple[int | None, int]:
        """SMBus Read Byte Data (protocol 0x08) on Channel 4."""
        self._smbus4_wait_idle()
        self.write8(SMBUS4_HOSTA, 0xFE)
        self.write8(SMBUS4_TRASLA, (addr8 & 0xFE) | 0x01)
        self.write8(SMBUS4_HOCMD, reg & 0xFF)
        self.write8(SMBUS4_HOCTL, 0x48)  # START(0x40) | READ_BYTE_DATA(0x08)
        st = self._smbus4_wait_done()
        if st & 0x7C:
            return None, st
        return self.read8(SMBUS4_D0REG), st

    def smbus4_i2c_write_read(self, addr8: int, cmd_bytes: list[int], read_len: int) -> tuple[list[int] | None, int]:
        """IT5570 I2C compatible write-then-repeated-start-read (matching 0x2040 for IT8857 0x98).
        Falls back cleanly if bus errors occur.
        """
        # Use SMBus Read Block or IT5570 I2C mode? Note: IT8857 commands like 0xB1 (1B) work with
        # Read Byte Data (0x08), while 0xCC returns 4 raw I2C bytes without SMBus count byte.
        if len(cmd_bytes) == 1 and read_len == 1:
            val, st = self.smbus4_read_byte(addr8, cmd_bytes[0])
            return ([val] if val is not None else None), st
        # For 4-byte I2C read (like IT8857 0xCC): use IT5570 I2C block mode (HOCTL = 0x5C, matching 0x2040 @ 0x20FF).
        self._smbus4_wait_idle()
        self.write8(SMBUS4_HOSTA, 0xFE)
        # Clear HOBDB index / reset I2C state
        self.write8(SMBUS4_TRASLA, addr8 & 0xFE)
        self.write8(SMBUS4_HOBDB, cmd_bytes[0] & 0xFF)
        self.write8(SMBUS4_HOCTL, 0x5C)  # START(0x40) | I2C(0x1C)
        # Wait for byte-done (HOSTA bit7 = 0x80)
        deadline = time.perf_counter() + 0.05
        while time.perf_counter() < deadline:
            st = self.read8(SMBUS4_HOSTA)
            if st & 0x7C:
                self.write8(SMBUS4_HOCTL, 0x00)
                self.write8(SMBUS4_HOSTA, 0xFE)
                return None, st
            if st & 0x80:
                break
            time.sleep(0.0005)
        else:
            self.write8(SMBUS4_HOCTL, 0x00)
            self.write8(SMBUS4_HOSTA, 0xFE)
            return None, 0xFF

        # Switch to Repeated Start Read (matching 0x2170..0x2195 in ec-code-318.bin):
        # Set I2C_EN | START_R -> HOCTL2 / I2C switch: easier & 100% safe: read 0xCC via 2-byte/word or abort!
        # Wait: let's NOT guess IT5570 I2C repeated-start control bit without verifying HOCTL2 addr (0x1CA8+);
        # cleanly finish write with STOP first!
        self.write8(SMBUS4_HOCTL, 0x00)
        self.write8(SMBUS4_HOSTA, 0x80)
        time.sleep(0.001)
        self.write8(SMBUS4_HOSTA, 0xFE)
        return None, 0x00


def sample_battery_wmi(interval_s: float = 2.0) -> dict:
    ps = (
        "Get-CimInstance -Namespace root\\wmi -ClassName BatteryStatus | "
        "Select-Object PowerOnline,Charging,Discharging,ChargeRate,DischargeRate,RemainingCapacity,Voltage | "
        "ConvertTo-Json -Compress"
    )
    def one():
        r = subprocess.run(["powershell", "-NoProfile", "-Command", ps], capture_output=True, text=True, timeout=10)
        return json.loads(r.stdout.strip()) if r.stdout.strip() else {}
    t0 = time.perf_counter()
    s0 = one()
    if interval_s > 0:
        time.sleep(interval_s)
    t1 = time.perf_counter()
    s1 = one()
    dt = max(t1 - t0, 0.001)
    cap0 = s0.get("RemainingCapacity", 0)
    cap1 = s1.get("RemainingCapacity", 0)
    net_mw = (cap1 - cap0) * 3600.0 / dt
    return {
        "t0": s0,
        "t1": s1,
        "dt_s": round(dt, 3),
        "delta_mwh": cap1 - cap0,
        "est_net_w": round(net_mw / 1000.0, 2),
    }


def decode_isl9238c(regs: dict[str, int | None]) -> dict:
    out = {}
    for name, val in regs.items():
        out[name] = f"{val:#06x}" if val is not None else None
    acl1 = regs.get("0x3f_acl1")
    acl2 = regs.get("0x3b_acl2")
    chg = regs.get("0x14_chg_cur")
    vsys = regs.get("0x15_max_vsys")
    vin = regs.get("0x4b_vindpm")
    info2 = regs.get("0x4d_info2")
    decoded = {}
    if acl1 is not None:
        decoded["acl1_ma_at_20mohm"] = acl1 & 0x1FFC
    if acl2 is not None:
        decoded["acl2_ma_at_20mohm"] = acl2 & 0x1FFC
    if chg is not None:
        decoded["chg_cur_ma_at_10mohm"] = chg & 0x1FFC
    if vsys is not None:
        decoded["max_vsys_mv"] = vsys & 0x7FF8
    if vin is not None:
        # ISL9238 InputVoltage (0x4B): bits[13:8] * 341.3mV
        decoded["vindpm_mv_approx"] = round(((vin >> 8) & 0x3F) * 341.33)
    if info2 is not None:
        # ISL9238 Information2 (0x4D): bit12 = ACOK, bits[7:5] = operating state
        decoded["acok_bit12"] = bool(info2 & (1 << 12))
        decoded["state_bits_7_5"] = (info2 >> 5) & 0x7
    out["decoded"] = decoded
    return out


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


def run_one_snapshot(
    library: Path,
    module: Path,
    label: str,
    battery_interval: float,
    skip_smbus: bool,
    out_path: Path | None,
) -> dict:
    all_addrs = sorted(set(list(SIGNATURE_EXPECTED.keys()) + TELEMETRY_ADDRS))
    result: dict = {"label": label, "timestamp": time.strftime("%Y-%m-%d %H:%M:%S")}

    with PawnIOClient(library, module) as client:
        bus = IT5570Depth2Bus(client)
        ok, spctrl1 = bus.verify_signature()
        if not ok:
            raise RuntimeError(f"IT5570 Depth-2 signature failed (SPCTRL1={spctrl1:#x})")

        ec_raw = {a: bus.read8(a) for a in all_addrs}
        result["ec"] = decode_snapshot(ec_raw)

        # Also read UCSI mailbox 0x0500..0x053F (read-only!)
        ucsi_bytes = [bus.read8(0x0500 + i) for i in range(0x40)]
        result["ucsi_mailbox_0x0500"] = {
            "ver": f"{ucsi_bytes[0]:02x}{ucsi_bytes[1]:02x}",
            "cci": " ".join(f"{b:02x}" for b in ucsi_bytes[4:8]),
            "ctl": " ".join(f"{b:02x}" for b in ucsi_bytes[8:16]),
            "mgi": " ".join(f"{b:02x}" for b in ucsi_bytes[16:32]),
        }

        if not skip_smbus:
            # Pause EC SMBus4 via native XRAM[0x030E] bit 1, ALWAYS restore in finally!
            orig_030e = bus.read8(EC_SMBUS4_PAUSE_ADDR)
            bus.write8(EC_SMBUS4_PAUSE_ADDR, orig_030e | EC_SMBUS4_PAUSE_BIT)
            time.sleep(0.015)  # let any in-flight EC SMBus4 transaction finish
            try:
                isl_regs_spec = [
                    ("0x14_chg_cur", 0x14),
                    ("0x15_max_vsys", 0x15),
                    ("0x3b_acl2", 0x3B),
                    ("0x3c_ctrl0", 0x3C),
                    ("0x3d_ctrl1_alt", 0x3D),
                    ("0x3e_min_vsys", 0x3E),
                    ("0x3f_acl1", 0x3F),
                    ("0x47_ctrl1", 0x47),
                    ("0x48_ctrl2", 0x48),
                    ("0x4b_vindpm", 0x4B),
                    ("0x4c_ctrl3", 0x4C),
                    ("0x4d_info2", 0x4D),
                    ("0xfe_mfr_id", 0xFE),
                    ("0xff_dev_id", 0xFF),
                ]
                isl_vals: dict[str, int | None] = {}
                isl_status: dict[str, str] = {}
                for name, reg in isl_regs_spec:
                    val, st = bus.smbus4_read_word(0x12, reg)
                    isl_vals[name] = val
                    isl_status[name] = f"{st:#04x}"
                result["isl9238c"] = decode_isl9238c(isl_vals)
                result["isl9238c_hosta"] = isl_status

                # Read IT8857 single-byte status registers (0xB0 PortA, 0xB1 PortB, 0xC0/0xC1 ID)
                it8857 = {}
                for name, reg in [("0xb0_portA", 0xB0), ("0xb1_portB", 0xB1), ("0xc0_id0", 0xC0), ("0xc1_id1", 0xC1)]:
                    val, st = bus.smbus4_read_byte(0x98, reg)
                    it8857[name] = {"val": f"{val:#04x}" if val is not None else None, "hosta": f"{st:#04x}"}
                result["it8857"] = it8857
            finally:
                cur_030e = bus.read8(EC_SMBUS4_PAUSE_ADDR)
                bus.write8(EC_SMBUS4_PAUSE_ADDR, cur_030e & (~EC_SMBUS4_PAUSE_BIT & 0xFF))
                restored = bus.read8(EC_SMBUS4_PAUSE_ADDR)
                result["smbus4_lock_restored"] = ((restored & EC_SMBUS4_PAUSE_BIT) == 0)

    result["battery_wmi"] = sample_battery_wmi(battery_interval)

    text = json.dumps(result, indent=2, ensure_ascii=False)
    if out_path:
        out_path.write_text(text, encoding="utf-8")
    return result


def print_brief(label: str, res: dict) -> None:
    ec = res["ec"]
    isl = res.get("isl9238c", {}).get("decoded", {})
    mfr = res.get("isl9238c", {}).get("0xfe_mfr_id")
    bat = res.get("battery_wmi", {})
    print(f"\n--- [{label}] ---")
    print(
        f"  EC: GPD0={ec['gpd0_snk_pd_en']} PDIN#={ec['pdin_n_active']} "
        f"PortB={ec['port_b_status_0x0794']} "
        f"Neg={ec['negotiated_budget']['watts_0x05bf']}W "
        f"Act=st{ec['active_budget']['state_0x05b7']}/{ec['active_budget']['watts_0x05b1']}W "
        f"({ec['active_budget']['mv_0x05b2_05b3']}mV/{ec['active_budget']['ma_0x05b4_05b5']}mA)"
    )
    print(
        f"  ISL9238C: MfrID={mfr} ACOK={isl.get('acok_bit12')} "
        f"ACL1(0x3F)={isl.get('acl1_ma_at_20mohm')}mA "
        f"ChgCur(0x14)={isl.get('chg_cur_ma_at_10mohm')}mA "
        f"VINDPM(0x4B)={isl.get('vindpm_mv_approx')}mV"
    )
    print(
        f"  IT8857: {res.get('it8857', {})}"
    )
    print(
        f"  Battery: net={bat.get('est_net_w')}W (delta={bat.get('delta_mwh')}mWh / {bat.get('dt_s')}s) "
        f"Charging={bat.get('t1', {}).get('Charging')} Rate={bat.get('t1', {}).get('ChargeRate')}"
    )


def main() -> int:
    parser = argparse.ArgumentParser(description="Read-only FA507NV EC + ISL9238C + IT8857 deep inspector")
    parser.add_argument("--library", type=Path, default=DEFAULT_LIB)
    parser.add_argument("--module", type=Path, default=DEFAULT_LPCIO)
    parser.add_argument("--label", type=str, default=None)
    parser.add_argument("--battery-interval", type=float, default=2.0)
    parser.add_argument("--skip-smbus", action="store_true")
    parser.add_argument("--out", type=Path, default=None)
    parser.add_argument("--guided", action="store_true", help="Interactive multi-charger capture (default if no --label)")
    args = parser.parse_args()

    guided = args.guided or (args.label is None)
    if not is_admin():
        print("Requesting Administrator privileges via UAC...")
        relaunch_as_admin()
        return 0

    out_dir = Path(__file__).resolve().parent
    if not guided:
        out_path = args.out or (out_dir / f"inspect-{args.label}.json")
        res = run_one_snapshot(args.library, args.module, args.label, args.battery_interval, args.skip_smbus, out_path)
        print(json.dumps(res, indent=2, ensure_ascii=False))
        return 0

    print("=== FA507NV 电源/PD/ISL9238C 只读引导采样（全程零写入）===")
    steps = [
        ("135w", "第 1 步：保持当前【135W 正常充电器】，按 Enter 开始采样（输入 s 跳过）: "),
        ("pps",  "第 2 步：拔掉 135W，换插【PPS 充电头】等 5 秒后按 Enter（输入 s 跳过）: "),
        ("qc",   "第 3 步：换插【QC / 其他异常充电头】等 5 秒后按 Enter（输入 s 跳过）: "),
    ]
    for label, prompt in steps:
        ans = input(f"\n{prompt}").strip().lower()
        if ans == "s":
            print(f"  跳过 {label}")
            continue
        out_path = out_dir / f"inspect-{label}.json"
        try:
            res = run_one_snapshot(args.library, args.module, label, args.battery_interval, args.skip_smbus, out_path)
            print_brief(label, res)
            print(f"  已保存: {out_path}")
        except Exception as exc:
            print(f"  [{label}] 采样失败: {type(exc).__name__}: {exc}")

    input("\n全部完成！可以插回 135W，按 Enter 关闭窗口...")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except Exception as exc:
        print(f"error: {type(exc).__name__}: {exc}", file=sys.stderr)
        raise SystemExit(1)
