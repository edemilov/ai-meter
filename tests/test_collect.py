# SPDX-License-Identifier: GPL-2.0-or-later
# SPDX-FileCopyrightText: 2026 Emil Emilov
"""Unit tests for AI Meter collector (collect.py) using mocked/recorded sample replies."""

from __future__ import annotations

import json
import os
import stat
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

TOOLS_DIR = Path(__file__).resolve().parent.parent / "contents" / "tools"
sys.path.insert(0, str(TOOLS_DIR))

import collect  # noqa: E402


class FakeProc:
    def __init__(self, returncode: int = 0, stdout: str = "", stderr: str = ""):
        self.returncode = returncode
        self.stdout = stdout
        self.stderr = stderr


class TestClaudeCollector(unittest.TestCase):
    def _write_creds(self, tmpdir: str, payload: dict) -> str:
        p = os.path.join(tmpdir, "creds.json")
        with open(p, "w", encoding="utf-8") as f:
            json.dump(payload, f)
        return p

    def test_normal_usage(self):
        with tempfile.TemporaryDirectory() as td:
            p = self._write_creds(td, {
                "claudeAiOauth": {
                    "accessToken": "FAKE_CLAUDE_TOKEN_DO_NOT_LEAK",
                    "expiresAt": 2000000000000,
                }
            })

            def fake_http(url, headers, timeout):
                self.assertEqual(url, collect.CLAUDE_USAGE_URL)
                self.assertEqual(headers["Authorization"], "Bearer FAKE_CLAUDE_TOKEN_DO_NOT_LEAK")
                return 200, {
                    "five_hour": {"utilization": 74.0, "utilization_precise": 73.6, "resets_at": "2026-12-25T23:00:00+00:00"},
                    "seven_day": {"utilization": 92.0, "utilization_precise": 91.8, "resets_at": "2027-01-01T08:00:00+00:00"},
                }, None

            res = collect.collect_claude(cred_path=p, http_get=fake_http, now_epoch=1798000000.0)
            self.assertTrue(res["ok"])
            self.assertIsNone(res["error"])
            self.assertEqual(len(res["windows"]), 2)
            self.assertEqual(res["windows"][0], {"label": "5h", "used_pct": 73.6, "resets_at": "2026-12-25T23:00:00+00:00"})
            self.assertEqual(res["windows"][1], {"label": "7d", "used_pct": 91.8, "resets_at": "2027-01-01T08:00:00+00:00"})
            self.assertNotIn("FAKE_CLAUDE_TOKEN_DO_NOT_LEAK", json.dumps(res))

    def test_expired_local_timestamp(self):
        with tempfile.TemporaryDirectory() as td:
            p = self._write_creds(td, {
                "claudeAiOauth": {
                    "accessToken": "FAKE_EXPIRED_TOKEN",
                    "expiresAt": 1700000000000,
                }
            })
            called = []
            res = collect.collect_claude(cred_path=p, http_get=lambda *a: called.append(a), now_epoch=1798000000.0)
            self.assertFalse(res["ok"])
            self.assertEqual(res["error"], "open Claude once to sign in again")
            self.assertEqual(called, [])

    def test_http_401_expired_login(self):
        with tempfile.TemporaryDirectory() as td:
            p = self._write_creds(td, {
                "claudeAiOauth": {"accessToken": "FAKE_TOK", "expiresAt": 2000000000000}
            })
            res = collect.collect_claude(
                cred_path=p,
                http_get=lambda u, h, t: (401, None, "HTTP 401"),
                now_epoch=1798000000.0,
            )
            self.assertFalse(res["ok"])
            self.assertEqual(res["error"], "open Claude once to sign in again")

    def test_timeout_and_missing_file(self):
        res_missing = collect.collect_claude(cred_path="/nonexistent/claude-creds.json")
        self.assertFalse(res_missing["ok"])
        self.assertEqual(res_missing["error"], "open Claude once to sign in again")

        with tempfile.TemporaryDirectory() as td:
            p = self._write_creds(td, {
                "claudeAiOauth": {"accessToken": "FAKE_TOK", "expiresAt": 2000000000000}
            })
            res_to = collect.collect_claude(
                cred_path=p,
                http_get=lambda u, h, t: (0, None, "timeout"),
                now_epoch=1798000000.0,
            )
            self.assertFalse(res_to["ok"])
            self.assertEqual(res_to["error"], "timeout")


class TestCodexCollector(unittest.TestCase):
    def _write_auth(self, tmpdir: str, payload: dict) -> str:
        p = os.path.join(tmpdir, "auth.json")
        with open(p, "w", encoding="utf-8") as f:
            json.dump(payload, f)
        return p

    def test_normal_usage(self):
        with tempfile.TemporaryDirectory() as td:
            p = self._write_auth(td, {
                "tokens": {"access_token": "FAKE_CODEX_TOK", "account_id": "acct_123"}
            })

            def fake_http(url, headers, timeout):
                self.assertEqual(url, collect.CODEX_USAGE_URL)
                self.assertEqual(headers["ChatGPT-Account-Id"], "acct_123")
                return 200, {
                    "rate_limit": {
                        "primary_window": {"used_percent": 71.0, "reset_at": 1798255200},
                        "secondary_window": {"used_percent": 35.5, "reset_at": 1798800000},
                    }
                }, None

            res = collect.collect_codex(auth_path=p, http_get=fake_http)
            self.assertTrue(res["ok"])
            self.assertEqual(res["windows"][0]["label"], "5h")
            self.assertEqual(res["windows"][0]["used_pct"], 71.0)
            self.assertTrue(res["windows"][0]["resets_at"].endswith("Z"))
            self.assertEqual(res["windows"][1]["label"], "7d")
            self.assertEqual(res["windows"][1]["used_pct"], 35.5)
            self.assertNotIn("FAKE_CODEX_TOK", json.dumps(res))

    def test_http_401_expired(self):
        with tempfile.TemporaryDirectory() as td:
            p = self._write_auth(td, {"tokens": {"access_token": "FAKE_CODEX_TOK"}})
            res = collect.collect_codex(auth_path=p, http_get=lambda u, h, t: (401, None, "HTTP 401"))
            self.assertFalse(res["ok"])
            self.assertEqual(res["error"], "open Codex once to sign in again")


class TestAgyCollector(unittest.TestCase):
    def test_normal_usage_gemini_and_nonzero_3p(self):
        sample = {
            "status": "SUCCESS",
            "command": {
                "name": "usage",
                "data": {
                    "groups": [
                        {
                            "name": "Gemini Models",
                            "buckets": [
                                {"id": "gemini-weekly", "window": "weekly", "remaining_fraction": 0.25, "reset_time": "2026-12-30T21:05:03Z"},
                                {"id": "gemini-5h", "window": "5h", "remaining_fraction": 0.08, "reset_time": "2026-12-25T23:48:21Z"},
                            ],
                        },
                        {
                            "name": "Claude and GPT models",
                            "buckets": [
                                {"id": "3p-weekly", "window": "weekly", "remaining_fraction": 1.0},
                                {"id": "3p-5h", "window": "5h", "remaining_fraction": 0.85, "reset_time": "2026-12-25T22:00:00Z"},
                            ],
                        },
                    ]
                },
            },
        }
        res = collect.collect_agy(
            agy_bin="/usr/bin/agy",
            run_cmd=lambda *a, **kw: FakeProc(0, json.dumps(sample), ""),
        )
        self.assertTrue(res["ok"])
        self.assertEqual([w["label"] for w in res["windows"]], ["5h", "7d", "3P 5h"])
        self.assertEqual(res["windows"][0]["used_pct"], 92.0)
        self.assertEqual(res["windows"][1]["used_pct"], 75.0)
        self.assertEqual(res["windows"][2]["used_pct"], 15.0)

    def test_unauthenticated_and_timeout(self):
        res_auth = collect.collect_agy(
            agy_bin="/usr/bin/agy",
            run_cmd=lambda *a, **kw: FakeProc(1, "", "Error: unauthenticated, please sign in"),
        )
        self.assertFalse(res_auth["ok"])
        self.assertEqual(res_auth["error"], "open agy once to sign in again")

        def raise_timeout(*a, **kw):
            raise subprocess.TimeoutExpired(cmd="agy", timeout=10)

        res_to = collect.collect_agy(agy_bin="/usr/bin/agy", run_cmd=raise_timeout)
        self.assertFalse(res_to["ok"])
        self.assertEqual(res_to["error"], "timeout")


class TestDeepSeekCollector(unittest.TestCase):
    def test_normal_balance_and_no_secret_leak(self):
        with tempfile.TemporaryDirectory() as td:
            p = os.path.join(td, "deepseek.env")
            with open(p, "w", encoding="utf-8") as f:
                f.write("export DEEPSEEK_API_KEY='sk-FAKE_SECRET_KEY_12345'\n")
            os.chmod(p, 0o600)

            def fake_http(url, headers, timeout):
                self.assertEqual(url, collect.DEEPSEEK_BALANCE_URL)
                self.assertEqual(headers["Authorization"], "Bearer sk-FAKE_SECRET_KEY_12345")
                return 200, {
                    "is_available": True,
                    "balance_infos": [{"currency": "USD", "total_balance": "9.77"}],
                }, None

            res = collect.collect_deepseek(env_path=p, http_get=fake_http)
            self.assertTrue(res["ok"])
            self.assertEqual(res["balance"], 9.77)
            self.assertEqual(res["currency"], "USD")
            self.assertNotIn("sk-FAKE_SECRET_KEY_12345", json.dumps(res))

    def test_rejects_world_readable_key_file(self):
        with tempfile.TemporaryDirectory() as td:
            p = os.path.join(td, "deepseek.env")
            with open(p, "w", encoding="utf-8") as f:
                f.write("DEEPSEEK_API_KEY=sk-test\n")
            os.chmod(p, 0o644)
            res = collect.collect_deepseek(env_path=p)
            self.assertFalse(res["ok"])
            self.assertEqual(res["error"], "key file permissions too open")

    def test_http_401(self):
        with tempfile.TemporaryDirectory() as td:
            p = os.path.join(td, "deepseek.env")
            with open(p, "w", encoding="utf-8") as f:
                f.write("DEEPSEEK_API_KEY=sk-bad\n")
            os.chmod(p, 0o600)
            res = collect.collect_deepseek(env_path=p, http_get=lambda u, h, t: (401, None, "HTTP 401"))
            self.assertFalse(res["ok"])
            self.assertEqual(res["error"], "invalid API key")


class TestOllamaCollector(unittest.TestCase):
    def test_running_with_loaded_model_and_gpu(self):
        def fake_http(url, headers, timeout):
            if url.endswith("/api/tags"):
                return 200, {
                    "models": [
                        {"name": "qwen3.8-27b:latest", "size": 16810714639, "modified_at": "2026-12-16T23:07:49+02:00"},
                    ]
                }, None
            if url.endswith("/api/ps"):
                return 200, {
                    "models": [{"name": "qwen3.8-27b:latest", "size_vram": 18253611008}]
                }, None
            return 404, None, "HTTP 404"

        def fake_cmd(cmd, **kw):
            if "amd-smi" in cmd[0]:
                return FakeProc(0, json.dumps({
                    "gpu_data": [{"gpu": 0, "mem_usage": {"total_vram": {"value": 24560}, "used_vram": {"value": 18500}}}]
                }))
            if "is-active" in cmd:
                return FakeProc(0, "active\n")
            return FakeProc(1, "")

        res = collect.collect_ollama(http_get=fake_http, run_cmd=fake_cmd)
        self.assertTrue(res["ok"])
        self.assertTrue(res["running"])
        self.assertEqual(res["gpu_mem_used_mb"], 18500)
        self.assertEqual(res["gpu_mem_total_mb"], 24560)
        self.assertEqual(len(res["loaded_models"]), 1)
        self.assertEqual(res["loaded_models"][0]["name"], "qwen3.8-27b:latest")
        self.assertEqual(len(res["models"]), 1)

    def test_stopped_ollama(self):
        def fake_http(url, headers, timeout):
            return 0, None, "unreachable"

        def fake_cmd(cmd, **kw):
            if "amd-smi" in cmd[0]:
                return FakeProc(0, json.dumps({
                    "gpu_data": [{"gpu": 0, "mem_usage": {"total_vram": {"value": 24560}, "used_vram": {"value": 1200}}}]
                }))
            return FakeProc(3, "inactive\n")

        res = collect.collect_ollama(http_get=fake_http, run_cmd=fake_cmd)
        self.assertTrue(res["ok"])
        self.assertFalse(res["running"])
        self.assertEqual(res["models"], [])
        self.assertEqual(res["loaded_models"], [])
        self.assertEqual(res["gpu_mem_used_mb"], 1200)
        self.assertEqual(res["gpu_mem_total_mb"], 24560)


class TestCacheWrite(unittest.TestCase):
    def test_write_cache_0600(self):
        with tempfile.TemporaryDirectory() as td:
            cpath = os.path.join(td, "sub", "last.json")
            payload = {"collected_at": "2026-12-25T19:00:00Z", "services": []}
            collect.write_cache(payload, cache_path=cpath)
            self.assertTrue(os.path.isfile(cpath))
            mode = stat.S_IMODE(os.stat(cpath).st_mode)
            self.assertEqual(mode, 0o600)
            with open(cpath, "r", encoding="utf-8") as f:
                self.assertEqual(json.load(f), payload)


if __name__ == "__main__":
    unittest.main()
