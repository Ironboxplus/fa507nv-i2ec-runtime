#!/usr/bin/env python3
"""Convenience launcher for FA507NV Power Console (Flutter UI + optional daemon start)."""

from __future__ import annotations

import argparse
import ctypes
import subprocess
import sys
import time
import urllib.request
from pathlib import Path

HERE = Path(__file__).resolve().parent


def daemon_alive(port: int) -> bool:
    try:
        with urllib.request.urlopen(f"http://127.0.0.1:{port}/api/health", timeout=0.6) as r:
            return r.status == 200
    except Exception:
        return False


def find_service_script() -> Path | None:
    for p in (HERE / "backend" / "hotfix_service.py", HERE / "hotfix_service.py", HERE / "src" / "hotfix_service.py"):
        if p.exists():
            return p
    return None


def find_ui_exe() -> Path | None:
    for p in (
        HERE / "fa507nv_charge_ui.exe",
        HERE.parent / "dist" / "fa507nv_charge_ui.exe",
        HERE.parent / "app" / "build" / "windows" / "x64" / "runner" / "Release" / "fa507nv_charge_ui.exe",
    ):
        if p.exists():
            return p
    return None


def start_daemon(script: Path, mode: str, port: int) -> None:
    py = Path(sys.executable)
    pyw = py.with_name("pythonw.exe")
    exe = pyw if pyw.exists() else py
    if mode == "mock":
        subprocess.Popen([str(exe), str(script), "--mode", "mock", "--port", str(port)], cwd=str(script.parent))
    else:
        params = f'"{script}" --mode live --port {port}'
        ctypes.windll.shell32.ShellExecuteW(None, "runas", str(exe), params, str(script.parent), 0)


def main() -> int:
    parser = argparse.ArgumentParser(description="Launch FA507NV Power Console")
    parser.add_argument("--mode", choices=["live", "mock", "ui-only"], default="live")
    parser.add_argument("--port", type=int, default=18787)
    args = parser.parse_args()

    if args.mode != "ui-only" and not daemon_alive(args.port):
        svc = find_service_script()
        if svc is not None:
            start_daemon(svc, args.mode, args.port)
            for _ in range(12):
                if daemon_alive(args.port):
                    break
                time.sleep(0.25)

    ui = find_ui_exe()
    if ui is None:
        print("UI executable (fa507nv_charge_ui.exe) not found next to this script.", file=sys.stderr)
        print("Download the latest Windows artifact from GitHub Actions (`fa507nv-power-console-windows-x64`).")
        return 1

    subprocess.Popen([str(ui)], cwd=str(ui.parent))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
