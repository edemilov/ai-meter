# AI Meter

KDE Plasma 6 panel widget showing cloud AI plan usage (**Claude**, **Codex**, **agy / Antigravity**), **DeepSeek** account balance, and local **Ollama + AMD GPU VRAM** status in the Hot Meter style.

## Features
- **Panel Bar (Hot Meter style):** compact rings for Claude (`C`), Codex (`X`), and agy (`A`) — calm below 70%, amber glow from 70%, red-orange pulse + flames from 90% (thresholds configurable), plus DeepSeek balance (`$`) without glow/fire.
- **Popup Window:** 5h/7d usage windows with 24-hour timestamps and reset countdowns, DeepSeek USD balance, local Ollama on/off + Start/Stop, loaded model, AMD GPU VRAM usage, and scrollable installed models list with 1-click Konsole launch.
- **Configuration (`Display & Services` + `Accounts & Keys`):** toggle any service individually in the panel bar and popup, adjust refresh interval and glow/fire thresholds, sign in to CLIs in Konsole, and save your DeepSeek API key via a native KDE `kdialog` password prompt.
- **Security by design:** OAuth logins are read-only and never logged, cached, or refreshed. Your DeepSeek API key is saved with `0600` permissions in `~/.config/secrets/deepseek.env` — never in Plasma's plain-text config file. `action.sh` enforces a strict command and live Ollama model allowlist.

## Requirements
- KDE Plasma 6 (6.0+)
- Python 3 (standard library only)
- `kdialog` (for entering/clearing the DeepSeek API key from settings)
- Optional: `ollama`, `amd-smi` or `rocm-smi` (for local GPU VRAM), `claude` / `codex` / `agy` CLIs

## Install
```bash
./install.sh --copy --reload   # copies to ~/.local/share/plasma/plasmoids/ and restarts plasmashell
```
Or preview in a standalone window first:
```bash
plasmawindowed org.edemilov.aimeter
```

## Testing
```bash
python3 -m unittest discover -s tests -v
qmllint contents/ui/*.qml contents/config/config.qml
```

## License
GPL-2.0-or-later. See [LICENSE](LICENSE).
