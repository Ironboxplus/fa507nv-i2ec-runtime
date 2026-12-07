"""Tests for FA507NV Power Console local HTTP daemon and live limit re-ramp."""

from __future__ import annotations

import http.server
import json
import sys
import threading
import time
import urllib.request
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "src"))

from hotfix_service import HotfixDaemon, MockECBus, make_handler
from install_autostart import build_task_xml


def _req(url: str, payload: dict | None = None) -> dict:
    data = json.dumps(payload).encode("utf-8") if payload is not None else None
    headers = {"Content-Type": "application/json"} if data is not None else {}
    req = urllib.request.Request(url, data=data, headers=headers, method="POST" if data is not None else "GET")
    with urllib.request.urlopen(req, timeout=5) as resp:
        return json.loads(resp.read().decode("utf-8"))


def test_http_daemon_lifecycle_reramp_and_revert(tmp_path: Path):
    bus = MockECBus(scenario="qc_5v")
    cfg = tmp_path / "cfg.json"
    daemon = HotfixDaemon(
        bus=bus, mode="mock", config_path=cfg,
        poll_interval_s=0.1, acok_poll_s=0.12, ramp_delay_s=0.01,
    )
    httpd = http.server.ThreadingHTTPServer(("127.0.0.1", 0), make_handler(daemon, lambda: None))
    port = httpd.server_address[1]
    t = threading.Thread(target=httpd.serve_forever, kwargs={"poll_interval": 0.05}, daemon=True)
    daemon.start()
    t.start()
    base = f"http://127.0.0.1:{port}"
    try:
        health = _req(f"{base}/api/health")
        assert health["ok"] is True and health["mode"] == "mock"

        st = _req(f"{base}/api/status")
        assert st["isl9238c_id"]["ok"] is True
        assert st["ec"]["gpd0"] is True
        assert st["charger"]["acok"] is True
        assert st["charger"]["acl1_ma"] == 1800
        assert st["classification"]["code"] == "patched_5v_qc"

        # Dynamic live ramp UP to 5v-3a (2800 mA)
        upd = _req(f"{base}/api/config", {"profile": "5v-3a"})
        assert upd["ok"] is True
        assert upd["config"]["target_ma"] == 2800
        assert upd["status"]["charger"]["acl1_ma"] == 2800
        assert cfg.exists()

        # Dynamic live step DOWN + hard upper clamp test
        upd_down = _req(f"{base}/api/config", {"target_ma": 1200})
        assert upd_down["config"]["profile"] == "custom"
        assert upd_down["status"]["charger"]["acl1_ma"] == 1200

        upd_clamp = _req(f"{base}/api/config", {"target_ma": 99999, "vindpm_mv": 100})
        assert upd_clamp["config"]["target_ma"] == 4500
        assert upd_clamp["config"]["vindpm_mv"] == 4096

        # Emergency revert pauses patch and restores GPD0=False
        rev = _req(f"{base}/api/action/revert", {})
        assert rev["ok"] is True
        assert rev["status"]["config"]["enabled"] is False
        assert rev["status"]["ec"]["gpd0"] is False
        assert rev["status"]["classification"]["code"] == "cutoff_qc_5v"

        # History and diag endpoints
        hist = _req(f"{base}/api/history?limit=10")
        assert len(hist["samples"]) >= 1
        diag = _req(f"{base}/api/diag")
        assert "0x4d" in diag["isl9238c"]
        assert "0x1604" in diag["gpios"]

        # Switch mock scenario to 100W PD -> passthrough even when enabled
        _req(f"{base}/api/config", {"enabled": True, "profile": "5v"})
        pd = _req(f"{base}/api/mock/scenario", {"scenario": "pd_100w"})
        assert pd["status"]["classification"]["code"] == "pd_high_power"
        assert pd["status"]["charger"]["acl1_ma"] == 4648

        # Switch to QC brownout scenario -> backs off safely and latches learned cap
        _req(f"{base}/api/config", {"enabled": True, "profile": "5v-3a"})
        br = _req(f"{base}/api/mock/scenario", {"scenario": "qc_brownout"})
        assert br["status"]["controller"]["learned_cap_ma"] is not None
        assert br["status"]["controller"]["learned_cap_ma"] < 2100

        # Reset cap clears learned_cap_ma
        rc = _req(f"{base}/api/action/reset-cap", {})
        assert rc["status"]["controller"]["learned_cap_ma"] is None

        # PPS scenario classification
        pps = _req(f"{base}/api/mock/scenario", {"scenario": "pps_11v"})
        assert pps["status"]["classification"]["code"] == "patched_pps"
    finally:
        httpd.shutdown()
        httpd.server_close()
        daemon.stop("test_end")
        time.sleep(0.05)


def test_task_xml_escapes_and_sets_highest():
    xml = build_task_xml(Path("C:/Python312/pythonw.exe"), Path("C:/a & b/hotfix_service.py"), port=18787)
    assert "<RunLevel>HighestAvailable</RunLevel>" in xml
    assert "<DisallowStartIfOnBatteries>false</DisallowStartIfOnBatteries>" in xml
    assert "a &amp; b" in xml
