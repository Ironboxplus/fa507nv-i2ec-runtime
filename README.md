# FA507NV USB-C Power Console & Windows Service

Zero-flash runtime fix, standalone native **Windows Service (`FA507NVPowerService`)**, and **Flutter Windows Desktop** control console — packaged into a **single portable `FA507NV-Power-Console.exe`** (zero Python runtime required).

Targets **ASUS TUF Gaming A15 FA507NV** (`BIOS FA507NV.318`, `EC 3.14`, `IT5570VG-256/CX`, `IT8857FN/DX`, `ISL9238CHRTZ-T`, board `DA0NJSMBAD0`), using already-signed **PawnIO** (`PawnIOLib.dll` + embedded official signed `LpcIO.bin` 0.2.12) over IT5570 **Depth-2 SuperIO I2EC** (`D2ADR=0x2E`, `D2DAT=0x2F`).

> No EC firmware is flashed, no unsigned drivers are loaded, `0x62/0x66` (`ACPI.sys`) is never touched, and all hardware protections (`OVP/OCP/UVLO/OTP/ROLE_RESULT#`) remain intact.

## Quick Start (All-in-One Single EXE — Zero Python Required)

1. Install signed [PawnIO](https://pawnio.eu/) (provides `PawnIO.sys` + `C:\Program Files\PawnIO\PawnIOLib.dll`).
2. Download **`FA507NV-Power-Console.exe`** from the latest green GitHub Actions artifact (`FA507NV-Power-Console-windows-x64`).
3. Double-click **`FA507NV-Power-Console.exe`** to open the Flutter console.
4. Click **一键安装并启动系统服务** (1 UAC prompt):
   - Installs standalone `fa507nv_power_service.exe` to `C:\ProgramData\FA507NVPowerConsole\`.
   - Registers genuine Windows Service **`FA507NVPowerService`** (`LocalSystem`, Automatic start, failure auto-restart).
   - Starts immediately on `127.0.0.1:18787` — zero UAC ever again, even across reboots or if you move/delete the single EXE.
   - Cleanly reverts `GPD0=0` and restores `0x030E` on Service Stop / Windows Shutdown.

### Standalone Headless Windows Service CLI

You can also download **`fa507nv_power_service.exe`** separately (`fa507nv-power-service-windows-x64`) or invoke it via `FA507NV-Power-Console.exe --service <cmd>`:

```powershell
# Run as Administrator:
fa507nv_power_service.exe install     # Copy to ProgramData, register FA507NVPowerService, start
fa507nv_power_service.exe status      # Print JSON service status
fa507nv_power_service.exe stop        # Cleanly revert EC and stop service
fa507nv_power_service.exe start       # Start service
fa507nv_power_service.exe restart     # Restart service
fa507nv_power_service.exe uninstall   # Stop and delete Windows Service

# No admin required — launch mock simulator for UI preview:
fa507nv_power_service.exe run --mode mock --port 18787
```

## Verified Live Hardware Results

- **Depth-2 I2EC (`0x2E/0x2F`)**: 9/9 H2RAM signature bytes (`0x105A..0x1079`) matched verbatim, `SPCTRL1 (0x200D) = 0xC3` (`I2EC = read-write`).
- **SMBus Ch4 (`0x1CA0`)**: Verified `ISL9238C (0x12, Mfr=0x0049, Dev=0x000C)` and `IT8857 (0x98)` with EC quiesce bit `0x030E bit1` always restored in `defer`/`finally`.
- **Live QC 5V (under ~49 W system load)**:
  - `ISL9238C` `ACOK (0x4D bit14)` asserts reliably at **1.25 s** (`t_ADP_DEB`) in **Boost mode (`state=1`)**.
  - **1500 mA (~7.5 W)**: zero brownout (`VINDPM 0x0D00 ≈ 4440 mV`), `Vbat +170 mV`, smoothed net discharge `-49.5 W → -39.8 W`.
  - **2800 mA (~14 W)**: 9/9 ramp steps passed, `Vbat +234 mV` peak, smoothed net discharge `-49.3 W → -36.6 W`, coulomb-counter drain `-31.9 W`, clean auto-revert.

## Charger Protocol Matrix

| Charger / Protocol | Handshake | Voltage / Power | Status |
| --- | --- | --- | --- |
| High-power Fixed PD (≥45W, C→C) | CC line | 20V (45–100W) | Native passthrough (yields automatically) |
| QC / plain 5V (direct A→C cable) | None (D+/D- wired straight to CPU) | 5V up to ~2.8A (~14W) | **Verified live** (`5v` / `5v-3a`) |
| QC 9V / 12V + external decoy cable | Inline decoy chip | 9V / 12V (18–24W) | Supported by hardware (`9v` / `12v`) |
| Low-power Fixed PD (<45W, C→C) | CC line | 9V / 12V / 15V | Boost logic implemented (unlocks 512 mA cap) |
| PPS APDO (9–11V, C→C) | CC line | 9–11V (~30–50W) | Same EC zero-budget branch covered (`pps-11v`, awaiting live PPS capture for `0xCC` auto-detect) |

## Repository Layout

- `service/` — Standalone native Go Windows Service (`FA507NVPowerService`, embeds verified signed `LpcIO.bin`)
- `app/` — Zero-third-party-dependency Flutter Windows Desktop console (`实时 / 寄存器 / 服务`)
- `packager/` — Pure-Go Win32 GUI single-EXE bundler (`FA507NV-Power-Console.exe`)
- `src/` & `tests/` — Original Python probe/inspector/CLI tools and unit tests
- `.github/workflows/ci.yml` — Automated cross-platform tests & single-EXE + standalone service release builds
