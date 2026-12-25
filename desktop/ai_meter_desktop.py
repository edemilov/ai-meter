#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
# SPDX-FileCopyrightText: 2026 Emil Emilov
"""AI Meter — standalone cross-desktop tray + popup + Waybar/panel app.

Works on KDE, GNOME (AppIndicator), MATE, XFCE, Hyprland, and Niri.
Reuses contents/tools/collect.py and contents/tools/action.sh with zero
duplicated credential or collector logic.

Modes:
  ai-meter             Start in system tray (or window if no tray is present)
  ai-meter --window    Start with the dashboard window open
  ai-meter --toggle    Toggle the running instance's window (great for keybinds / Waybar)
  ai-meter --waybar    Print single-line Waybar JSON (cached up to 90s, or fresh)
  ai-meter --status    Print compact single-line status (XFCE GenMon / MATE / Polybar / tmux)
  ai-meter --refresh   Force fresh collect for --waybar / --status
"""

from __future__ import annotations

import argparse
import datetime as dt
import json
import os
import subprocess
import sys
import tempfile
import time
from pathlib import Path
from typing import Any

ROOT_DIR = Path(__file__).resolve().parent.parent
TOOLS_DIR = ROOT_DIR / "contents" / "tools"
COLLECT_PY = TOOLS_DIR / "collect.py"
ACTION_SH = TOOLS_DIR / "action.sh"

CACHE_PATH = Path(os.path.expanduser("~/.cache/ai-meter/last.json"))
CONFIG_PATH = Path(os.path.expanduser("~/.config/ai-meter/desktop.json"))
SOCKET_NAME = f"ai-meter-desktop-{os.getuid()}"

DEFAULT_CONFIG: dict[str, Any] = {
    "show": {
        "claude": True,
        "agy": True,
        "codex": False,
        "deepseek": True,
        "ollama": True,
    },
    "interval_sec": 120,
}

PROVIDER_META: dict[str, dict[str, str]] = {
    "claude":   {"title": "Claude",      "short": "C",  "accent": "#d97757", "cli": "launch-claude-cli"},
    "agy":      {"title": "Antigravity", "short": "A",  "accent": "#4285f4", "cli": "launch-agy-cli"},
    "codex":    {"title": "Codex",       "short": "X",  "accent": "#10a37f", "cli": "launch-codex-cli"},
    "deepseek": {"title": "DeepSeek",    "short": "DS", "accent": "#4d6bfe", "cli": "launch-deepseek-cli"},
    "ollama":   {"title": "Local AI",    "short": "L",  "accent": "#22c55e", "cli": ""},
}


def load_config(path: Path = CONFIG_PATH) -> dict[str, Any]:
    cfg = {
        "show": dict(DEFAULT_CONFIG["show"]),
        "interval_sec": int(DEFAULT_CONFIG["interval_sec"]),
    }
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
        if isinstance(data, dict):
            show = data.get("show")
            if isinstance(show, dict):
                for k in cfg["show"]:
                    if k in show:
                        cfg["show"][k] = bool(show[k])
            iv = data.get("interval_sec")
            if isinstance(iv, int) and 30 <= iv <= 3600:
                cfg["interval_sec"] = iv
    except (OSError, json.JSONDecodeError):
        pass
    return cfg


def save_config(cfg: dict[str, Any], path: Path = CONFIG_PATH) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    fd, tmp = tempfile.mkstemp(prefix="desktop.", suffix=".tmp", dir=str(path.parent))
    try:
        os.fchmod(fd, 0o600)
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            json.dump(cfg, f, indent=2)
            f.write("\n")
        os.replace(tmp, path)
    except Exception:
        try:
            os.unlink(tmp)
        except OSError:
            pass


def read_cached_payload(max_age_sec: float = 90.0, cache_path: Path = CACHE_PATH) -> dict[str, Any] | None:
    try:
        st = cache_path.stat()
        if max_age_sec > 0 and (time.time() - st.st_mtime) > max_age_sec:
            return None
        data = json.loads(cache_path.read_text(encoding="utf-8"))
        if isinstance(data, dict) and isinstance(data.get("services"), list):
            return data
    except (OSError, json.JSONDecodeError):
        pass
    return None


def run_collector(timeout: float = 20.0) -> dict[str, Any]:
    proc = subprocess.run(
        [sys.executable, str(COLLECT_PY)],
        capture_output=True,
        text=True,
        timeout=timeout,
        check=False,
    )
    if proc.returncode == 0 and proc.stdout.strip():
        data = json.loads(proc.stdout)
        if isinstance(data, dict) and isinstance(data.get("services"), list):
            return data
    cached = read_cached_payload(max_age_sec=0)
    if cached is not None:
        return cached
    return {"collected_at": "", "services": []}


def format_reset_in(resets_at: str | None, now: dt.datetime | None = None) -> str:
    if not resets_at:
        return ""
    try:
        iso = resets_at.replace("Z", "+00:00")
        target = dt.datetime.fromisoformat(iso)
        if target.tzinfo is None:
            target = target.replace(tzinfo=dt.timezone.utc)
        cur = now or dt.datetime.now(dt.timezone.utc)
        secs = int((target - cur).total_seconds())
        if secs <= 0:
            return "soon"
        mins = secs // 60
        if mins < 60:
            return f"in {mins}m"
        hrs, rem_m = divmod(mins, 60)
        if hrs < 24:
            return f"in {hrs}h {rem_m}m" if rem_m else f"in {hrs}h"
        days, rem_h = divmod(hrs, 24)
        return f"in {days}d {rem_h}h" if rem_h else f"in {days}d"
    except (ValueError, TypeError):
        return ""


def _primary_pct(svc: dict[str, Any]) -> float | None:
    wins = svc.get("windows") or []
    if wins and isinstance(wins[0], dict):
        val = wins[0].get("used_pct")
        if isinstance(val, (int, float)):
            return float(val)
    if svc.get("id") == "ollama":
        used = svc.get("gpu_mem_used_mb")
        total = svc.get("gpu_mem_total_mb")
        if isinstance(used, (int, float)) and isinstance(total, (int, float)) and total > 0:
            return round((float(used) / float(total)) * 100.0, 1)
    return None


def format_compact_status(payload: dict[str, Any], cfg: dict[str, Any]) -> str:
    show = cfg.get("show") or DEFAULT_CONFIG["show"]
    parts: list[str] = []
    for svc in payload.get("services") or []:
        sid = str(svc.get("id") or "")
        if not show.get(sid, False):
            continue
        short = PROVIDER_META.get(sid, {}).get("short", sid[:2].upper())
        if sid == "deepseek":
            if svc.get("ok") and svc.get("balance") is not None:
                parts.append(f"${float(svc['balance']):.2f}")
            else:
                parts.append(f"{short}:--")
        elif sid == "ollama":
            if svc.get("running"):
                used = svc.get("gpu_mem_used_mb")
                total = svc.get("gpu_mem_total_mb")
                if isinstance(used, (int, float)) and isinstance(total, (int, float)) and total > 0:
                    parts.append(f"GPU {used / 1024:.1f}/{total / 1024:.0f}G")
                else:
                    parts.append("Ollama:ON")
            else:
                parts.append("Ollama:OFF")
        else:
            pct = _primary_pct(svc)
            if svc.get("ok") and pct is not None:
                parts.append(f"{short} {pct:.0f}%")
            else:
                parts.append(f"{short}:--")
    return " · ".join(parts) if parts else "AI Meter"


def format_tooltip_lines(payload: dict[str, Any], cfg: dict[str, Any]) -> str:
    show = cfg.get("show") or DEFAULT_CONFIG["show"]
    lines: list[str] = ["AI Meter"]
    for svc in payload.get("services") or []:
        sid = str(svc.get("id") or "")
        if not show.get(sid, False):
            continue
        title = PROVIDER_META.get(sid, {}).get("title", sid)
        if not svc.get("ok"):
            lines.append(f"{title}: {svc.get('error') or 'unavailable'}")
            continue
        if sid == "deepseek":
            bal = svc.get("balance")
            cur = svc.get("currency") or "USD"
            lines.append(f"{title}: {bal:.2f} {cur}" if isinstance(bal, (int, float)) else f"{title}: ok")
        elif sid == "ollama":
            state = "Running" if svc.get("running") else "Stopped"
            used = svc.get("gpu_mem_used_mb")
            total = svc.get("gpu_mem_total_mb")
            vram = f" ({used / 1024:.1f}/{total / 1024:.0f} GB VRAM)" if isinstance(used, (int, float)) and isinstance(total, (int, float)) and total > 0 else ""
            lines.append(f"{title}: {state}{vram}")
        else:
            wins = svc.get("windows") or []
            w_str = ", ".join(
                f"{w.get('label', '')} {float(w.get('used_pct', 0)):.0f}%"
                for w in wins if isinstance(w, dict) and w.get("used_pct") is not None
            )
            lines.append(f"{title}: {w_str or 'ok'}")
    return "\n".join(lines)


def format_waybar_json(payload: dict[str, Any], cfg: dict[str, Any]) -> dict[str, Any]:
    show = cfg.get("show") or DEFAULT_CONFIG["show"]
    max_pct = 0.0
    for svc in payload.get("services") or []:
        sid = str(svc.get("id") or "")
        if not show.get(sid, False) or sid == "ollama":
            continue
        pct = _primary_pct(svc)
        if pct is not None and pct > max_pct:
            max_pct = pct
    css_class = "hot" if max_pct >= 85 else ("warn" if max_pct >= 60 else "ok")
    return {
        "text": format_compact_status(payload, cfg),
        "tooltip": format_tooltip_lines(payload, cfg),
        "class": css_class,
        "percentage": int(round(max_pct)),
    }


def run_action(action: str, arg: str = "") -> None:
    cmd = [str(ACTION_SH), action]
    if arg:
        cmd.append(arg)
    subprocess.Popen(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def run_gui(start_visible: bool, toggle_existing: bool) -> int:
    from PyQt6.QtCore import QObject, QThread, QTimer, Qt, pyqtSignal
    from PyQt6.QtGui import QAction, QColor, QIcon, QPainter, QPixmap
    from PyQt6.QtNetwork import QLocalServer, QLocalSocket
    from PyQt6.QtWidgets import (
        QApplication,
        QCheckBox,
        QComboBox,
        QFrame,
        QHBoxLayout,
        QLabel,
        QMenu,
        QProgressBar,
        QPushButton,
        QScrollArea,
        QSystemTrayIcon,
        QVBoxLayout,
        QWidget,
    )

    app = QApplication(sys.argv)
    app.setApplicationName("AI Meter")
    app.setDesktopFileName("ai-meter")
    app.setQuitOnLastWindowClosed(False)

    # Single-instance toggle check
    probe = QLocalSocket()
    probe.connectToServer(SOCKET_NAME)
    if probe.waitForConnected(200):
        probe.write(b"toggle\n" if toggle_existing else b"show\n")
        probe.flush()
        probe.waitForBytesWritten(200)
        probe.disconnectFromServer()
        return 0

    QLocalServer.removeServer(SOCKET_NAME)
    server = QLocalServer()
    server.listen(SOCKET_NAME)

    class CollectWorker(QObject):
        done = pyqtSignal(dict)

        def run(self) -> None:
            self.done.emit(run_collector())

    def make_tray_icon(payload: dict[str, Any], cfg: dict[str, Any]) -> QIcon:
        pm = QPixmap(64, 64)
        pm.fill(Qt.GlobalColor.transparent)
        p = QPainter(pm)
        p.setRenderHint(QPainter.RenderHint.Antialiasing)
        # Background rounded pill
        p.setBrush(QColor(24, 30, 28, 220))
        p.setPen(QColor(255, 255, 255, 45))
        p.drawRoundedRect(4, 4, 56, 56, 14, 14)

        show = cfg.get("show") or DEFAULT_CONFIG["show"]
        svcs = {str(s.get("id")): s for s in (payload.get("services") or [])}
        bars: list[tuple[float, QColor]] = []
        for sid in ("claude", "agy", "codex", "ollama"):
            if not show.get(sid, False):
                continue
            s = svcs.get(sid)
            pct = _primary_pct(s) if s else None
            if pct is None:
                continue
            col = QColor("#ef4444") if pct >= 85 else (QColor("#f59e0b") if pct >= 60 else QColor(PROVIDER_META[sid]["accent"]))
            bars.append((max(8.0, min(100.0, pct)), col))
        if not bars:
            bars = [(35.0, QColor("#22c55e")), (55.0, QColor("#4285f4")), (25.0, QColor("#d97757"))]
        bars = bars[:4]
        n = len(bars)
        gap = 4
        avail_w = 42 - gap * (n - 1)
        bw = max(6, avail_w // n)
        x0 = (64 - (bw * n + gap * (n - 1))) // 2
        for i, (pct, col) in enumerate(bars):
            bh = max(6, int(round(38 * (pct / 100.0))))
            x = x0 + i * (bw + gap)
            y = 51 - bh
            p.setPen(Qt.PenStyle.NoPen)
            p.setBrush(QColor(255, 255, 255, 35))
            p.drawRoundedRect(x, 13, bw, 38, 3, 3)
            p.setBrush(col)
            p.drawRoundedRect(x, y, bw, bh, 3, 3)
        p.end()
        return QIcon(pm)

    class DashboardWindow(QWidget):
        def __init__(self) -> None:
            super().__init__()
            self.setWindowTitle("AI Meter")
            self.setMinimumWidth(400)
            self.resize(440, 560)
            self.cfg = load_config()
            self.payload: dict[str, Any] = read_cached_payload(max_age_sec=0) or {"collected_at": "", "services": []}
            self._thread: QThread | None = None
            self._worker: CollectWorker | None = None

            root = QVBoxLayout(self)
            root.setContentsMargins(14, 14, 14, 14)
            root.setSpacing(10)

            # Header
            hdr = QHBoxLayout()
            title = QLabel("<b>AI Meter</b>")
            title.setStyleSheet("font-size: 16px;")
            self.updated_lbl = QLabel("")
            self.updated_lbl.setStyleSheet("opacity: 0.7; font-size: 12px;")
            self.refresh_btn = QPushButton("Refresh")
            self.refresh_btn.clicked.connect(self.trigger_refresh)
            hdr.addWidget(title)
            hdr.addWidget(self.updated_lbl)
            hdr.addStretch(1)
            hdr.addWidget(self.refresh_btn)
            root.addLayout(hdr)

            # Scrollable cards area
            scroll = QScrollArea()
            scroll.setWidgetResizable(True)
            scroll.setFrameShape(QFrame.Shape.NoFrame)
            self.cards_host = QWidget()
            self.cards_layout = QVBoxLayout(self.cards_host)
            self.cards_layout.setContentsMargins(0, 0, 0, 0)
            self.cards_layout.setSpacing(8)
            scroll.setWidget(self.cards_host)
            root.addWidget(scroll, 1)

            # Footer settings row
            foot = QFrame()
            foot.setFrameShape(QFrame.Shape.StyledPanel)
            fl = QVBoxLayout(foot)
            fl.setContentsMargins(10, 8, 10, 8)
            fl.setSpacing(6)

            toggles_row = QHBoxLayout()
            toggles_row.addWidget(QLabel("Show:"))
            self.checks: dict[str, QCheckBox] = {}
            for sid in ("claude", "agy", "codex", "deepseek", "ollama"):
                cb = QCheckBox(PROVIDER_META[sid]["title"])
                cb.setChecked(bool(self.cfg["show"].get(sid, True)))
                cb.toggled.connect(self._on_pref_changed)
                self.checks[sid] = cb
                toggles_row.addWidget(cb)
            toggles_row.addStretch(1)
            fl.addLayout(toggles_row)

            ctrl_row = QHBoxLayout()
            ctrl_row.addWidget(QLabel("Auto-refresh:"))
            self.iv_combo = QComboBox()
            for sec, lbl in ((60, "1 min"), (120, "2 min"), (300, "5 min"), (600, "10 min")):
                self.iv_combo.addItem(lbl, sec)
            idx = self.iv_combo.findData(int(self.cfg.get("interval_sec", 120)))
            if idx >= 0:
                self.iv_combo.setCurrentIndex(idx)
            self.iv_combo.currentIndexChanged.connect(self._on_pref_changed)
            ctrl_row.addWidget(self.iv_combo)
            ctrl_row.addStretch(1)
            quit_btn = QPushButton("Quit")
            quit_btn.clicked.connect(app.quit)
            ctrl_row.addWidget(quit_btn)
            fl.addLayout(ctrl_row)
            root.addWidget(foot)

            # Tray icon
            self.tray: QSystemTrayIcon | None = None
            if QSystemTrayIcon.isSystemTrayAvailable():
                self.tray = QSystemTrayIcon(make_tray_icon(self.payload, self.cfg), self)
                menu = QMenu()
                act_toggle = QAction("Show / Hide AI Meter", self)
                act_toggle.triggered.connect(self.toggle_window)
                act_refresh = QAction("Refresh now", self)
                act_refresh.triggered.connect(self.trigger_refresh)
                act_quit = QAction("Quit", self)
                act_quit.triggered.connect(app.quit)
                menu.addAction(act_toggle)
                menu.addAction(act_refresh)
                menu.addSeparator()
                menu.addAction(act_quit)
                self.tray.setContextMenu(menu)
                self.tray.activated.connect(self._on_tray_activated)
                self.tray.show()

            self.timer = QTimer(self)
            self.timer.timeout.connect(self.trigger_refresh)
            self.timer.start(int(self.cfg["interval_sec"]) * 1000)

            self.render_payload()
            self.trigger_refresh()

        def closeEvent(self, event) -> None:  # type: ignore[override]
            if self.tray is not None and self.tray.isVisible():
                event.ignore()
                self.hide()
            else:
                event.accept()

        def toggle_window(self) -> None:
            if self.isVisible():
                self.hide()
            else:
                self.show()
                self.raise_()
                self.activateWindow()

        def _on_tray_activated(self, reason: QSystemTrayIcon.ActivationReason) -> None:
            if reason in (QSystemTrayIcon.ActivationReason.Trigger, QSystemTrayIcon.ActivationReason.DoubleClick):
                self.toggle_window()

        def _on_pref_changed(self) -> None:
            for sid, cb in self.checks.items():
                self.cfg["show"][sid] = cb.isChecked()
            iv = int(self.iv_combo.currentData() or 120)
            self.cfg["interval_sec"] = iv
            save_config(self.cfg)
            self.timer.start(iv * 1000)
            self.render_payload()

        def trigger_refresh(self) -> None:
            if self._thread is not None and self._thread.isRunning():
                return
            self.refresh_btn.setEnabled(False)
            self.refresh_btn.setText("Refreshing…")
            self._thread = QThread(self)
            self._worker = CollectWorker()
            self._worker.moveToThread(self._thread)
            self._thread.started.connect(self._worker.run)
            self._worker.done.connect(self._on_collected)
            self._worker.done.connect(self._thread.quit)
            self._thread.finished.connect(self._cleanup_thread)
            self._thread.start()

        def _cleanup_thread(self) -> None:
            self.refresh_btn.setEnabled(True)
            self.refresh_btn.setText("Refresh")
            self._worker = None
            self._thread = None

        def _on_collected(self, payload: dict[str, Any]) -> None:
            self.payload = payload
            self.render_payload()

        def _clear_cards(self) -> None:
            while self.cards_layout.count():
                item = self.cards_layout.takeAt(0)
                w = item.widget()
                if w is not None:
                    w.deleteLater()

        def render_payload(self) -> None:
            self._clear_cards()
            ts = str(self.payload.get("collected_at") or "")
            self.updated_lbl.setText(f"· {ts[11:16]} UTC" if len(ts) >= 16 else "")

            show = self.cfg.get("show") or DEFAULT_CONFIG["show"]
            for svc in self.payload.get("services") or []:
                sid = str(svc.get("id") or "")
                if not show.get(sid, False):
                    continue
                self.cards_layout.addWidget(self._build_card(sid, svc))
            self.cards_layout.addStretch(1)

            if self.tray is not None:
                self.tray.setIcon(make_tray_icon(self.payload, self.cfg))
                self.tray.setToolTip(format_tooltip_lines(self.payload, self.cfg))

        def _build_card(self, sid: str, svc: dict[str, Any]) -> QFrame:
            meta = PROVIDER_META.get(sid, {"title": sid, "accent": "#64748b", "cli": ""})
            card = QFrame()
            card.setFrameShape(QFrame.Shape.StyledPanel)
            lay = QVBoxLayout(card)
            lay.setContentsMargins(12, 10, 12, 10)
            lay.setSpacing(6)

            top = QHBoxLayout()
            dot = QLabel("●")
            dot.setStyleSheet(f"color: {meta['accent']}; font-size: 13px;")
            name = QLabel(f"<b>{meta['title']}</b>")
            top.addWidget(dot)
            top.addWidget(name)
            top.addStretch(1)

            if sid == "ollama":
                running = bool(svc.get("running"))
                st_lbl = QLabel("Running" if running else "Stopped")
                st_lbl.setStyleSheet(f"color: {'#22c55e' if running else '#94a3b8'}; font-weight: 600;")
                top.addWidget(st_lbl)
                btn = QPushButton("Stop" if running else "Start")
                btn.clicked.connect(lambda _=False, r=running: (run_action("ollama-stop" if r else "ollama-start"), QTimer.singleShot(1500, self.trigger_refresh)))
                top.addWidget(btn)
            elif meta["cli"]:
                btn = QPushButton("Open CLI")
                btn.clicked.connect(lambda _=False, act=meta["cli"]: run_action(act))
                top.addWidget(btn)
            lay.addLayout(top)

            if not svc.get("ok"):
                err = QLabel(str(svc.get("error") or "Unavailable"))
                err.setWordWrap(True)
                err.setStyleSheet("opacity: 0.75;")
                lay.addWidget(err)
                return card

            if sid == "deepseek":
                bal = svc.get("balance")
                cur = svc.get("currency") or "USD"
                val = QLabel(f"<span style='font-size:18px;font-weight:700;'>${float(bal):.2f} {cur}</span>" if isinstance(bal, (int, float)) else "Available")
                lay.addWidget(val)
            elif sid == "ollama":
                used = svc.get("gpu_mem_used_mb")
                total = svc.get("gpu_mem_total_mb")
                if isinstance(used, (int, float)) and isinstance(total, (int, float)) and total > 0:
                    pct = int(round((float(used) / float(total)) * 100.0))
                    row = QHBoxLayout()
                    row.addWidget(QLabel("VRAM"))
                    row.addStretch(1)
                    row.addWidget(QLabel(f"{used / 1024:.1f} / {total / 1024:.1f} GB ({pct}%)"))
                    lay.addLayout(row)
                    pb = QProgressBar()
                    pb.setRange(0, 100)
                    pb.setValue(max(0, min(100, pct)))
                    pb.setTextVisible(False)
                    pb.setFixedHeight(8)
                    lay.addWidget(pb)
                loaded = svc.get("loaded_models") or []
                models = svc.get("models") or []
                info_txt = f"Loaded: {', '.join(str(m.get('name', m)) if isinstance(m, dict) else str(m) for m in loaded)}" if loaded else f"Idle · {len(models)} local models installed"
                info = QLabel(info_txt)
                info.setWordWrap(True)
                info.setStyleSheet("opacity: 0.75; font-size: 12px;")
                lay.addWidget(info)
            else:
                for w in svc.get("windows") or []:
                    if not isinstance(w, dict):
                        continue
                    pct = float(w.get("used_pct") or 0.0)
                    res = format_reset_in(w.get("resets_at"))
                    row = QHBoxLayout()
                    row.addWidget(QLabel(f"{w.get('label', '')} window"))
                    row.addStretch(1)
                    right = f"<b>{pct:.1f}%</b>" + (f" · resets {res}" if res else "")
                    row.addWidget(QLabel(right))
                    lay.addLayout(row)
                    pb = QProgressBar()
                    pb.setRange(0, 100)
                    pb.setValue(max(0, min(100, int(round(pct)))))
                    pb.setTextVisible(False)
                    pb.setFixedHeight(8)
                    lay.addWidget(pb)
            return card

    win = DashboardWindow()

    def on_new_conn() -> None:
        sock = server.nextPendingConnection()
        if sock is None:
            return
        sock.waitForReadyRead(200)
        msg = bytes(sock.readAll()).decode("utf-8", errors="ignore").strip()
        sock.disconnectFromServer()
        if msg == "toggle":
            win.toggle_window()
        else:
            win.show()
            win.raise_()
            win.activateWindow()

    server.newConnection.connect(on_new_conn)

    if start_visible or toggle_existing or win.tray is None:
        win.show()

    return app.exec()


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(prog="ai-meter", description="AI Meter cross-desktop app (KDE, GNOME, MATE, XFCE, Hyprland, Niri)")
    parser.add_argument("--window", action="store_true", help="Open the dashboard window immediately")
    parser.add_argument("--toggle", action="store_true", help="Toggle the running dashboard window (or launch it)")
    parser.add_argument("--waybar", action="store_true", help="Print single-line Waybar JSON and exit")
    parser.add_argument("--status", action="store_true", help="Print compact one-line status and exit")
    parser.add_argument("--refresh", action="store_true", help="Force fresh data collection for --waybar / --status")
    args = parser.parse_args(argv)

    if args.waybar or args.status:
        cfg = load_config()
        payload = None if args.refresh else read_cached_payload(max_age_sec=90.0)
        if payload is None:
            payload = run_collector()
        if args.waybar:
            sys.stdout.write(json.dumps(format_waybar_json(payload, cfg), ensure_ascii=False) + "\n")
        else:
            sys.stdout.write(format_compact_status(payload, cfg) + "\n")
        return 0

    return run_gui(start_visible=args.window, toggle_existing=args.toggle)


if __name__ == "__main__":
    raise SystemExit(main())
