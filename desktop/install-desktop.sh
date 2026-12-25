#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
# SPDX-FileCopyrightText: 2026 Emil Emilov
# Install AI Meter standalone desktop app (works on KDE, GNOME, MATE, XFCE, Hyprland, Niri).
set -euo pipefail

REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
BIN_DIR="$HOME/.local/bin"
APP_DIR="$HOME/.local/share/applications"
AUTOSTART_DIR="$HOME/.config/autostart"
AUTOSTART=0

for arg in "$@"; do
    case "$arg" in
        --autostart) AUTOSTART=1 ;;
        -h|--help)
            echo "Usage: $0 [--autostart]"
            exit 0
            ;;
    esac
done

mkdir -p "$BIN_DIR" "$APP_DIR"

cat > "$BIN_DIR/ai-meter" <<EOF
#!/bin/bash
exec python3 "$REPO_DIR/desktop/ai_meter_desktop.py" "\$@"
EOF
chmod 0755 "$BIN_DIR/ai-meter"

cat > "$APP_DIR/ai-meter.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=AI Meter
Comment=AI quota, balance, and local Ollama VRAM monitor
Exec=$BIN_DIR/ai-meter --window
Icon=utilities-system-monitor
Terminal=false
Categories=Utility;System;Monitor;
StartupNotify=false
EOF

if [[ "$AUTOSTART" -eq 1 ]]; then
    mkdir -p "$AUTOSTART_DIR"
    cat > "$AUTOSTART_DIR/ai-meter.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=AI Meter Tray
Comment=AI Meter background tray icon
Exec=$BIN_DIR/ai-meter
Icon=utilities-system-monitor
Terminal=false
X-GNOME-Autostart-enabled=true
EOF
    echo "Autostart installed: $AUTOSTART_DIR/ai-meter.desktop"
fi

echo "Installed: $BIN_DIR/ai-meter"
echo "Desktop entry: $APP_DIR/ai-meter.desktop"
echo ""
echo "Desktop integration quick guide:"
echo "  - KDE / MATE / XFCE / GNOME (AppIndicator): run 'ai-meter' (tray icon + popup)"
echo "  - Hyprland / Niri keybind:  ai-meter --toggle"
echo "  - Waybar module snippet:"
echo '      "custom/ai-meter": { "exec": "ai-meter --waybar", "return-type": "json", "interval": 120, "on-click": "ai-meter --toggle" }'
echo "  - XFCE GenMon / MATE Command Applet:  ai-meter --status"
