#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
# SPDX-FileCopyrightText: 2026 Emil Emilov
# AI Meter: link (default) or copy the widget into the local Plasma plasmoid folder.
#   ./install.sh          symlink ~/.local/share/plasma/plasmoids/org.edemilov.aimeter -> this folder
#   ./install.sh --copy   plain copy (rsync) instead, for machines where the share may be missing at login
#   add --reload to either form to restart plasmashell afterwards.
# plasmashell keeps the QML it loaded first in memory: a widget already on the panel
# runs the OLD code (while the settings dialog shows the new one) until it restarts.
set -euo pipefail
MODE=link
RELOAD=0
for arg in "$@"; do
    case "$arg" in
        --copy) MODE=copy ;;
        --reload) RELOAD=1 ;;
        *) echo "usage: $0 [--copy] [--reload]" >&2; exit 2 ;;
    esac
done
SRC="$(cd "$(dirname "$0")" && pwd)"
DEST="$HOME/.local/share/plasma/plasmoids/org.edemilov.aimeter"
mkdir -p "$(dirname "$DEST")"
if [ -e "$DEST" ] || [ -L "$DEST" ]; then
    if [ -L "$DEST" ]; then
        rm "$DEST"
    else
        BAK_DIR="$HOME/.cache/ai-meter/backups"
        mkdir -p "$BAK_DIR"
        mv "$DEST" "$BAK_DIR/org.edemilov.aimeter.bak-$(date +%Y%m%d-%H%M%S)"
    fi
fi
if [ "$MODE" = copy ]; then
    rsync -a --delete --exclude .git --exclude tests --exclude docs "$SRC/" "$DEST/"
    chmod +x "$DEST/contents/tools/collect.py" "$DEST/contents/tools/action.sh"
    echo "copied to $DEST"
else
    ln -s "$SRC" "$DEST"
    echo "linked $DEST -> $SRC"
fi
if [ "$RELOAD" = 1 ]; then
    systemctl --user restart plasma-plasmashell.service
    echo "plasmashell restarted"
else
    echo "NOTE: a running panel keeps the old code until: systemctl --user restart plasma-plasmashell.service"
fi
