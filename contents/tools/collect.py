#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
# SPDX-FileCopyrightText: 2026 Emil Emilov
"""AI Meter data collector (Python 3 standard library only).

Collects usage/quota/balance/local-model state for:
  - claude   (Anthropic OAuth usage endpoint, read-only local credentials)
  - codex    (OpenAI/ChatGPT wham usage endpoint, read-only local auth.json)
  - agy      (Antigravity CLI `agy usage --json`)
  - deepseek (Official DeepSeek balance endpoint, 0600 env file)
  - ollama   (Local Ollama API + systemd service state + AMD GPU VRAM)

Security guarantees:
  - Existing logins are read-only and sent ONLY to their own service's host.
  - Tokens/keys are NEVER printed, logged, cached, copied, or refreshed.
  - The cache (~/.cache/ai-meter/last.json) stores ONLY the sanitized JSON output.
"""

from __future__ import annotations

import concurrent.futures
import datetime as dt
import glob
import json
import os
import re
import shutil
import stat
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request
from typing import Any

HTTP_TIMEOUT = 8.0
SUBPROC_TIMEOUT = 10.0
GPU_TIMEOUT = 4.0

CLAUDE_USAGE_URL = "https://api.anthropic.com/api/oauth/usage"
CODEX_USAGE_URL = "https://chatgpt.com/backend-api/wham/usage"
DEEPSEEK_BALANCE_URL = "https://api.deepseek.com/user/balance"
OLLAMA_BASE_URL = "http://127.0.0.1:11434"


def utc_now_iso() -> str:
    return dt.datetime.now(dt.timezone.utc).replace(microsecond=0).isoformat().replace("+00:00", "Z")


def epoch_to_iso(ts: Any) -> str | None:
    if ts is None:
        return None
    try:
        val = float(ts)
    except (TypeError, ValueError):
        return None
    if val <= 0:
        return None
    # Handle milliseconds if > year 2286 in seconds
    if val > 1e11:
        val /= 1000.0
    return dt.datetime.fromtimestamp(val, tz=dt.timezone.utc).replace(microsecond=0).isoformat().replace("+00:00", "Z")


def _base_record(service_id: str, read_at: str | None = None) -> dict[str, Any]:
    return {
        "id": service_id,
        "ok": False,
        "error": None,
        "read_at": read_at or utc_now_iso(),
        "windows": [],
        "balance": None,
        "currency": None,
    }


def _http_get_json(url: str, headers: dict[str, str], timeout: float = HTTP_TIMEOUT) -> tuple[int, Any, str | None]:
    """Perform a GET request and return (status_code, parsed_json_or_None, error_str_or_None)."""
    req = urllib.request.Request(url, headers=headers, method="GET")
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            raw = resp.read().decode("utf-8", errors="replace")
            try:
                return resp.status, json.loads(raw), None
            except json.JSONDecodeError:
                return resp.status, None, "invalid JSON response"
    except urllib.error.HTTPError as exc:
        return exc.code, None, f"HTTP {exc.code}"
    except urllib.error.URLError as exc:
        reason = getattr(exc, "reason", exc)
        if isinstance(reason, TimeoutError) or "timed out" in str(reason).lower():
            return 0, None, "timeout"
        return 0, None, "unreachable"
    except TimeoutError:
        return 0, None, "timeout"
    except OSError:
        return 0, None, "network error"


# ---------------------------------------------------------------------------
# Claude
# ---------------------------------------------------------------------------

def collect_claude(
    cred_path: str | None = None,
    http_get=_http_get_json,
    now_epoch: float | None = None,
) -> dict[str, Any]:
    now_iso = utc_now_iso()
    rec = _base_record("claude", now_iso)
    path = cred_path or os.path.expanduser("~/.claude/.credentials.json")

    if not os.path.isfile(path):
        rec["error"] = "open Claude once to sign in again"
        return rec

    try:
        with open(path, "r", encoding="utf-8") as f:
            creds = json.load(f)
    except (OSError, json.JSONDecodeError):
        rec["error"] = "cannot read credentials"
        return rec

    oauth = creds.get("claudeAiOauth") if isinstance(creds, dict) else None
    if not isinstance(oauth, dict):
        rec["error"] = "open Claude once to sign in again"
        return rec

    token = oauth.get("accessToken")
    if not isinstance(token, str) or not token.strip():
        rec["error"] = "open Claude once to sign in again"
        return rec

    expires_at = oauth.get("expiresAt")
    if isinstance(expires_at, (int, float)):
        exp_sec = expires_at / 1000.0 if expires_at > 1e11 else float(expires_at)
        now_s = now_epoch if now_epoch is not None else time.time()
        if exp_sec <= now_s:
            rec["error"] = "open Claude once to sign in again"
            return rec

    status, data, err = http_get(
        CLAUDE_USAGE_URL,
        {
            "Authorization": f"Bearer {token.strip()}",
            "anthropic-beta": "oauth-2025-04-20",
            "Accept": "application/json",
            "User-Agent": "ai-meter/0.1",
        },
        HTTP_TIMEOUT,
    )
    if status in (401, 403):
        rec["error"] = "open Claude once to sign in again"
        return rec
    if status == 429:
        rec["error"] = "rate limited"
        return rec
    if err or not isinstance(data, dict):
        rec["error"] = err or "unexpected response"
        return rec

    windows: list[dict[str, Any]] = []
    for key, label in (("five_hour", "5h"), ("seven_day", "7d")):
        block = data.get(key)
        if not isinstance(block, dict):
            continue
        pct = block.get("utilization_precise")
        if pct is None:
            pct = block.get("utilization")
        if pct is None:
            continue
        try:
            used_pct = round(max(0.0, min(100.0, float(pct))), 1)
        except (TypeError, ValueError):
            continue
        windows.append({
            "label": label,
            "used_pct": used_pct,
            "resets_at": block.get("resets_at") or None,
        })

    if not windows:
        rec["error"] = "no usage windows in reply"
        return rec

    rec["ok"] = True
    rec["windows"] = windows
    return rec


# ---------------------------------------------------------------------------
# Codex
# ---------------------------------------------------------------------------

def collect_codex(
    auth_path: str | None = None,
    http_get=_http_get_json,
) -> dict[str, Any]:
    now_iso = utc_now_iso()
    rec = _base_record("codex", now_iso)
    path = auth_path or os.path.expanduser("~/.codex/auth.json")

    if not os.path.isfile(path):
        rec["error"] = "open Codex once to sign in again"
        return rec

    try:
        with open(path, "r", encoding="utf-8") as f:
            auth = json.load(f)
    except (OSError, json.JSONDecodeError):
        rec["error"] = "cannot read auth file"
        return rec

    tokens = auth.get("tokens") if isinstance(auth, dict) else None
    if not isinstance(tokens, dict):
        rec["error"] = "open Codex once to sign in again"
        return rec

    token = tokens.get("access_token")
    if not isinstance(token, str) or not token.strip():
        rec["error"] = "open Codex once to sign in again"
        return rec

    headers = {
        "Authorization": f"Bearer {token.strip()}",
        "Accept": "application/json",
        "User-Agent": "codex-cli",
    }
    account_id = tokens.get("account_id")
    if isinstance(account_id, str) and account_id.strip():
        headers["ChatGPT-Account-Id"] = account_id.strip()

    status, data, err = http_get(CODEX_USAGE_URL, headers, HTTP_TIMEOUT)
    if status in (401, 403):
        rec["error"] = "open Codex once to sign in again"
        return rec
    if status == 429:
        rec["error"] = "rate limited"
        return rec
    if err or not isinstance(data, dict):
        rec["error"] = err or "unexpected response"
        return rec

    rl = data.get("rate_limit") or data.get("rate_limits") or data
    if not isinstance(rl, dict):
        rec["error"] = "no usage windows in reply"
        return rec

    windows: list[dict[str, Any]] = []
    pairs = (
        (("primary_window", "primary"), "5h"),
        (("secondary_window", "secondary"), "7d"),
    )
    for keys, default_label in pairs:
        block = None
        for k in keys:
            if isinstance(rl.get(k), dict):
                block = rl[k]
                break
        if not isinstance(block, dict):
            continue
        pct = block.get("used_percent")
        if pct is None:
            continue
        try:
            used_pct = round(max(0.0, min(100.0, float(pct))), 1)
        except (TypeError, ValueError):
            continue
        reset_raw = block.get("reset_at") if "reset_at" in block else block.get("resets_at")
        resets_at = reset_raw if isinstance(reset_raw, str) else epoch_to_iso(reset_raw)
        windows.append({
            "label": default_label,
            "used_pct": used_pct,
            "resets_at": resets_at,
        })

    if not windows:
        rec["error"] = "no usage windows in reply"
        return rec

    rec["ok"] = True
    rec["windows"] = windows
    return rec


# ---------------------------------------------------------------------------
# agy (Antigravity)
# ---------------------------------------------------------------------------

def collect_agy(
    agy_bin: str | None = None,
    run_cmd=subprocess.run,
) -> dict[str, Any]:
    now_iso = utc_now_iso()
    rec = _base_record("agy", now_iso)

    exe = agy_bin or shutil.which("agy")
    if not exe:
        candidate = os.path.expanduser("~/.local/bin/agy")
        if os.path.isfile(candidate) and os.access(candidate, os.X_OK):
            exe = candidate
    if not exe:
        rec["error"] = "agy CLI not installed"
        return rec

    try:
        proc = run_cmd(
            [exe, "usage", "--json"],
            capture_output=True,
            text=True,
            timeout=SUBPROC_TIMEOUT,
            check=False,
        )
    except subprocess.TimeoutExpired:
        rec["error"] = "timeout"
        return rec
    except OSError:
        rec["error"] = "cannot run agy"
        return rec

    stderr_low = (proc.stderr or "").lower()
    stdout_low = (proc.stdout or "").lower()
    if proc.returncode != 0:
        if any(w in stderr_low or w in stdout_low for w in ("login", "sign in", "unauthenticated", "unauthorized", "expired", "auth")):
            rec["error"] = "open agy once to sign in again"
        else:
            rec["error"] = "quota unavailable"
        return rec

    try:
        payload = json.loads(proc.stdout)
    except json.JSONDecodeError:
        rec["error"] = "invalid JSON from agy"
        return rec

    groups = (
        payload.get("command", {}).get("data", {}).get("groups", [])
        if isinstance(payload, dict)
        else []
    )
    if not isinstance(groups, list) or not groups:
        rec["error"] = "quota unavailable"
        return rec

    windows: list[dict[str, Any]] = []
    for grp in groups:
        if not isinstance(grp, dict):
            continue
        gname = str(grp.get("name", ""))
        is_gemini = "gemini" in gname.lower()
        buckets = grp.get("buckets")
        if not isinstance(buckets, list):
            continue
        # Order 5h before weekly within each group
        ordered = sorted(
            [b for b in buckets if isinstance(b, dict)],
            key=lambda b: 0 if b.get("window") == "5h" else 1,
        )
        for b in ordered:
            rem = b.get("remaining_fraction")
            if rem is None:
                continue
            try:
                used_pct = round(max(0.0, min(100.0, (1.0 - float(rem)) * 100.0)), 1)
            except (TypeError, ValueError):
                continue
            win = str(b.get("window", ""))
            short_win = "5h" if win == "5h" else ("7d" if win == "weekly" else win or "quota")
            if is_gemini:
                label = short_win
            else:
                # Only include 3P buckets if non-zero so the popup stays uncluttered
                if used_pct <= 0.0:
                    continue
                label = f"3P {short_win}"
            windows.append({
                "label": label,
                "used_pct": used_pct,
                "resets_at": b.get("reset_time") or None,
            })

    if not windows:
        rec["error"] = "quota unavailable"
        return rec

    rec["ok"] = True
    rec["windows"] = windows
    return rec


# ---------------------------------------------------------------------------
# DeepSeek
# ---------------------------------------------------------------------------

def _read_deepseek_key(env_path: str) -> tuple[str | None, str | None]:
    if not os.path.isfile(env_path):
        return None, "API key file missing"
    try:
        st = os.stat(env_path)
    except OSError:
        return None, "cannot stat API key file"
    # Spec: key file must only be readable by Emil (0600 / no group or other bits)
    if stat.S_IMODE(st.st_mode) & 0o077:
        return None, "key file permissions too open"
    try:
        with open(env_path, "r", encoding="utf-8") as f:
            for line in f:
                s = line.strip()
                if not s or s.startswith("#"):
                    continue
                m = re.match(r"^(?:export\s+)?DEEPSEEK_API_KEY\s*=\s*(.+)$", s)
                if m:
                    val = m.group(1).strip()
                    if len(val) >= 2 and val[0] == val[-1] and val[0] in ("'", '"'):
                        val = val[1:-1]
                    if val:
                        return val, None
    except OSError:
        return None, "cannot read API key file"
    return None, "DEEPSEEK_API_KEY not found"


def collect_deepseek(
    env_path: str | None = None,
    http_get=_http_get_json,
) -> dict[str, Any]:
    now_iso = utc_now_iso()
    rec = _base_record("deepseek", now_iso)
    path = env_path or os.path.expanduser("~/.config/secrets/deepseek.env")

    key, key_err = _read_deepseek_key(path)
    if key_err or not key:
        rec["error"] = key_err or "API key missing"
        return rec

    status, data, err = http_get(
        DEEPSEEK_BALANCE_URL,
        {
            "Authorization": f"Bearer {key}",
            "Accept": "application/json",
            "User-Agent": "ai-meter/0.1",
        },
        HTTP_TIMEOUT,
    )
    if status in (401, 403):
        rec["error"] = "invalid API key"
        return rec
    if status == 429:
        rec["error"] = "rate limited"
        return rec
    if err or not isinstance(data, dict):
        rec["error"] = err or "unexpected response"
        return rec

    infos = data.get("balance_infos")
    if not isinstance(infos, list) or not infos:
        rec["error"] = "no balance info"
        return rec

    chosen = None
    for entry in infos:
        if isinstance(entry, dict) and str(entry.get("currency", "")).upper() == "USD":
            chosen = entry
            break
    if chosen is None:
        chosen = infos[0] if isinstance(infos[0], dict) else None
    if not isinstance(chosen, dict):
        rec["error"] = "no balance info"
        return rec

    try:
        bal = round(float(chosen.get("total_balance", 0.0)), 2)
    except (TypeError, ValueError):
        rec["error"] = "invalid balance value"
        return rec

    rec["ok"] = True
    rec["balance"] = bal
    rec["currency"] = str(chosen.get("currency") or "USD").upper()
    return rec


# ---------------------------------------------------------------------------
# Local Ollama + AMD GPU VRAM
# ---------------------------------------------------------------------------

def _read_gpu_vram_mb(run_cmd=subprocess.run) -> tuple[int | None, int | None]:
    # 1. Preferred: amd-smi (ROCm 10.1+, clean JSON in MB)
    amd_smi = shutil.which("amd-smi") or ("/opt/rocm/bin/amd-smi" if os.path.isfile("/opt/rocm/bin/amd-smi") else None)
    if amd_smi:
        try:
            proc = run_cmd(
                [amd_smi, "metric", "--mem-usage", "--json"],
                capture_output=True,
                text=True,
                timeout=GPU_TIMEOUT,
                check=False,
            )
            if proc.returncode == 0 and proc.stdout.strip():
                data = json.loads(proc.stdout)
                gpus = data.get("gpu_data") if isinstance(data, dict) else None
                if isinstance(gpus, list) and gpus:
                    best_total = -1
                    best_used = None
                    for g in gpus:
                        mem = g.get("mem_usage", {}) if isinstance(g, dict) else {}
                        tot = mem.get("total_vram", {}).get("value")
                        usd = mem.get("used_vram", {}).get("value")
                        if isinstance(tot, (int, float)) and isinstance(usd, (int, float)) and tot > best_total:
                            best_total = int(round(tot))
                            best_used = int(round(usd))
                    if best_total > 0 and best_used is not None:
                        return best_used, best_total
        except (subprocess.TimeoutExpired, OSError, json.JSONDecodeError, ValueError):
            pass

    # 2. Fallback: rocm-smi
    rocm_smi = shutil.which("rocm-smi") or ("/opt/rocm/bin/rocm-smi" if os.path.isfile("/opt/rocm/bin/rocm-smi") else None)
    if rocm_smi:
        try:
            proc = run_cmd(
                [rocm_smi, "--showmeminfo", "vram", "--json"],
                capture_output=True,
                text=True,
                timeout=GPU_TIMEOUT,
                check=False,
            )
            if proc.returncode == 0 and proc.stdout.strip():
                # Strip deprecation warning lines before JSON object
                text = proc.stdout
                idx = text.find("{")
                if idx >= 0:
                    data = json.loads(text[idx:])
                    best_total = -1
                    best_used = None
                    for card in data.values():
                        if not isinstance(card, dict):
                            continue
                        tot_b = card.get("VRAM Total Memory (B)")
                        usd_b = card.get("VRAM Total Used Memory (B)")
                        if tot_b is not None and usd_b is not None:
                            tot_mb = int(round(int(tot_b) / (1024 * 1024)))
                            usd_mb = int(round(int(usd_b) / (1024 * 1024)))
                            if tot_mb > best_total:
                                best_total = tot_mb
                                best_used = usd_mb
                    if best_total > 0 and best_used is not None:
                        return best_used, best_total
        except (subprocess.TimeoutExpired, OSError, json.JSONDecodeError, ValueError):
            pass

    # 3. Fallback: Linux amdgpu sysfs
    best_total = -1
    best_used = None
    for tot_path in glob.glob("/sys/class/drm/card*/device/mem_info_vram_total"):
        used_path = tot_path.replace("mem_info_vram_total", "mem_info_vram_used")
        try:
            with open(tot_path, "r", encoding="utf-8") as f:
                tot_mb = int(round(int(f.read().strip()) / (1024 * 1024)))
            with open(used_path, "r", encoding="utf-8") as f:
                usd_mb = int(round(int(f.read().strip()) / (1024 * 1024)))
            if tot_mb > best_total:
                best_total = tot_mb
                best_used = usd_mb
        except (OSError, ValueError):
            continue
    if best_total > 0 and best_used is not None:
        return best_used, best_total

    return None, None


def _is_ollama_service_active(run_cmd=subprocess.run) -> bool:
    for cmd in (["systemctl", "--user", "is-active", "ollama"], ["systemctl", "is-active", "ollama"]):
        try:
            proc = run_cmd(cmd, capture_output=True, text=True, timeout=3.0, check=False)
            if proc.returncode == 0 and proc.stdout.strip() == "active":
                return True
        except (subprocess.TimeoutExpired, OSError):
            continue
    return False


def collect_ollama(
    base_url: str = OLLAMA_BASE_URL,
    http_get=_http_get_json,
    run_cmd=subprocess.run,
) -> dict[str, Any]:
    now_iso = utc_now_iso()
    rec = _base_record("ollama", now_iso)
    rec.update({
        "running": False,
        "loaded_models": [],
        "gpu_mem_used_mb": None,
        "gpu_mem_total_mb": None,
        "models": [],
    })

    used_mb, total_mb = _read_gpu_vram_mb(run_cmd=run_cmd)
    rec["gpu_mem_used_mb"] = used_mb
    rec["gpu_mem_total_mb"] = total_mb

    svc_active = _is_ollama_service_active(run_cmd=run_cmd)

    # Probe local Ollama HTTP API
    tags_status, tags_data, tags_err = http_get(f"{base_url}/api/tags", {"Accept": "application/json"}, 3.0)
    if tags_status == 200 and isinstance(tags_data, dict):
        rec["running"] = True
        raw_models = tags_data.get("models")
        if isinstance(raw_models, list):
            models_out = []
            for m in raw_models:
                if not isinstance(m, dict) or not m.get("name"):
                    continue
                models_out.append({
                    "name": str(m["name"]),
                    "size_bytes": int(m.get("size") or 0),
                    "modified_at": str(m.get("modified_at") or ""),
                })
            rec["models"] = models_out

        ps_status, ps_data, _ = http_get(f"{base_url}/api/ps", {"Accept": "application/json"}, 3.0)
        if ps_status == 200 and isinstance(ps_data, dict):
            raw_ps = ps_data.get("models")
            if isinstance(raw_ps, list):
                loaded = []
                for m in raw_ps:
                    if not isinstance(m, dict) or not m.get("name"):
                        continue
                    vram_b = int(m.get("size_vram") or 0)
                    loaded.append({
                        "name": str(m["name"]),
                        "size_vram_mb": int(round(vram_b / (1024 * 1024))),
                    })
                rec["loaded_models"] = loaded

        rec["ok"] = True
        return rec

    if not svc_active:
        # Stopped Ollama is a normal "off" state, not an error
        rec["ok"] = True
        rec["running"] = False
        return rec

    rec["running"] = True
    rec["error"] = tags_err or "API unreachable"
    return rec


# ---------------------------------------------------------------------------
# Orchestration & cache
# ---------------------------------------------------------------------------

def collect_all() -> dict[str, Any]:
    collectors = [
        ("claude", collect_claude),
        ("codex", collect_codex),
        ("agy", collect_agy),
        ("deepseek", collect_deepseek),
        ("ollama", collect_ollama),
    ]
    results: dict[str, dict[str, Any]] = {}
    with concurrent.futures.ThreadPoolExecutor(max_workers=len(collectors)) as pool:
        futures = {pool.submit(fn): sid for sid, fn in collectors}
        for fut in concurrent.futures.as_completed(futures):
            sid = futures[fut]
            try:
                results[sid] = fut.result()
            except Exception:
                rec = _base_record(sid)
                rec["error"] = "collector error"
                results[sid] = rec

    ordered = [results[sid] for sid, _ in collectors]
    return {
        "collected_at": utc_now_iso(),
        "services": ordered,
    }


def write_cache(payload: dict[str, Any], cache_path: str | None = None) -> None:
    path = cache_path or os.path.expanduser("~/.cache/ai-meter/last.json")
    parent = os.path.dirname(path)
    try:
        os.makedirs(parent, mode=0o700, exist_ok=True)
        fd, tmp = tempfile.mkstemp(prefix="last.", suffix=".tmp", dir=parent)
        try:
            os.fchmod(fd, 0o600)
            with os.fdopen(fd, "w", encoding="utf-8") as f:
                json.dump(payload, f, indent=2)
                f.write("\n")
            os.replace(tmp, path)
        except Exception:
            try:
                os.unlink(tmp)
            except OSError:
                pass
    except OSError:
        pass


def main() -> int:
    payload = collect_all()
    write_cache(payload)
    sys.stdout.write(json.dumps(payload, separators=(",", ":")) + "\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
