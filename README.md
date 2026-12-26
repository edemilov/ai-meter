# AI Meter

KDE Plasma 6 panel widget **and** standalone cross-desktop Linux tray/Waybar app (KDE, GNOME, MATE, XFCE, Hyprland, Niri) showing cloud AI plan usage (**Claude**, **Codex**, **agy / Antigravity**), **DeepSeek** account balance, and local **Ollama + AMD GPU VRAM** status in the Hot Meter style.

## Features
- **Panel Bar (Hot Meter style):** compact rings for Claude (`C`), Codex (`X`), and agy (`A`) — calm below 70%, amber glow from 70%, red-orange pulse + flames from 90% (thresholds configurable), plus DeepSeek balance (`$`) without glow/fire.
- **Standalone Cross-Desktop App (`desktop/`):** lightweight PyQt6 tray icon + native popup dashboard (follows system light/dark theme) for **KDE, GNOME (AppIndicator), MATE, XFCE, Hyprland, and Niri**, plus `--waybar` JSON output, `--status` one-liner (XFCE GenMon / MATE Command Applet / Polybar), and `--toggle` socket toggle for WM keybinds.
- **Popup Window:** 5h/7d usage windows with 24-hour timestamps and reset countdowns, DeepSeek USD balance, local Ollama on/off + Start/Stop, loaded model, AMD GPU VRAM usage, and scrollable installed models list with 1-click terminal launch.
- **Configuration (`Display & Services` + `Accounts & Keys`):** toggle any service individually in the panel bar and popup, adjust refresh interval and glow/fire thresholds, sign in to CLIs in your terminal, and save your DeepSeek API key via a native KDE `kdialog` password prompt.
- **Security by design:** OAuth logins are read-only and never logged, cached, or refreshed. Your DeepSeek API key is saved with `0600` permissions in `~/.config/secrets/deepseek.env` — never in plain-text UI config files. `action.sh` enforces a strict command and live Ollama model allowlist.

## Requirements
- **KDE Plasma 6 widget:** Plasma 6.0+, Python 3 (standard library only), `kdialog`
- **Cross-desktop app (`desktop/`):** Python 3 + `PyQt6` (works on KDE, GNOME + AppIndicator, MATE, XFCE, Hyprland, Niri)
- Optional: `ollama`, `amd-smi` or `rocm-smi` (for local GPU VRAM), `claude` / `codex` / `agy` CLIs

## Install

### One-line Online Install (`curl | bash`)
Auto-detects your desktop (installs the KDE Plasma 6 widget + standalone app on KDE, or the standalone cross-desktop app on GNOME / MATE / XFCE / Hyprland / Niri):
```bash
curl -fsSL https://raw.githubusercontent.com/edemilov/ai-meter/main/install.sh | bash
```
With options:
```bash
# KDE Plasma 6 widget only + restart plasmashell
curl -fsSL https://raw.githubusercontent.com/edemilov/ai-meter/main/install.sh | bash -s -- --kde --reload

# Standalone cross-desktop app + tray autostart
curl -fsSL https://raw.githubusercontent.com/edemilov/ai-meter/main/install.sh | bash -s -- --desktop --autostart

# Both KDE widget and standalone app
curl -fsSL https://raw.githubusercontent.com/edemilov/ai-meter/main/install.sh | bash -s -- --all --reload --autostart
```

### Local Install (from a git clone)
#### KDE Plasma 6 Widget
```bash
./install.sh --copy --reload   # copies to ~/.local/share/plasma/plasmoids/ and restarts plasmashell
```
Or preview in a standalone window first:
```bash
plasmawindowed org.edemilov.aimeter
```

#### Cross-Desktop App (MATE / GNOME / XFCE / Hyprland / Niri / KDE)
```bash
./desktop/install-desktop.sh              # installs ~/.local/bin/ai-meter + .desktop launcher
./desktop/install-desktop.sh --autostart  # also adds tray autostart
```
- **Tray + popup:** `ai-meter` (or `ai-meter --window`)
- **Hyprland / Niri keybind:** `ai-meter --toggle`
- **Waybar module:**
  ```json
  "custom/ai-meter": { "exec": "ai-meter --waybar", "return-type": "json", "interval": 120, "on-click": "ai-meter --toggle" }
  ```
- **XFCE GenMon / MATE Command Applet:** `ai-meter --status`

## Testing
```bash
python3 -m unittest discover -s tests -v
qmllint contents/ui/*.qml contents/config/config.qml
```

## License
GPL-2.0-or-later. See [LICENSE](LICENSE).
