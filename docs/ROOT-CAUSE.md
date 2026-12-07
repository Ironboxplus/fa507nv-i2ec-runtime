# Root Cause Analysis — FA507NV.318 USB-C Charging & I2EC Transport

## 1. Correction to Earlier "Blocked I2EC" Conclusion

The earlier session concluded runtime EC patching was impossible because two unrelated bugs produced all-`0x00` reads:

1. **Wrong SuperIO depth**: It wrote SIO index `0x11/0x10/0x12` directly (Depth-1 reserved registers) instead of IT5570 **Depth-2 indirect I2EC** registers `D2ADR (0x2E)` and `D2DAT (0x2F)`.
2. **Wrong I2EC window**: `0x681–0x683` came from a different vendor's IT5571 firmware (`PI2ECH/PI2ECL` are unused on FA507NV).

Ghidra 12.2 disassembly of `FA507NV.318` EC boot table `0x5757` (loaded by `0x146E7`) and live Depth-2 reads via signed `PawnIO 2.2.0` + `LpcIO.bin` prove `XRAM[0x200D] (SPCTRL1) = 0xC3` (`I2ECCTRL = 11b` = **read-write**), never locked down, with 9/9 H2RAM constants (`0x105A..0x1079`) verified live.

## 2. Why Non-PD (QC / 5V) and PPS Show "Charging" While Draining

1. **Fake online icon (`PU5701` before the switch)**: `PU5701 (G682H09TT12U)` senses `+VBUS` **upstream** of `PU5702 (KTS1693)` through `200k / 47k` (`4.73 V` threshold) and pulls `PDIN# (GPE5, 0x1605 bit5)` low. Windows therefore sees `PowerOnline = True` even when input is physically disconnected.
2. **EC clears budget & disables `GPD0`**: In `pd_read_entry (0x1BC47)`:
   - Non-PD sink (`0x0794 = 0x80/0x81`, bit 6 = 0) jumps directly to `0x1BE50` (`pd_clear_budget`).
   - PPS APDO (`0x0A90 & 0xC0 == 0xC0`) explicitly checks `if (type == 0xC0) goto 0x1BE50`.
   - `pd_state_machine (0x1BE64)` clears `GPD0 (0x1604 bit0 = SNK_PD_EN_EC_R)`, turning off `PU5702` so `ISL9238C` reports `0x4D = 0x0116` (`ACOK bit14 = 0`), `0x3F = 0x0200 (512 mA)`, `0x14 = 0`.
3. **Low-power Fixed PD (`<45W`) throttled to 512 mA**: Stock wattage table (`0x599B`) asserts `GPD0 = 1` but locks `ISL9238C 0x3F (ACL1) = 0x0200 (512 mA)`.
4. **Hardware boundary for direct A→C QC 9V/12V**: On `DA0NJSMBAD0`, `CN_TPC2` `DP_CON_L / DM_CON_L` route through choke `SL2` directly to the AMD CPU without a QC/SCP D+/D- protocol transmitter. Direct A→C therefore stays at 5V; external QC 9V/12V decoy cables (and C→C PD/PPS 9–20V) are fully supported by `ISL9238C` (3.2–23.4 V buck-boost).

## 3. Safe Runtime Fix & Live Verification

- `pd_read_entry(0)` exits early whenever `PD_INT# (0x160A bit1) == 1` (steady state). Injecting a non-zero soft-start budget (`0x05C0..0x05C3 = 5000mV/1500mA`, `0x05BF = 15W`) invokes stock `pd_state_machine` to assert `GPD0`, start at `512 mA`, set `0x03B7 bit2` (preventing EC from overwriting `0x3F`), and unlock `0x14`.
- Wait for `ISL9238C` `t_ADP_DEB` debounce (~**1.25 s** measured live) until `0x4D bit14 (ACOK) == 1` (`0x4536`, Boost `state_bits = 1`).
- Synchronize SMBus Channel 4 (`0x1CA0`) via EC's native quiesce bit `XRAM[0x030E] bit1` (restored in `finally`), write hardware `VINDPM (0x4B)`, and ramp `ACL1 (0x3F, 1 mA/LSB @ 20 mΩ PR3049)` in `256 mA` steps checking `ACOK` after every step. On brownout, step back and latch `learned_cap_ma` until unplug.
- Unplugging pulses `PD_INT#` low so stock EC clears `0x05BF` and turns off `GPD0` automatically.
- Direct signed smart-battery telemetry was confirmed at EC ACPI RAM `0x0344..0x034B` (`0x0346` signed `int16 LE` mA `MBCT`, `0x0348` `uint16 LE` mAh `RCAP`, `0x034A` `uint16 LE` mV `MBVT`).

## 4. Key Live Hardware Gotchas Recorded

- `ISL9238C 0x4D` `ACOK` is **`bit 14 (0x4000)`** (`0x4556`/`0x4536` active vs `0x0116` idle), not bit 12.
- High XDATA `0x92xx` is unreliable via Depth-2 I2EC; always read barrel-AC status from lower-4K DLM **`0x03BD bit 0`**.
- `ISL9238C` `t_ADP_DEB` debounce on `GPD0` enable is ~`1.25 s` (poll up to `3.0 s`).
