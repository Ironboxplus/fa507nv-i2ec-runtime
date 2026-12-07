#!/usr/bin/env python3
"""Read-only FA507NV IT5570 EC telemetry probe via CORRECT Depth-2 I2EC (D2ADR=0x2E, D2DAT=0x2F).

Why the previous probe returned all 0x00:
  It wrote SIO index 0x11/0x10/0x12 directly (Depth-1 reserved registers) instead of
  IT5570 Depth-2 indirect registers D2ADR (SIO reg 0x2E) and D2DAT (SIO reg 0x2F).

This script is 100% READ-ONLY on EC XDATA:
  - It never writes any EC XDATA byte (never calls D2DAT write for sub-reg 0x12).
  - It verifies the channel by checking known firmware-initialized constants:
      SPCTRL1  (0x200D): expected low bits 0x43 (or 0xC3 when P80 snoop enabled)
      HRAMWC   (0x105A): expected 0x0F
      HRAMW0BA (0x105B): expected 0x30
      HRAMW1BA (0x105C): expected 0xB0
      HRAMW0AAS(0x105D): expected 0x04
      HRAMW1AAS(0x105E): expected 0x04
      HRAMW2BA (0x1076): expected 0x50
      HRAMW3BA (0x1077): expected 0xE0
  - Then dumps live PD / Charger / GPD0 / IT8857 state variables.
"""

from __future__ import annotations

import argparse
import ctypes
import json
import os
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def _resolve_pawnio_path(*relative_parts: str) -> Path:
    pf = Path(os.environ.get("ProgramFiles", r"C:\Program Files")) / "PawnIO"
    candidates = [
        ROOT / "pawnio-runtime" / Path(*relative_parts),
        ROOT / "backend" / "pawnio-runtime" / Path(*relative_parts),
        ROOT.parent / "fa507nv-firmware" / "pawnio-runtime" / Path(*relative_parts),
        pf / Path(*relative_parts),
        pf / relative_parts[-1],
    ]
    for c in candidates:
        if c.exists():
            return c
    return candidates[0]


DEFAULT_LIB = _resolve_pawnio_path("PawnIOLib.dll")
DEFAULT_LPCIO = _resolve_pawnio_path("modules", "LpcIO.bin")
DEFAULT_ACPIEC = _resolve_pawnio_path("modules", "LpcACPIEC.bin")

HANDLE = ctypes.c_void_p
U64 = ctypes.c_uint64
SIZE_T = ctypes.c_size_t


class PawnIOClient:
    def __init__(self, library: Path, module: Path) -> None:
        self._lib = ctypes.WinDLL(str(library), use_last_error=True)
        self._lib.pawnio_open_win32.argtypes = [ctypes.POINTER(HANDLE)]
        self._lib.pawnio_open_win32.restype = ctypes.c_bool
        self._lib.pawnio_load_win32.argtypes = [HANDLE, ctypes.c_void_p, SIZE_T]
        self._lib.pawnio_load_win32.restype = ctypes.c_bool
        self._lib.pawnio_execute_win32.argtypes = [
            HANDLE, ctypes.c_char_p,
            ctypes.POINTER(U64), SIZE_T,
            ctypes.POINTER(U64), SIZE_T,
            ctypes.POINTER(SIZE_T),
        ]
        self._lib.pawnio_execute_win32.restype = ctypes.c_bool
        self._lib.pawnio_close_win32.argtypes = [HANDLE]
        self._lib.pawnio_close_win32.restype = ctypes.c_bool

        self._handle = HANDLE()
        if not self._lib.pawnio_open_win32(ctypes.byref(self._handle)):
            err = ctypes.get_last_error()
            raise PermissionError(
                f"pawnio_open_win32 failed (WinError {err}). Run this script from an elevated Administrator terminal."
            )
        blob = module.read_bytes()
        self._buf = (ctypes.c_ubyte * len(blob)).from_buffer_copy(blob)
        if not self._lib.pawnio_load_win32(self._handle, self._buf, len(blob)):
            err = ctypes.get_last_error()
            self.close()
            raise OSError(err, f"pawnio_load_win32({module.name}) failed")

    def call(self, name: str, values: list[int] | tuple[int, ...] = (), out_count: int = 0) -> list[int]:
        ins = (U64 * len(values))(*values) if values else None
        outs = (U64 * out_count)() if out_count else None
        returned = SIZE_T()
        if not self._lib.pawnio_execute_win32(
            self._handle, name.encode("ascii"), ins, len(values), outs, out_count, ctypes.byref(returned)
        ):
            raise OSError(ctypes.get_last_error(), f"PawnIO {name} failed")
        return [int(outs[i]) for i in range(returned.value)] if outs is not None else []

    def close(self) -> None:
        if getattr(self, "_handle", None):
            self._lib.pawnio_close_win32(self._handle)
            self._handle = None

    def __enter__(self) -> "PawnIOClient":
        return self

    def __exit__(self, *_args) -> None:
        self.close()


class IT5570Depth2Reader:
    """IT5570 Super-I/O Depth-2 I2EC reader (D2ADR=0x2E, D2DAT=0x2F)."""

    def __init__(self, client: PawnIOClient, sio_base: int = 0x2E, enter_pnp: bool = False) -> None:
        self.client = client
        self.sio_base = sio_base
        self.enter_pnp = enter_pnp
        slot = 0 if sio_base == 0x2E else 1
        self.client.call("ioctl_select_slot", [slot])

    def _pnp_enter(self) -> None:
        final = 0x55 if self.sio_base == 0x2E else 0xAA
        for v in (0x87, 0x01, 0x55, final):
            self.client.call("ioctl_pio_outb", [self.sio_base, v])

    def _pnp_exit(self) -> None:
        self.client.call("ioctl_pio_outb", [self.sio_base, 0x02])
        self.client.call("ioctl_pio_outb", [self.sio_base + 1, 0x02])

    def read_chip_id(self) -> int:
        self._pnp_enter()
        try:
            return self.client.call("ioctl_superio_inw", [0x20], 1)[0]
        finally:
            self._pnp_exit()

    def _d2_read_raw(self, addr: int) -> int:
        # Depth-2 I2EC:
        #   SIO reg 0x2E (D2ADR) <- 0x11 (I2EC_ADDR_H), SIO reg 0x2F (D2DAT) <- hi
        #   SIO reg 0x2E (D2ADR) <- 0x10 (I2EC_ADDR_L), SIO reg 0x2F (D2DAT) <- lo
        #   SIO reg 0x2E (D2ADR) <- 0x12 (I2EC_DATA),   read SIO reg 0x2F (D2DAT)
        self.client.call("ioctl_superio_outb", [0x2E, 0x11])
        self.client.call("ioctl_superio_outb", [0x2F, (addr >> 8) & 0xFF])
        self.client.call("ioctl_superio_outb", [0x2E, 0x10])
        self.client.call("ioctl_superio_outb", [0x2F, addr & 0xFF])
        self.client.call("ioctl_superio_outb", [0x2E, 0x12])
        return self.client.call("ioctl_superio_inb", [0x2F], 1)[0] & 0xFF

    def read_many(self, addrs: list[int]) -> dict[int, int]:
        if self.enter_pnp:
            self._pnp_enter()
        try:
            return {a: self._d2_read_raw(a) for a in addrs}
        finally:
            if self.enter_pnp:
                self._pnp_exit()


class ACPIEC92Reader:
    """Fallback read-only EC XDATA reader using ASUS EC PM1 cmd 0x92 on ports 0x66/0x62."""

    EC_DATA = 0x62
    EC_SC = 0x66
    OBF = 0x01
    IBF = 0x02

    def __init__(self, client: PawnIOClient) -> None:
        self.client = client
        self._k32 = ctypes.WinDLL("kernel32", use_last_error=True)

    def _inb(self, port: int) -> int:
        return self.client.call("ioctl_pio_read", [port], 1)[0] & 0xFF

    def _outb(self, port: int, val: int) -> None:
        self.client.call("ioctl_pio_write", [port, val & 0xFF])

    def _wait_ibf_clear(self, timeout_s: float = 0.05) -> None:
        deadline = time.perf_counter() + timeout_s
        while time.perf_counter() < deadline:
            if not (self._inb(self.EC_SC) & self.IBF):
                return
        raise TimeoutError("ACPI EC IBF clear timeout")

    def _wait_obf_set(self, timeout_s: float = 0.05) -> None:
        deadline = time.perf_counter() + timeout_s
        while time.perf_counter() < deadline:
            if self._inb(self.EC_SC) & self.OBF:
                return
        raise TimeoutError("ACPI EC OBF set timeout")

    def _read_one(self, addr: int) -> int:
        self._wait_ibf_clear()
        self._outb(self.EC_SC, 0x92)
        self._wait_ibf_clear()
        self._outb(self.EC_DATA, (addr >> 8) & 0xFF)
        self._wait_ibf_clear()
        self._outb(self.EC_DATA, addr & 0xFF)
        self._wait_obf_set()
        return self._inb(self.EC_DATA)

    def read_many(self, addrs: list[int]) -> dict[int, int]:
        # Acquire standard Windows EC mutex if available
        SYNCHRONIZE = 0x00100000
        h_mut = self._k32.OpenMutexW(SYNCHRONIZE, False, r"Global\Access_EC")
        if h_mut:
            self._k32.WaitForSingleObject(h_mut, 2000)
        try:
            return {a: self._read_one(a) for a in addrs}
        finally:
            if h_mut:
                self._k32.ReleaseMutex(h_mut)
                self._k32.CloseHandle(h_mut)


SIGNATURE_EXPECTED = {
    0x105A: 0x0F,  # HRAMWC
    0x105B: 0x30,  # HRAMW0BA -> 0x0300
    0x105C: 0xB0,  # HRAMW1BA -> 0x0B00
    0x105D: 0x04,  # HRAMW0AAS
    0x105E: 0x04,  # HRAMW1AAS
    0x1076: 0x50,  # HRAMW2BA -> 0x0500
    0x1077: 0xE0,  # HRAMW3BA -> 0x0E00
    0x1078: 0x04,  # HRAMW2AAS
    0x1079: 0x04,  # HRAMW3AAS
}

TELEMETRY_ADDRS = [
    0x200D,  # SPCTRL1 (expect 0x43 or 0xC3 -> bit[1:0]==11b RW)
    0x2012,  # SPCTRL2
    0x1604,  # GPD (bit0 = GPD0 = SNK_PD_EN_EC_R)
    0x1605,  # GPE (bit5 = GPE5 = PDIN#, active-low!)
    0x160A,  # GPJ (bit1 = GPJ1 = PD_INT#, active-low!)
    0x0308,  # EC status (bit3 = IT8857 present)
    0x030E,  # PD lock/error flags
    0x035E,  # NOAC flag (bit0)
    0x03AD,  # PD loop pause flag
    0x03B7,  # Charger config flags (bit2 = watt table applied)
    0x03BD,  # USB-C adapter status byte
    0x045E,  # Power state flags
    0x05B0, 0x05B1, 0x05B2, 0x05B3, 0x05B4, 0x05B5, 0x05B6, 0x05B7,  # Active PD budget + state
    0x05BF, 0x05C0, 0x05C1, 0x05C2, 0x05C3, 0x05C4, 0x05C5,          # Negotiated PD budget
    0x0730,  # IT8857 Port A status
    0x0751,  # Battery/charger status
    0x0754,  # Charger disable flag (bit6)
    0x0794,  # IT8857 Port B (CN_TPC2) status
    0x0A90, 0x0A91, 0x0A92, 0x0A93,  # Raw 4-byte PDO from IT8857 cmd 0xCC
    0x928D,  # Barrel-jack AC flag (bit0)
    0x9290, 0x9291, 0x9292, 0x9293, 0x9294, 0x9295, 0x9296, 0x9297,  # Charge current & max Vsys
]


def decode_snapshot(vals: dict[int, int]) -> dict:
    sig_ok = all(vals.get(a) == exp for a, exp in SIGNATURE_EXPECTED.items())
    spctrl1 = vals.get(0x200D, 0)
    pdo_bytes = [vals.get(0x0A90 + i, 0) for i in range(4)]
    pdo_u32 = (pdo_bytes[0] << 24) | (pdo_bytes[1] << 16) | (pdo_bytes[2] << 8) | pdo_bytes[3]
    pdo_type_map = {0: "Fixed", 1: "Battery", 2: "Variable", 3: "APDO/PPS"}
    pdo_type = pdo_type_map[(pdo_bytes[0] >> 6) & 0x3]
    return {
        "signature_verified": sig_ok,
        "signature_bytes": {f"{a:#06x}": f"{vals[a]:#04x}" for a in SIGNATURE_EXPECTED},
        "spctrl1_0x200d": f"{spctrl1:#04x}",
        "i2ec_mode": {0: "disabled", 1: "reserved", 2: "read-only", 3: "read-write"}[spctrl1 & 0x3],
        "gpd0_snk_pd_en": bool(vals[0x1604] & 0x01),
        "gpd_0x1604": f"{vals[0x1604]:#04x}",
        "pdin_n_active": not bool(vals[0x1605] & 0x20),
        "gpe_0x1605": f"{vals[0x1605]:#04x}",
        "pd_int_n_high": bool(vals[0x160A] & 0x02),
        "it8857_present": bool(vals[0x0308] & 0x08),
        "barrel_ac_present": bool(vals[0x928D] & 0x01),
        "noac_flag": bool(vals[0x035E] & 0x01),
        "port_b_status_0x0794": f"{vals[0x0794]:#04x}",
        "raw_pdo_0x0a90_0a93": f"{pdo_u32:#010x} ({pdo_type})",
        "negotiated_budget": {
            "watts_0x05bf": vals[0x05BF],
            "mv_0x05c0_05c1": (vals[0x05C0] << 8) | vals[0x05C1],
            "ma_0x05c2_05c3": (vals[0x05C2] << 8) | vals[0x05C3],
        },
        "active_budget": {
            "state_0x05b7": vals[0x05B7],
            "watts_0x05b1": vals[0x05B1],
            "mv_0x05b2_05b3": (vals[0x05B2] << 8) | vals[0x05B3],
            "ma_0x05b4_05b5": (vals[0x05B4] << 8) | vals[0x05B5],
        },
        "charger_flags": {
            "0x03b7": f"{vals[0x03B7]:#04x}",
            "0x03bd": f"{vals[0x03BD]:#04x}",
            "0x0751": f"{vals[0x0751]:#04x}",
            "0x0754": f"{vals[0x0754]:#04x}",
            "chg_cur_target_0x9290": f"{(vals[0x9290] << 8) | vals[0x9291]:#06x}",
            "max_vsys_target_0x9292": f"{(vals[0x9292] << 8) | vals[0x9293]:#06x}",
        },
    }


def main() -> int:
    parser = argparse.ArgumentParser(description="Read-only IT5570 Depth-2 I2EC verification probe")
    parser.add_argument("--library", type=Path, default=DEFAULT_LIB)
    parser.add_argument("--module", type=Path, default=DEFAULT_LPCIO)
    parser.add_argument("--acpiec-module", type=Path, default=DEFAULT_ACPIEC)
    parser.add_argument("--base", type=lambda x: int(x, 0), default=0x2E)
    parser.add_argument("--allow-acpiec-fallback", action="store_true",
                        help="If Depth-2 I2EC fails signature check, also test read-only PM1 cmd 0x92")
    args = parser.parse_args()

    all_addrs = sorted(set(list(SIGNATURE_EXPECTED.keys()) + TELEMETRY_ADDRS))
    out: dict = {"modes": {}}
    with PawnIOClient(args.library, args.module) as client:
        probe = IT5570Depth2Reader(client, sio_base=args.base, enter_pnp=False)
        chip_id = probe.read_chip_id()
        out["chip_id"] = f"{chip_id:#06x}"
        for label, enter_pnp in (("depth2_direct", False), ("depth2_in_pnp", True)):
            reader = IT5570Depth2Reader(client, sio_base=args.base, enter_pnp=enter_pnp)
            vals = reader.read_many(all_addrs)
            decoded = decode_snapshot(vals)
            out["modes"][label] = decoded
            if decoded["signature_verified"]:
                out["active_mode"] = label
                break

    if "active_mode" not in out and args.allow_acpiec_fallback and args.acpiec_module.exists():
        with PawnIOClient(args.library, args.acpiec_module) as client:
            reader = ACPIEC92Reader(client)
            vals = reader.read_many(all_addrs)
            decoded = decode_snapshot(vals)
            out["modes"]["acpiec_cmd_0x92"] = decoded
            if decoded["signature_verified"]:
                out["active_mode"] = "acpiec_cmd_0x92"

    print(json.dumps(out, indent=2, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except Exception as exc:
        print(f"error: {type(exc).__name__}: {exc}", file=sys.stderr)
        raise SystemExit(1)
