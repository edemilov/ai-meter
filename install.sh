#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
# SPDX-FileCopyrightText: 2026 Emil Emilov
# AI Meter installer — works locally from a clone OR directly online via curl | bash:
#   curl -fsSL https://raw.githubusercontent.com/edemilov/ai-meter/main/install.sh | bash
#   curl -fsSL https://raw.githubusercontent.com/edemilov/ai-meter/main/install.sh | bash -s -- --desktop --autostart
#   curl -fsSL https://raw.githubusercontent.com/edemilov/ai-meter/main/install.sh | bash -s -- --kde --reload
#   curl -fsSL https://raw.githubusercontent.com/edemilov/ai-meter/main/install.sh | bash -s -- --all
#
# Local usage (from a git clone):
#   ./install.sh                  symlink KDE Plasma 6 plasmoid (backwards-compatible default)
#   ./install.sh --copy --reload  copy KDE Plasma 6 plasmoid and restart plasmashell
#   ./install.sh --desktop        install standalone cross-desktop app (~/.local/bin/ai-meter)
#   ./install.sh --all            install both KDE Plasma 6 plasmoid and standalone desktop app
set -euo pipefail

REPO_OWNER="edemilov"
REPO_NAME="ai-meter"
REPO_BRANCH="${AI_METER_BRANCH:-main}"
TARBALL_URL="${AI_METER_TARBALL_URL:-https://github.com/${REPO_OWNER}/${REPO_NAME}/archive/refs/heads/${REPO_BRANCH}.tar.gz}"

MODE=""
TARGET=""
RELOAD=0
AUTOSTART=0

usage() {
    cat <<EOF
AI Meter installer (local or curl | bash)

Usage:
  curl -fsSL https://raw.githubusercontent.com/${REPO_OWNER}/${REPO_NAME}/${REPO_BRANCH}/install.sh | bash
  curl -fsSL https://raw.githubusercontent.com/${REPO_OWNER}/${REPO_NAME}/${REPO_BRANCH}/install.sh | bash -s -- [options]

Options:
  --kde         Install the KDE Plasma 6 panel widget
  --desktop     Install the standalone cross-desktop app (GNOME/MATE/XFCE/Hyprland/Niri/KDE)
  --all         Install both the KDE Plasma 6 widget and the standalone desktop app
  --copy        Copy files instead of symlinking (automatic for online curl installs)
  --reload      Restart plasmashell after installing the KDE widget
  --autostart   Add XDG autostart entry for the standalone tray app
  -h, --help    Show this help
EOF
}

for arg in "$@"; do
    case "$arg" in
        --copy) MODE=copy ;;
        --link) MODE=link ;;
        --kde) TARGET=kde ;;
        --desktop) TARGET=desktop ;;
        --all) TARGET=all ;;
        --reload) RELOAD=1 ;;
        --autostart) AUTOSTART=1 ;;
        -h|--help) usage; exit 0 ;;
        *) echo "Unknown option: $arg" >&2; usage >&2; exit 2 ;;
    esac
done

SCRIPT_PATH="${BASH_SOURCE[0]:-}"
SCRIPT_DIR=""
if [[ -n "$SCRIPT_PATH" && -f "$SCRIPT_PATH" ]]; then
    SCRIPT_DIR="$(cd "$(dirname "$SCRIPT_PATH")" 2>/dev/null && pwd || true)"
fi

REMOTE=0
TMP_DIR=""
cleanup() {
    [[ -n "$TMP_DIR" && -d "$TMP_DIR" ]] && rm -rf "$TMP_DIR"
}
trap cleanup EXIT

if [[ -n "$SCRIPT_DIR" && -f "$SCRIPT_DIR/metadata.json" ]]; then
    SRC="$SCRIPT_DIR"
else
    REMOTE=1
    MODE=copy
    for cmd in curl tar; do
        if ! command -v "$cmd" >/dev/null 2>&1; then
            echo "Error: '$cmd' is required for online install." >&2
            exit 1
        fi
    done
    TMP_DIR="$(mktemp -d)"
    echo "Downloading AI Meter (${REPO_BRANCH}) from GitHub..."
    curl -fsSL "$TARBALL_URL" -o "$TMP_DIR/ai-meter.tar.gz"
    tar -xzf "$TMP_DIR/ai-meter.tar.gz" -C "$TMP_DIR"
    SRC="$(find "$TMP_DIR" -mindepth 1 -maxdepth 1 -type d | head -n 1)"
    if [[ -z "$SRC" || ! -f "$SRC/metadata.json" ]]; then
        echo "Error: downloaded archive did not contain metadata.json." >&2
        exit 1
    fi
fi

# Default mode & target
if [[ -z "$MODE" ]]; then
    MODE=link
fi

is_kde() {
    [[ "${XDG_CURRENT_DESKTOP:-}" == *KDE* || "${XDG_CURRENT_DESKTOP:-}" == *kde* ]] || command -v plasmashell >/dev/null 2>&1
}

if [[ -z "$TARGET" ]]; then
    if [[ "$REMOTE" -eq 1 ]]; then
        if is_kde; then
            TARGET=all
        else
            TARGET=desktop
        fi
    else
        TARGET=kde
    fi
fi

backup_if_exists() {
    local dest="$1"
    local name="$2"
    if [[ -e "$dest" || -L "$dest" ]]; then
        if [[ -L "$dest" ]]; then
            rm "$dest"
        else
            local bak_dir="$HOME/.cache/ai-meter/backups"
            mkdir -p "$bak_dir"
            mv "$dest" "$bak_dir/${name}.bak-$(date +%Y%m%d-%H%M%S)"
        fi
    fi
}

copy_tree() {
    local src="$1"
    local dest="$2"
    mkdir -p "$dest"
    if command -v rsync >/dev/null 2>&1; then
        rsync -a --delete --exclude .git --exclude tests --exclude docs "$src/" "$dest/"
    else
        rm -rf "$dest"
        mkdir -p "$dest"
        (cd "$src" && tar --exclude=.git --exclude=tests --exclude=docs -cf - .) | (cd "$dest" && tar -xf -)
    fi
}

install_kde() {
    local dest="$HOME/.local/share/plasma/plasmoids/org.edemilov.aimeter"
    mkdir -p "$(dirname "$dest")"
    backup_if_exists "$dest" "org.edemilov.aimeter"
    if [[ "$MODE" = copy ]]; then
        copy_tree "$SRC" "$dest"
        chmod +x "$dest/contents/tools/collect.py" "$dest/contents/tools/action.sh"
        echo "KDE Plasma 6 widget installed to $dest"
    else
        ln -s "$SRC" "$dest"
        echo "KDE Plasma 6 widget linked: $dest -> $SRC"
    fi
    if [[ "$RELOAD" -eq 1 ]]; then
        if command -v systemctl >/dev/null 2>&1; then
            systemctl --user restart plasma-plasmashell.service
            echo "plasmashell restarted"
        fi
    else
        echo "NOTE: a running KDE panel keeps the old code until: systemctl --user restart plasma-plasmashell.service"
    fi
}

install_desktop() {
    local app_root="$SRC"
    if [[ "$MODE" = copy ]]; then
        app_root="$HOME/.local/share/ai-meter"
        mkdir -p "$(dirname "$app_root")"
        backup_if_exists "$app_root" "ai-meter-app"
        copy_tree "$SRC" "$app_root"
        chmod +x "$app_root/contents/tools/collect.py" "$app_root/contents/tools/action.sh" "$app_root/desktop/ai_meter_desktop.py"
    fi

    local bin_dir="$HOME/.local/bin"
    local app_dir="$HOME/.local/share/applications"
    local autostart_dir="$HOME/.config/autostart"
    mkdir -p "$bin_dir" "$app_dir"

    cat > "$bin_dir/ai-meter" <<EOF
#!/bin/bash
exec python3 "$app_root/desktop/ai_meter_desktop.py" "\$@"
EOF
    chmod 0755 "$bin_dir/ai-meter"

    cat > "$app_dir/ai-meter.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=AI Meter
Comment=AI quota, balance, and local Ollama VRAM monitor
Exec=$bin_dir/ai-meter --window
Icon=utilities-system-monitor
Terminal=false
Categories=Utility;System;Monitor;
StartupNotify=false
EOF

    if [[ "$AUTOSTART" -eq 1 ]]; then
        mkdir -p "$autostart_dir"
        cat > "$autostart_dir/ai-meter.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=AI Meter Tray
Comment=AI Meter background tray icon
Exec=$bin_dir/ai-meter
Icon=utilities-system-monitor
Terminal=false
X-GNOME-Autostart-enabled=true
EOF
        echo "Autostart installed: $autostart_dir/ai-meter.desktop"
    fi

    echo "Standalone desktop app installed: $bin_dir/ai-meter"
    echo "Desktop entry: $app_dir/ai-meter.desktop"
    if ! python3 -c "import PyQt6" >/dev/null 2>&1; then
        echo "NOTE: PyQt6 is not installed yet. Install it via your package manager:"
        echo "  Arch/CachyOS: sudo pacman -S python-pyqt6"
        echo "  Ubuntu/Debian: sudo apt install python3-pyqt6"
        echo "  Fedora: sudo dnf install python3-pyqt6"
    fi
}

case "$TARGET" in
    kde)
        install_kde
        ;;
    desktop)
        install_desktop
        ;;
    all)
        install_kde
        install_desktop
        ;;
esac
