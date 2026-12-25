#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""Unit tests for the cross-desktop AI Meter app (headless, no GUI required)."""

import datetime as dt
import json
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "desktop"))
import ai_meter_desktop as app


SAMPLE_PAYLOAD = {
    "collected_at": "2026-12-25T21:42:57Z",
    "services": [
        {
            "id": "claude",
            "ok": True,
            "error": None,
            "windows": [{"label": "5h", "used_pct": 12.4, "resets_at": "2026-12-26T00:00:00Z"}],
            "balance": None,
            "currency": None,
        },
        {
            "id": "codex",
            "ok": False,
            "error": "expired",
            "windows": [],
            "balance": None,
            "currency": None,
        },
        {
            "id": "agy",
            "ok": True,
            "error": None,
            "windows": [{"label": "5h", "used_pct": 64.0, "resets_at": "2026-12-25T23:00:00Z"}],
            "balance": None,
            "currency": None,
        },
        {
            "id": "deepseek",
            "ok": True,
            "error": None,
            "windows": [],
            "balance": 9.77,
            "currency": "USD",
        },
        {
            "id": "ollama",
            "ok": True,
            "error": None,
            "running": True,
            "gpu_mem_used_mb": 2048,
            "gpu_mem_total_mb": 24576,
            "loaded_models": [],
            "models": [],
        },
    ],
}


class TestDesktopHelpers(unittest.TestCase):
    def test_compact_status_respects_show_flags(self):
        cfg = {"show": {"claude": True, "agy": True, "codex": False, "deepseek": True, "ollama": True}}
        out = app.format_compact_status(SAMPLE_PAYLOAD, cfg)
        self.assertEqual(out, "C 12% · A 64% · $9.77 · GPU 2.0/24G")

    def test_waybar_json_warn_class(self):
        cfg = {"show": {"claude": True, "agy": True, "codex": False, "deepseek": True, "ollama": False}}
        wb = app.format_waybar_json(SAMPLE_PAYLOAD, cfg)
        self.assertEqual(wb["class"], "warn")
        self.assertEqual(wb["percentage"], 64)
        self.assertIn("Claude: 5h 12%", wb["tooltip"])
        self.assertNotIn("Codex", wb["tooltip"])

    def test_format_reset_in(self):
        now = dt.datetime(2026, 12, 25, 21, 0, 0, tzinfo=dt.timezone.utc)
        self.assertEqual(app.format_reset_in("2026-12-25T21:45:00Z", now), "in 45m")
        self.assertEqual(app.format_reset_in("2026-12-26T00:30:00Z", now), "in 3h 30m")
        self.assertEqual(app.format_reset_in("2026-12-25T20:00:00Z", now), "soon")

    def test_config_roundtrip(self):
        with tempfile.TemporaryDirectory() as td:
            p = Path(td) / "desktop.json"
            cfg = {"show": {"claude": True, "agy": False, "codex": False, "deepseek": True, "ollama": True}, "interval_sec": 300}
            app.save_config(cfg, p)
            loaded = app.load_config(p)
            self.assertEqual(loaded["interval_sec"], 300)
            self.assertFalse(loaded["show"]["agy"])
            self.assertEqual(p.stat().st_mode & 0o077, 0)


if __name__ == "__main__":
    unittest.main()
