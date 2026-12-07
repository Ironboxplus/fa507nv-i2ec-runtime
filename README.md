# FA507NV USB-C Power Console & Runtime I2EC Hot-Patch

Zero-flash runtime fix & Flutter Windows desktop monitor for the USB-C charging bug on **ASUS TUF Gaming A15 FA507NV** (`BIOS FA507NV.318`, `EC 3.14`, `IT5570VG-256/CX`, `IT8857FN/DX`, `ISL9238CHRTZ-T`, board `DA0NJSMBAD0`).

Uses already-signed **PawnIO** (`LpcIO.bin`) over IT5570 **Depth-2 SuperIO I2EC** (`D2ADR=0x2E`, `D2DAT=0x2F`) — **no EC flashing, no unsigned drivers, no `ACPI.sys` (`0x62/0x66`) contention, and all hardware protections (`OVP/OCP/UVLO/OTP/ROLE_RESULT#`) remain intact.**

## Verified Breakthrough (Live Hardware)

Earlier probes assumed I2EC was blocked because they wrote SIO Depth-1 reserved registers `0x11/0x10/0x12` directly and tested a non-existent dedicated `0x681–0x683` window. Using IT5570 **Depth-2 indirect registers (`0x2E/0x2F`)** confirmed:

- 9/9 H2RAM signature bytes (`0x105A..0x1079`) match `FA507NV.318` firmware verbatim.
- `SPCTRL1 (0x200D) = 0xC3` (`I2EC = read-write`, enabled by stock boot table `0x5757`).
- Direct SMBus Channel 4 (`0x1CA0`) reads/writes to `ISL9238C (0x12, 0x0049/0x000C)` and `IT8857 (0x98)` return `HOSTA = 0x02`, cleanly synchronized via EC's native pause flag `XRAM[0x030E] bit 1` (always restored in `finally`).
- **Live QC 5V verification** (under ~49 W baseline load):
  - `ISL9238C` `ACOK (0x4D bit 14)` asserts reliably at **1.25 s** (`t_ADP_DEB` debounce) in **Boost mode (`state_bits = 1`)**.
  - **1500 mA (~7.5 W)**: zero brownout (`VINDPM 0x0D00 ≈ 4440 mV`), `Vbat +170 mV`, smoothed net discharge `-49.5 W → -39.8 W`, clean auto-revert.
  - **2800 mA (~14 W)**: 9/9 ramp steps passed (`768..2800 mA`), `Vbat +234 mV` peak, smoothed net discharge `-49.3 W → -36.6 W`, coulomb-counter drain `-31.9 W`, clean auto-revert.

## Charger Protocol Matrix

| Charger / Protocol | Handshake | Voltage / Power | Status |
| --- | --- | --- | --- |
| High-power Fixed PD (≥45W, C→C) | CC line | 20V (45–100W) | Native passthrough (yields automatically) |
| QC / plain 5V (direct A→C cable) | None (D+/D- wired straight to CPU) | 5V up to ~2.8A (~14W) | **Verified live** (`5v` / `5v-3a`) |
| QC 9V / 12V + external decoy cable | Inline decoy chip | 9V / 12V (18–24W) | Supported by hardware (`9v` / `12v`) |
| Low-power Fixed PD (<45W, C→C) | CC line | 9V / 12V / 15V | Boost logic implemented (unlocks 512 mA cap) |
| PPS APDO (9–11V, C→C) | CC line | 9–11V (~30–50W) | Same EC zero-budget branch covered (`pps-11v`, awaiting live PPS capture for `0xCC` auto-detect) |

## Repository Layout

- `src/probe_ec_i2ec_d2.py` — 100% read-only Depth-2 I2EC baseline probe
- `src/inspect_pd_charger.py` — self-elevating read-only EC + ISL9238C + IT8857 snapshot tool
- `src/fa507nv_pd_hotfix.py` — core state-machine injector, VINDPM + ACOK current ramp, signed EC battery reader (`0x0344..0x034B`), CLI `--mode test|daemon`
- `src/hotfix_service.py` — elevated localhost HTTP daemon (`127.0.0.1:18787`, `--mode live|mock`)
- `src/install_autostart.py` — one-time UAC Windows Scheduled Task helper (`FA507NV_USB_C_Hotfix_Daemon`, zero UAC prompts afterwards)
- `src/launch_ui.py` — convenience launcher for daemon + Flutter UI
- `app/` — zero-third-party-dependency **Flutter Windows Desktop** console (`实时 / 寄存器 / 服务`)
- `tests/` — Python unit & HTTP daemon integration tests
- `.github/workflows/ci.yml` — builds & tests Python (`ubuntu-24.04` + `windows-latest`), PawnIO module, and Flutter Windows x64 release zip artifact (`fa507nv-power-console-windows-x64`)

## Quick Start (Portable Actions Artifact)

1. Ensure signed [PawnIO](https://pawnio.eu/) (with `LpcIO.bin`) and Python 3.11+ are installed on Windows.
2. Download `fa507nv-power-console-windows-x64` from the latest green GitHub Actions run and unzip it.
3. Run `fa507nv_charge_ui.exe` (or `python launch_ui.py`).
4. Optional zero-UAC startup: click **服务 → 安装并启动** (accept UAC once) or run:
   ```powershell
   python backend\install_autostart.py install
   ```

> **CLI-only 20s controlled test (auto-reverts):**
> ```powershell
> python src\fa507nv_pd_hotfix.py --mode test --profile 5v --duration 20
> ```
>
> No firmware image is modified or flashed by this project.
