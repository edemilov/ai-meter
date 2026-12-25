#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
# SPDX-FileCopyrightText: 2026 Emil Emilov
# AI Meter: fixed allowlist of actions invoked by the Plasma widget.
# Never executes arbitrary shell strings. Model names for ollama-run are
# strictly validated against the live list returned by Ollama /api/tags.
set -euo pipefail

ACTION="${1:-}"
ARG="${2:-}"

launch_detached() {
    nohup "$@" >/dev/null 2>&1 </dev/null &
}

launch_terminal() {
    local cmd="$1"
    local sh_bin="${SHELL:-/bin/bash}"
    if [[ -n "${TERMINAL:-}" ]] && command -v "$TERMINAL" >/dev/null 2>&1; then
        launch_detached "$TERMINAL" -e "$sh_bin" -lic "$cmd"
        return 0
    fi
    local term
    for term in konsole kitty foot alacritty ghostty xfce4-terminal mate-terminal gnome-terminal xterm; do
        if command -v "$term" >/dev/null 2>&1; then
            case "$term" in
                gnome-terminal) launch_detached "$term" -- "$sh_bin" -lic "$cmd" ;;
                mate-terminal|xfce4-terminal) launch_detached "$term" -x "$sh_bin" -lic "$cmd" ;;
                *) launch_detached "$term" -e "$sh_bin" -lic "$cmd" ;;
            esac
            return 0
        fi
    done
    return 1
}

launch_desktop() {
    local app="$1"
    if command -v gtk-launch >/dev/null 2>&1; then
        launch_detached gtk-launch "$app"
    elif command -v kioclient >/dev/null 2>&1; then
        launch_detached kioclient exec "$app"
    else
        return 1
    fi
}

ollama_uses_user_unit() {
    systemctl --user cat ollama.service >/dev/null 2>&1
}

case "$ACTION" in
    ollama-start)
        if ollama_uses_user_unit; then
            systemctl --user start ollama.service
        else
            pkexec systemctl start ollama.service
        fi
        ;;
    ollama-stop)
        if ollama_uses_user_unit; then
            systemctl --user stop ollama.service
        else
            pkexec systemctl stop ollama.service
        fi
        ;;
    launch-claude-cli)
        launch_terminal 'claude'
        ;;
    launch-claude-desktop)
        launch_desktop com.anthropic.Claude
        ;;
    launch-codex-cli)
        launch_terminal 'codex'
        ;;
    launch-agy-cli)
        launch_terminal 'agy'
        ;;
    launch-antigravity)
        launch_desktop antigravity
        ;;
    launch-deepseek-cli)
        launch_terminal 'opencode -m deepseek/deepseek-flash'
        ;;
    launch-hermes-desktop)
        launch_desktop com.nousresearch.hermes
        ;;
    accounts-status)
        python3 - <<'PY'
import json, os, shutil, stat, subprocess, time

def check_claude():
    p = os.path.expanduser("~/.claude/.credentials.json")
    if not os.path.isfile(p):
        return {"ok": False, "text": "Not signed in (~/.claude/.credentials.json missing)"}
    try:
        with open(p, "r", encoding="utf-8") as f:
            d = json.load(f)
        oauth = d.get("claudeAiOauth") or {}
        if not oauth.get("accessToken"):
            return {"ok": False, "text": "Not signed in"}
        exp = oauth.get("expiresAt")
        if isinstance(exp, (int, float)) and exp > 0:
            exp_s = exp / 1000.0 if exp > 1e12 else float(exp)
            if exp_s < time.time():
                return {"ok": False, "text": "Session expired — sign in again"}
        return {"ok": True, "text": "Signed in (OAuth token present)"}
    except Exception:
        return {"ok": False, "text": "Credentials unreadable"}

def check_codex():
    p = os.path.expanduser("~/.codex/auth.json")
    if not os.path.isfile(p):
        return {"ok": False, "text": "Not signed in (~/.codex/auth.json missing)"}
    try:
        with open(p, "r", encoding="utf-8") as f:
            d = json.load(f)
        tok = (d.get("tokens") or {}).get("access_token")
        if not tok:
            return {"ok": False, "text": "Not signed in"}
        return {"ok": True, "text": "Login file present (verified on refresh)"}
    except Exception:
        return {"ok": False, "text": "Auth file unreadable"}

def check_agy():
    if shutil.which("agy") or os.path.isfile(os.path.expanduser("~/.local/bin/agy")):
        return {"ok": True, "text": "CLI installed (uses local Antigravity sign-in)"}
    return {"ok": False, "text": "agy CLI not found"}

def check_deepseek():
    p = os.path.expanduser("~/.config/secrets/deepseek.env")
    if not os.path.isfile(p):
        return {"ok": False, "configured": False, "text": "Not set"}
    try:
        st = os.stat(p)
        if stat.S_IMODE(st.st_mode) & 0o077:
            return {"ok": False, "configured": True, "text": "Permissions too open (must be 0600)"}
        with open(p, "r", encoding="utf-8") as f:
            for line in f:
                s = line.strip()
                if s.startswith("DEEPSEEK_API_KEY=") or s.startswith("export DEEPSEEK_API_KEY="):
                    val = s.split("=", 1)[1].strip().strip("'\"")
                    if val:
                        return {"ok": True, "configured": True, "text": "API key saved (0600)"}
        return {"ok": False, "configured": False, "text": "Key not set in file"}
    except Exception:
        return {"ok": False, "configured": False, "text": "Cannot read key file"}

def check_ollama():
    try:
        r = subprocess.run(["systemctl", "--user", "is-active", "ollama"], capture_output=True, text=True, timeout=2)
        if r.returncode == 0 and r.stdout.strip() == "active":
            return {"ok": True, "running": True, "text": "Running (user service)"}
        r2 = subprocess.run(["systemctl", "is-active", "ollama"], capture_output=True, text=True, timeout=2)
        if r2.returncode == 0 and r2.stdout.strip() == "active":
            return {"ok": True, "running": True, "text": "Running (system service)"}
    except Exception:
        pass
    return {"ok": False, "running": False, "text": "Stopped"}

print(json.dumps({
    "claude": check_claude(),
    "codex": check_codex(),
    "agy": check_agy(),
    "deepseek": check_deepseek(),
    "ollama": check_ollama(),
}))
PY
        ;;
    deepseek-set-key)
        command -v kdialog >/dev/null 2>&1 || { echo "kdialog not installed" >&2; exit 1; }
        KEY="$(kdialog --title "AI Meter — DeepSeek API Key" --password "Enter your DeepSeek API key (saved with 0600 permissions in ~/.config/secrets/deepseek.env):")" || exit 0
        # Trim whitespace and reject newlines/control chars without ever printing the key
        KEY="$(printf '%s' "$KEY" | tr -d '\r\n' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
        if [ -z "$KEY" ]; then
            exit 0
        fi
        umask 077
        SECRET_DIR="$HOME/.config/secrets"
        SECRET_FILE="$SECRET_DIR/deepseek.env"
        mkdir -p "$SECRET_DIR"
        chmod 700 "$SECRET_DIR"
        TMP_FILE="$(mktemp "$SECRET_DIR/.deepseek.env.XXXXXX")"
        if [ -f "$SECRET_FILE" ]; then
            grep -v -E '^[[:space:]]*(export[[:space:]]+)?DEEPSEEK_API_KEY=' "$SECRET_FILE" > "$TMP_FILE" || true
        fi
        printf 'DEEPSEEK_API_KEY=%s\n' "$KEY" >> "$TMP_FILE"
        chmod 600 "$TMP_FILE"
        mv -f "$TMP_FILE" "$SECRET_FILE"
        unset KEY
        ;;
    deepseek-clear-key)
        command -v kdialog >/dev/null 2>&1 || { echo "kdialog not installed" >&2; exit 1; }
        SECRET_FILE="$HOME/.config/secrets/deepseek.env"
        if [ ! -f "$SECRET_FILE" ]; then
            exit 0
        fi
        kdialog --title "AI Meter — Clear DeepSeek Key" --warningyesno "Remove your saved DeepSeek API key from ~/.config/secrets/deepseek.env?" || exit 0
        umask 077
        TMP_FILE="$(mktemp "$HOME/.config/secrets/.deepseek.env.XXXXXX")"
        grep -v -E '^[[:space:]]*(export[[:space:]]+)?DEEPSEEK_API_KEY=' "$SECRET_FILE" > "$TMP_FILE" || true
        if [ -s "$TMP_FILE" ]; then
            chmod 600 "$TMP_FILE"
            mv -f "$TMP_FILE" "$SECRET_FILE"
        else
            rm -f "$TMP_FILE" "$SECRET_FILE"
        fi
        ;;
    ollama-run)
        if [ -z "$ARG" ]; then
            echo "missing model name" >&2
            exit 1
        fi
        # Strictly verify the model name is an exact match in Ollama /api/tags
        if ! python3 - "$ARG" <<'PY'
import json, sys, urllib.request
target = sys.argv[1]
try:
    with urllib.request.urlopen("http://127.0.0.1:11434/api/tags", timeout=3) as r:
        data = json.loads(r.read().decode("utf-8", "replace"))
    names = {m.get("name") for m in data.get("models", []) if isinstance(m, dict)}
    sys.exit(0 if target in names else 1)
except Exception:
    sys.exit(1)
PY
        then
            echo "unknown ollama model: $ARG" >&2
            exit 1
        fi
        launch_detached konsole -e ollama run "$ARG"
        ;;
    *)
        echo "unsupported action: $ACTION" >&2
        exit 1
        ;;
esac
