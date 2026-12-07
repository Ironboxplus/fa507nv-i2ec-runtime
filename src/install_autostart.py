#!/usr/bin/env python3
"""Install / uninstall / control the elevated Windows Scheduled Task for FA507NV Power Daemon.

One-time UAC prompt installs task `FA507NV_USB_C_Hotfix_Daemon` running `pythonw.exe hotfix_service.py`
at logon with Highest privileges (no console window, zero future UAC prompts when opening the Flutter UI).
"""

from __future__ import annotations

import argparse
import ctypes
import subprocess
import sys
from pathlib import Path
from xml.sax.saxutils import escape

HERE = Path(__file__).resolve().parent
SERVICE_SCRIPT = HERE / "hotfix_service.py"
TASK_NAME = "FA507NV_USB_C_Hotfix_Daemon"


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


def resolve_pythonw() -> Path:
    exe = Path(sys.executable)
    pw = exe.with_name("pythonw.exe")
    return pw if pw.exists() else exe


def build_task_xml(python_exe: Path, script_path: Path, port: int = 18787) -> str:
    cmd = escape(str(python_exe))
    args = escape(f'"{script_path}" --mode live --no-elevate --port {port}')
    workdir = escape(str(script_path.parent))
    return f"""<?xml version="1.0" encoding="UTF-16"?>
<Task version="1.2" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task">
  <RegistrationInfo>
    <Description>FA507NV USB-C Low-Power / QC / PPS Runtime Hot-Patch Localhost Daemon (PawnIO LpcIO)</Description>
  </RegistrationInfo>
  <Triggers>
    <LogonTrigger>
      <Enabled>true</Enabled>
      <Delay>PT3S</Delay>
    </LogonTrigger>
  </Triggers>
  <Principals>
    <Principal id="Author">
      <LogonType>InteractiveToken</LogonType>
      <RunLevel>HighestAvailable</RunLevel>
    </Principal>
  </Principals>
  <Settings>
    <MultipleInstancesPolicy>IgnoreNew</MultipleInstancesPolicy>
    <DisallowStartIfOnBatteries>false</DisallowStartIfOnBatteries>
    <StopIfGoingOnBatteries>false</StopIfGoingOnBatteries>
    <AllowHardTerminate>true</AllowHardTerminate>
    <StartWhenAvailable>true</StartWhenAvailable>
    <RunOnlyIfNetworkAvailable>false</RunOnlyIfNetworkAvailable>
    <AllowStartOnDemand>true</AllowStartOnDemand>
    <Enabled>true</Enabled>
    <Hidden>true</Hidden>
    <ExecutionTimeLimit>PT0S</ExecutionTimeLimit>
    <RestartOnFailure>
      <Interval>PT1M</Interval>
      <Count>3</Count>
    </RestartOnFailure>
  </Settings>
  <Actions Context="Author">
    <Exec>
      <Command>{cmd}</Command>
      <Arguments>{args}</Arguments>
      <WorkingDirectory>{workdir}</WorkingDirectory>
    </Exec>
  </Actions>
</Task>
"""


def run_schtasks(args: list[str]) -> subprocess.CompletedProcess[str]:
    return subprocess.run(["schtasks", *args], capture_output=True, text=True, check=False)


def main() -> int:
    parser = argparse.ArgumentParser(description="Manage FA507NV Power Daemon auto-start task")
    parser.add_argument("action", choices=["install", "uninstall", "start", "stop", "status"])
    parser.add_argument("--port", type=int, default=18787)
    parser.add_argument("--no-pause", action="store_true")
    args = parser.parse_args()

    if args.action == "status":
        r = run_schtasks(["/Query", "/TN", TASK_NAME, "/FO", "LIST"])
        print(r.stdout or r.stderr)
        return r.returncode

    if not is_admin():
        relaunch_as_admin()
        return 0

    if args.action == "install":
        pw = resolve_pythonw()
        xml_path = HERE / ".task_def.tmp.xml"
        xml_path.write_text(build_task_xml(pw, SERVICE_SCRIPT, port=args.port), encoding="utf-16")
        try:
            r = run_schtasks(["/Create", "/TN", TASK_NAME, "/XML", str(xml_path), "/F"])
            print(r.stdout.strip() or r.stderr.strip())
            if r.returncode != 0:
                return r.returncode
            r2 = run_schtasks(["/Run", "/TN", TASK_NAME])
            print(r2.stdout.strip() or r2.stderr.strip())
            print(f"\n已安装并启动免 UAC 后台任务: {TASK_NAME} (端口 127.0.0.1:{args.port})")
        finally:
            xml_path.unlink(missing_ok=True)
    elif args.action == "uninstall":
        run_schtasks(["/End", "/TN", TASK_NAME])
        r = run_schtasks(["/Delete", "/TN", TASK_NAME, "/F"])
        print(r.stdout.strip() or r.stderr.strip())
    elif args.action == "start":
        r = run_schtasks(["/Run", "/TN", TASK_NAME])
        print(r.stdout.strip() or r.stderr.strip())
    elif args.action == "stop":
        r = run_schtasks(["/End", "/TN", TASK_NAME])
        print(r.stdout.strip() or r.stderr.strip())

    if not args.no_pause:
        input("\n按 Enter 关闭窗口...")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
