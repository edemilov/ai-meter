// SPDX-License-Identifier: GPL-2.0-or-later
// SPDX-FileCopyrightText: 2026 Emil Emilov
/*
    AI Meter: KDE Plasma 6 panel widget.
    Panel: one small Hot Meter per cloud quota service (Claude, Codex, agy)
           + DeepSeek balance (money left, no glow/fire). Grey dash when no data.
    Popup: all 5 rows (Claude, Codex, agy, DeepSeek, Local Ollama + GPU) with
           24-hour timestamps, reset countdowns, and safe launch/service actions.
*/
import QtQuick
import QtQuick.Layouts
import org.kde.plasma.plasmoid
import org.kde.plasma.core as PlasmaCore
import org.kde.plasma.components as PlasmaComponents3
import org.kde.plasma.plasma5support as Plasma5Support
import org.kde.kirigami as Kirigami

PlasmoidItem {
    id: root

    Plasmoid.title: "AI Meter"
    Plasmoid.backgroundHints: PlasmaCore.Types.DefaultBackground | PlasmaCore.Types.ConfigurableBackground
    preferredRepresentation: compactRepresentation

    // ---- script path helpers ------------------------------------------------
    function localFilePath(relUrl) {
        let s = String(Qt.resolvedUrl(relUrl))
        if (s.startsWith("file://")) s = s.slice(7)
        return decodeURIComponent(s)
    }

    function shellQuote(arg) {
        return "'" + String(arg).replace(/'/g, "'\\''") + "'"
    }

    readonly property string collectorPath: localFilePath("../tools/collect.py")
    readonly property string actionPath: localFilePath("../tools/action.sh")

    // ---- state (current merged with last good readings) ---------------------
    property bool busy: false
    property string lastCollectedAt: ""
    property var serviceMap: ({})     // id -> merged record for UI
    property var lastGoodMap: ({})    // id -> last ok record

    function serviceRec(id) {
        return serviceMap[id] || null
    }

    function maxWindowPct(id) {
        const rec = serviceRec(id)
        if (!rec || !rec.windows || rec.windows.length === 0) return -1
        let best = -1
        for (let i = 0; i < rec.windows.length; i++) {
            const v = Number(rec.windows[i].used_pct)
            if (!isNaN(v) && v > best) best = v
        }
        return best
    }

    function hasQuotaData(id) {
        return maxWindowPct(id) >= 0
    }

    function isStale(id) {
        const rec = serviceRec(id)
        return rec !== null && Boolean(rec.stale)
    }

    function deepseekPanelText() {
        const rec = serviceRec("deepseek")
        if (!rec || rec.balance === null || rec.balance === undefined) return "–"
        const sym = (rec.currency === "USD") ? "$" : ""
        return sym + Number(rec.balance).toFixed(2)
    }

    // ---- 24-hour time and countdown formatting ------------------------------
    function pad2(n) { return n < 10 ? "0" + n : String(n) }

    function formatTime24(isoStr) {
        if (!isoStr) return ""
        const d = new Date(isoStr)
        if (isNaN(d.getTime())) return ""
        return pad2(d.getHours()) + ":" + pad2(d.getMinutes())
    }

    function formatDateTime24(isoStr) {
        if (!isoStr) return ""
        const d = new Date(isoStr)
        if (isNaN(d.getTime())) return ""
        return d.getFullYear() + "-" + pad2(d.getMonth() + 1) + "-" + pad2(d.getDate())
            + " " + pad2(d.getHours()) + ":" + pad2(d.getMinutes())
    }

    function formatCountdown(isoStr) {
        if (!isoStr) return ""
        const target = new Date(isoStr)
        if (isNaN(target.getTime())) return ""
        const diffMs = target.getTime() - Date.now()
        if (diffMs <= 0) return "now"
        const totalMin = Math.floor(diffMs / 60000)
        const days = Math.floor(totalMin / 1440)
        const hours = Math.floor((totalMin % 1440) / 60)
        const mins = totalMin % 60
        const clock = formatTime24(isoStr)
        if (days > 0) return "in " + days + "d " + hours + "h (" + clock + ")"
        if (hours > 0) return "in " + hours + "h " + mins + "m (" + clock + ")"
        return "in " + mins + "m (" + clock + ")"
    }

    // ---- collector execution ------------------------------------------------
    function refresh() {
        if (busy) return
        busy = true
        const cmd = "python3 " + shellQuote(collectorPath)
        collectorSource.connectSource(cmd)
    }

    function runAction(actionName, arg) {
        let cmd = "bash " + shellQuote(actionPath) + " " + shellQuote(actionName)
        if (arg && arg !== "") {
            cmd += " " + shellQuote(arg)
        }
        actionSource.connectSource(cmd)
        if (actionName === "ollama-start" || actionName === "ollama-stop") {
            postActionRefreshTimer.restart()
        }
    }

    function ingestPayload(rawStdout) {
        let parsed = null
        try {
            parsed = JSON.parse(rawStdout)
        } catch (e) {
            return
        }
        if (!parsed || !Array.isArray(parsed.services)) return

        const nextGood = Object.assign({}, lastGoodMap)
        const nextMap = Object.assign({}, serviceMap)

        for (let i = 0; i < parsed.services.length; i++) {
            const s = parsed.services[i]
            if (!s || !s.id) continue
            if (s.ok) {
                const goodCopy = Object.assign({}, s, { stale: false })
                nextGood[s.id] = goodCopy
                nextMap[s.id] = goodCopy
            } else {
                const prev = nextGood[s.id]
                if (prev) {
                    // Keep last good numbers, mark stale, attach current error reason
                    nextMap[s.id] = Object.assign({}, prev, {
                        ok: false,
                        stale: true,
                        error: s.error || "unavailable"
                    })
                } else {
                    nextMap[s.id] = Object.assign({}, s, { stale: false })
                }
            }
        }

        lastGoodMap = nextGood
        serviceMap = nextMap
        lastCollectedAt = parsed.collected_at || ""
    }

    Plasma5Support.DataSource {
        id: collectorSource
        engine: "executable"
        connectedSources: []
        onNewData: function(sourceName, data) {
            disconnectSource(sourceName)
            root.busy = false
            const out = data["stdout"] || ""
            if (out.trim() !== "") {
                root.ingestPayload(out)
            }
        }
    }

    Plasma5Support.DataSource {
        id: actionSource
        engine: "executable"
        connectedSources: []
        onNewData: function(sourceName, data) {
            disconnectSource(sourceName)
        }
    }

    // Refresh on configured interval
    Timer {
        id: pollTimer
        interval: Math.max(1, Number(Plasmoid.configuration.refreshMinutes) || 5) * 60 * 1000
        repeat: true
        running: true
        onTriggered: root.refresh()
    }

    // Short delay after starting/stopping Ollama
    Timer {
        id: postActionRefreshTimer
        interval: 1500
        repeat: false
        running: false
        onTriggered: root.refresh()
    }

    // Refresh whenever popup opens
    onExpandedChanged: {
        if (expanded) root.refresh()
    }

    Component.onCompleted: root.refresh()

    // ---- tooltip ------------------------------------------------------------
    toolTipMainText: "AI Meter"
    toolTipSubText: {
        const lines = []
        function addQ(name, id) {
            const p = maxWindowPct(id)
            const r = serviceRec(id)
            if (p >= 0) {
                lines.push(name + ": " + Math.round(p) + "%" + (r && r.stale ? " (old)" : ""))
            } else {
                lines.push(name + ": –")
            }
        }
        if (Plasmoid.configuration.panelShowClaude || Plasmoid.configuration.popupShowClaude) addQ("Claude", "claude")
        if (Plasmoid.configuration.panelShowCodex || Plasmoid.configuration.popupShowCodex) addQ("Codex", "codex")
        if (Plasmoid.configuration.panelShowAgy || Plasmoid.configuration.popupShowAgy) addQ("agy", "agy")
        if (Plasmoid.configuration.panelShowDeepseek || Plasmoid.configuration.popupShowDeepseek) {
            lines.push("DeepSeek: " + deepseekPanelText())
        }
        const loc = serviceRec("ollama")
        if (loc && Plasmoid.configuration.popupShowLocal) {
            lines.push("Ollama: " + (loc.running ? "on" : "off"))
        }
        return lines.length > 0 ? lines.join("  ·  ") : "AI Meter"
    }

    // ---- compact panel representation ---------------------------------------
    compactRepresentation: Item {
        id: compactRoot
        readonly property bool vertical: Plasmoid.formFactor === PlasmaCore.Types.Vertical
        readonly property real thick: Math.max(24, vertical ? width : height)
        readonly property real meterSize: thick

        Layout.minimumWidth: vertical ? Kirigami.Units.iconSizes.small : compactLayout.implicitWidth + 6
        Layout.preferredWidth: vertical ? -1 : compactLayout.implicitWidth + 6
        Layout.minimumHeight: vertical ? compactLayout.implicitHeight + 6 : Kirigami.Units.iconSizes.small
        Layout.preferredHeight: vertical ? compactLayout.implicitHeight + 6 : -1

        GridLayout {
            id: compactLayout
            anchors.centerIn: parent
            readonly property int shownCount: (Plasmoid.configuration.panelShowClaude ? 1 : 0)
                + (Plasmoid.configuration.panelShowCodex ? 1 : 0)
                + (Plasmoid.configuration.panelShowAgy ? 1 : 0)
                + (Plasmoid.configuration.panelShowDeepseek ? 1 : 0)
            columns: compactRoot.vertical ? 1 : Math.max(1, shownCount)
            rows: compactRoot.vertical ? Math.max(1, shownCount) : 1
            columnSpacing: 4
            rowSpacing: 4

            MiniMeter {
                visible: Plasmoid.configuration.panelShowClaude
                Layout.preferredWidth: visible ? compactRoot.meterSize : 0
                Layout.preferredHeight: visible ? compactRoot.meterSize : 0
                shortLabel: "C"
                baseColor: "#d97757"
                glowAt: Number(Plasmoid.configuration.glowThreshold) || 70
                fireAt: Number(Plasmoid.configuration.fireThreshold) || 90
                enableEffects: Plasmoid.configuration.enableFireEffects
                useFireFlames: Boolean(Plasmoid.configuration.useFireFlames)
                hasData: root.hasQuotaData("claude")
                stale: root.isStale("claude")
                value: Math.max(0, root.maxWindowPct("claude"))
            }

            MiniMeter {
                visible: Plasmoid.configuration.panelShowCodex
                Layout.preferredWidth: visible ? compactRoot.meterSize : 0
                Layout.preferredHeight: visible ? compactRoot.meterSize : 0
                shortLabel: "X"
                baseColor: "#10a37f"
                glowAt: Number(Plasmoid.configuration.glowThreshold) || 70
                fireAt: Number(Plasmoid.configuration.fireThreshold) || 90
                enableEffects: Plasmoid.configuration.enableFireEffects
                useFireFlames: Boolean(Plasmoid.configuration.useFireFlames)
                hasData: root.hasQuotaData("codex")
                stale: root.isStale("codex")
                value: Math.max(0, root.maxWindowPct("codex"))
            }

            MiniMeter {
                visible: Plasmoid.configuration.panelShowAgy
                Layout.preferredWidth: visible ? compactRoot.meterSize : 0
                Layout.preferredHeight: visible ? compactRoot.meterSize : 0
                shortLabel: "A"
                baseColor: "#4c8bf5"
                glowAt: Number(Plasmoid.configuration.glowThreshold) || 70
                fireAt: Number(Plasmoid.configuration.fireThreshold) || 90
                enableEffects: Plasmoid.configuration.enableFireEffects
                useFireFlames: Boolean(Plasmoid.configuration.useFireFlames)
                hasData: root.hasQuotaData("agy")
                stale: root.isStale("agy")
                value: Math.max(0, root.maxWindowPct("agy"))
            }

            // DeepSeek balance (money left, no glow/fire)
            Text {
                visible: Plasmoid.configuration.panelShowDeepseek
                Layout.alignment: Qt.AlignVCenter | Qt.AlignHCenter
                Layout.leftMargin: (visible && !compactRoot.vertical) ? 2 : 0
                Layout.rightMargin: (visible && !compactRoot.vertical) ? 2 : 0
                text: root.deepseekPanelText()
                color: {
                    const rec = root.serviceRec("deepseek")
                    if (!rec || rec.balance === null || rec.balance === undefined) return Kirigami.Theme.disabledTextColor
                    return rec.stale ? Qt.alpha(Kirigami.Theme.textColor, 0.6) : Kirigami.Theme.textColor
                }
                font.family: Kirigami.Theme.defaultFont.family
                font.pixelSize: Math.max(10, Math.round(compactRoot.thick * 0.36))
            }

            // Fallback label if all panel items are hidden
            Text {
                visible: compactLayout.shownCount === 0
                Layout.alignment: Qt.AlignVCenter | Qt.AlignHCenter
                text: "AI"
                color: Kirigami.Theme.textColor
                font.bold: true
                font.pixelSize: Math.max(10, Math.round(compactRoot.thick * 0.38))
            }
        }

        MouseArea {
            anchors.fill: parent
            onClicked: root.expanded = !root.expanded
        }
    }

    // ---- full popup representation ------------------------------------------
    fullRepresentation: Item {
        Layout.minimumWidth: Kirigami.Units.gridUnit * 22
        Layout.preferredWidth: Kirigami.Units.gridUnit * 24
        Layout.minimumHeight: Kirigami.Units.gridUnit * 20
        Layout.preferredHeight: Math.min(Kirigami.Units.gridUnit * 34, popupCol.implicitHeight + Kirigami.Units.largeSpacing * 2)

        ColumnLayout {
            id: popupCol
            anchors.fill: parent
            anchors.margins: Kirigami.Units.smallSpacing * 2
            spacing: Kirigami.Units.smallSpacing * 1.5

            // Top bar
            RowLayout {
                Layout.fillWidth: true
                spacing: Kirigami.Units.smallSpacing

                PlasmaComponents3.Label {
                    text: "AI Meter"
                    font.bold: true
                    font.pointSize: Kirigami.Theme.defaultFont.pointSize * 1.15
                }
                Item { Layout.fillWidth: true }
                PlasmaComponents3.Label {
                    visible: root.lastCollectedAt !== ""
                    text: root.busy ? "updating…" : ("updated " + root.formatTime24(root.lastCollectedAt))
                    font.pointSize: Kirigami.Theme.smallFont.pointSize
                    opacity: 0.65
                }
                PlasmaComponents3.ToolButton {
                    icon.name: "view-refresh"
                    enabled: !root.busy
                    PlasmaComponents3.ToolTip.visible: hovered
                    PlasmaComponents3.ToolTip.text: "Refresh now"
                    onClicked: root.refresh()
                }
                PlasmaComponents3.ToolButton {
                    icon.name: "configure"
                    PlasmaComponents3.ToolTip.visible: hovered
                    PlasmaComponents3.ToolTip.text: "Configure AI Meter"
                    onClicked: {
                        const act = Plasmoid.internalAction("configure")
                        if (act) act.trigger()
                    }
                }
            }

            // 1. Claude
            ServiceRow {
                visible: Boolean(Plasmoid.configuration.popupShowClaude)
                title: "Claude"
                accentColor: "#d97757"
                serviceData: root.serviceRec("claude")
                cliAction: "launch-claude-cli"
                cliLabel: "CLI"
                appAction: "launch-claude-desktop"
                appLabel: "Desktop"
                showLaunchButtons: Boolean(Plasmoid.configuration.popupShowLaunchButtons)
                glowAt: Number(Plasmoid.configuration.glowThreshold) || 70
                fireAt: Number(Plasmoid.configuration.fireThreshold) || 90
                formatTimeFn: root.formatTime24
                formatCountdownFn: root.formatCountdown
                onTriggerAction: function(act, arg) { root.runAction(act, arg) }
            }

            // 2. Codex
            ServiceRow {
                visible: Boolean(Plasmoid.configuration.popupShowCodex)
                title: "Codex"
                accentColor: "#10a37f"
                serviceData: root.serviceRec("codex")
                cliAction: "launch-codex-cli"
                cliLabel: "CLI"
                showLaunchButtons: Boolean(Plasmoid.configuration.popupShowLaunchButtons)
                glowAt: Number(Plasmoid.configuration.glowThreshold) || 70
                fireAt: Number(Plasmoid.configuration.fireThreshold) || 90
                formatTimeFn: root.formatTime24
                formatCountdownFn: root.formatCountdown
                onTriggerAction: function(act, arg) { root.runAction(act, arg) }
            }

            // 3. agy (Antigravity)
            ServiceRow {
                visible: Boolean(Plasmoid.configuration.popupShowAgy)
                title: "agy"
                accentColor: "#4c8bf5"
                serviceData: root.serviceRec("agy")
                cliAction: "launch-agy-cli"
                cliLabel: "CLI"
                appAction: "launch-antigravity"
                appLabel: "Antigravity"
                showLaunchButtons: Boolean(Plasmoid.configuration.popupShowLaunchButtons)
                glowAt: Number(Plasmoid.configuration.glowThreshold) || 70
                fireAt: Number(Plasmoid.configuration.fireThreshold) || 90
                formatTimeFn: root.formatTime24
                formatCountdownFn: root.formatCountdown
                onTriggerAction: function(act, arg) { root.runAction(act, arg) }
            }

            // 4. DeepSeek
            ServiceRow {
                visible: Boolean(Plasmoid.configuration.popupShowDeepseek)
                title: "DeepSeek"
                accentColor: "#6366f1"
                isBalance: true
                serviceData: root.serviceRec("deepseek")
                cliAction: "launch-deepseek-cli"
                cliLabel: "CLI"
                showLaunchButtons: Boolean(Plasmoid.configuration.popupShowLaunchButtons)
                formatTimeFn: root.formatTime24
                formatCountdownFn: root.formatCountdown
                onTriggerAction: function(act, arg) { root.runAction(act, arg) }
            }

            // 5. Local Ollama + GPU
            LocalRow {
                visible: Boolean(Plasmoid.configuration.popupShowLocal)
                serviceData: root.serviceRec("ollama")
                showModels: Boolean(Plasmoid.configuration.popupShowModels)
                showLaunchButtons: Boolean(Plasmoid.configuration.popupShowLaunchButtons)
                formatTimeFn: root.formatTime24
                formatDateTimeFn: root.formatDateTime24
                onTriggerAction: function(act, arg) { root.runAction(act, arg) }
            }
        }
    }
}
