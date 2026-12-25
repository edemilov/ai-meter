// SPDX-License-Identifier: GPL-2.0-or-later
// SPDX-FileCopyrightText: 2026 Emil Emilov
/*
    Accounts & Keys configuration tab — polished native KDE Plasma 6 / Kirigami UI.
    Security: Never stores API keys or OAuth tokens in Plasma's plain-text config.
*/
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import org.kde.kcmutils as KCM
import org.kde.plasma.plasma5support as Plasma5Support

KCM.SimpleKCM {
    id: accRoot

    property var statusMap: ({})
    property bool checking: false

    function localFilePath(relUrl) {
        let s = String(Qt.resolvedUrl(relUrl))
        if (s.startsWith("file://")) s = s.slice(7)
        return decodeURIComponent(s)
    }

    function shellQuote(arg) {
        return "'" + String(arg).replace(/'/g, "'\\''") + "'"
    }

    readonly property string actionPath: localFilePath("../tools/action.sh")

    readonly property int readyCount: (statusOk("claude") ? 1 : 0)
        + (statusOk("codex") ? 1 : 0)
        + (statusOk("agy") ? 1 : 0)
        + (statusOk("deepseek") ? 1 : 0)
        + (statusOk("ollama") ? 1 : 0)

    function statusText(id) {
        const rec = statusMap[id]
        return rec ? String(rec.text || "Unknown") : "Checking…"
    }

    function shortBadge(id) {
        const rec = statusMap[id]
        if (!rec) return "Checking…"
        if (id === "deepseek") {
            if (rec.ok) return "Key saved · 0600"
            return rec.configured ? "Fix permissions" : "Not set"
        }
        if (id === "ollama") {
            return rec.running ? "Running" : "Stopped"
        }
        return rec.ok ? "Connected" : "Sign in needed"
    }

    function statusOk(id) {
        const rec = statusMap[id]
        return rec !== undefined && Boolean(rec.ok)
    }

    function checkStatus() {
        if (checking) return
        checking = true
        statusSource.connectSource("bash " + shellQuote(actionPath) + " 'accounts-status'")
    }

    function runAccountAction(actionName) {
        actionSource.connectSource("bash " + shellQuote(actionPath) + " " + shellQuote(actionName))
    }

    Plasma5Support.DataSource {
        id: statusSource
        engine: "executable"
        connectedSources: []
        onNewData: function(sourceName, data) {
            disconnectSource(sourceName)
            accRoot.checking = false
            const out = (data["stdout"] || "").trim()
            if (out !== "") {
                try {
                    accRoot.statusMap = JSON.parse(out)
                } catch (e) {}
            }
        }
    }

    Plasma5Support.DataSource {
        id: actionSource
        engine: "executable"
        connectedSources: []
        onNewData: function(sourceName, data) {
            disconnectSource(sourceName)
            recheckTimer.restart()
        }
    }

    Timer {
        id: recheckTimer
        interval: 600
        repeat: false
        onTriggered: accRoot.checkStatus()
    }

    Component.onCompleted: accRoot.checkStatus()

    component ProviderCard: Rectangle {
        id: card
        property string title: ""
        property string badgeChar: ""
        property string detail: ""
        property string sourceHint: ""
        property color brandColor: Kirigami.Theme.highlightColor
        property bool ok: false
        property string pillText: ""
        property bool hovered: cardHover.hovered
        default property alias actions: actionRow.data

        Layout.fillWidth: true
        Layout.fillHeight: true
        implicitHeight: cardCol.implicitHeight + 24
        radius: 9
        clip: true
        color: hovered
            ? Qt.alpha(Kirigami.Theme.textColor, 0.065)
            : Qt.alpha(Kirigami.Theme.textColor, 0.038)
        border.width: 1
        border.color: hovered
            ? Qt.alpha(card.brandColor, 0.45)
            : Qt.alpha(Kirigami.Theme.textColor, 0.11)

        Behavior on color { ColorAnimation { duration: 140 } }
        Behavior on border.color { ColorAnimation { duration: 140 } }

        HoverHandler { id: cardHover }

        // Crisp left brand accent bar
        Rectangle {
            anchors.left: parent.left
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            width: 3
            color: card.ok ? card.brandColor : Qt.alpha(card.brandColor, 0.35)
        }

        ColumnLayout {
            id: cardCol
            anchors.fill: parent
            anchors.leftMargin: 15
            anchors.rightMargin: 13
            anchors.topMargin: 12
            anchors.bottomMargin: 12
            spacing: 8

            // Header: monogram + name + status pill
            RowLayout {
                Layout.fillWidth: true
                spacing: 9

                Rectangle {
                    width: 26
                    height: 26
                    radius: 7
                    color: Qt.alpha(card.brandColor, 0.18)
                    border.width: 1
                    border.color: Qt.alpha(card.brandColor, 0.45)

                    Label {
                        anchors.centerIn: parent
                        text: card.badgeChar
                        font.bold: true
                        font.pixelSize: 12
                        color: card.brandColor
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 1
                    Label {
                        text: card.title
                        font.bold: true
                        elide: Text.ElideRight
                        Layout.fillWidth: true
                    }
                    Label {
                        visible: card.sourceHint !== ""
                        text: card.sourceHint
                        font.pointSize: Kirigami.Theme.smallFont.pointSize - 0.5
                        opacity: 0.58
                        elide: Text.ElideMiddle
                        Layout.fillWidth: true
                    }
                }

                // Compact status pill
                Rectangle {
                    radius: 10
                    color: card.ok
                        ? Qt.alpha(Kirigami.Theme.positiveTextColor, 0.15)
                        : Qt.alpha(Kirigami.Theme.neutralTextColor, 0.15)
                    border.width: 1
                    border.color: card.ok
                        ? Qt.alpha(Kirigami.Theme.positiveTextColor, 0.35)
                        : Qt.alpha(Kirigami.Theme.neutralTextColor, 0.32)
                    implicitWidth: pillRow.implicitWidth + 14
                    implicitHeight: pillRow.implicitHeight + 6

                    RowLayout {
                        id: pillRow
                        anchors.centerIn: parent
                        spacing: 5
                        Rectangle {
                            width: 6
                            height: 6
                            radius: 3
                            color: card.ok ? Kirigami.Theme.positiveTextColor : Kirigami.Theme.neutralTextColor
                        }
                        Label {
                            text: card.pillText
                            font.pointSize: Kirigami.Theme.smallFont.pointSize
                            font.bold: true
                            color: card.ok ? Kirigami.Theme.positiveTextColor : Kirigami.Theme.neutralTextColor
                        }
                    }
                }
            }

            // Detail / live status line
            Label {
                visible: card.detail !== ""
                Layout.fillWidth: true
                text: card.detail
                wrapMode: Text.WordWrap
                font.pointSize: Kirigami.Theme.smallFont.pointSize
                opacity: 0.74
            }

            // Hairline separator above actions
            Rectangle {
                Layout.fillWidth: true
                height: 1
                color: Qt.alpha(Kirigami.Theme.textColor, 0.08)
            }

            // Action bar
            Flow {
                id: actionRow
                Layout.fillWidth: true
                spacing: 6
            }
        }
    }

    ColumnLayout {
        id: mainCol
        width: parent.width
        spacing: 14

        // ---- Top overview banner --------------------------------------------
        Rectangle {
            Layout.fillWidth: true
            implicitHeight: bannerRow.implicitHeight + 22
            radius: 10
            color: Qt.alpha(Kirigami.Theme.highlightColor, 0.09)
            border.width: 1
            border.color: Qt.alpha(Kirigami.Theme.highlightColor, 0.24)

            RowLayout {
                id: bannerRow
                anchors.fill: parent
                anchors.margins: 11
                spacing: 12

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 3

                    RowLayout {
                        spacing: 8
                        Label {
                            text: "Connected Services"
                            font.bold: true
                            font.pointSize: Kirigami.Theme.defaultFont.pointSize * 1.05
                        }
                        Rectangle {
                            radius: 9
                            color: Qt.alpha(Kirigami.Theme.highlightColor, 0.22)
                            implicitWidth: cntLbl.implicitWidth + 12
                            implicitHeight: cntLbl.implicitHeight + 4
                            Label {
                                id: cntLbl
                                anchors.centerIn: parent
                                text: accRoot.readyCount + " / 5 ready"
                                font.pointSize: Kirigami.Theme.smallFont.pointSize
                                font.bold: true
                                color: Kirigami.Theme.highlightColor
                            }
                        }
                    }

                    Label {
                        Layout.fillWidth: true
                        text: "OAuth tokens stay inside each CLI. DeepSeek key is stored 0600 in ~/.config/secrets/deepseek.env — never in Plasma config."
                        wrapMode: Text.WordWrap
                        font.pointSize: Kirigami.Theme.smallFont.pointSize
                        opacity: 0.75
                    }
                }

                Button {
                    text: accRoot.checking ? "Checking…" : "Recheck"
                    icon.name: "view-refresh"
                    enabled: !accRoot.checking
                    onClicked: accRoot.checkStatus()
                }
            }
        }

        // ---- Section 1: Cloud Providers (2-col on wide, 1-col on narrow) ----
        Label {
            text: "CLOUD PROVIDERS & API KEYS"
            font.pointSize: Kirigami.Theme.smallFont.pointSize
            font.bold: true
            font.letterSpacing: 0.8
            opacity: 0.58
        }

        GridLayout {
            Layout.fillWidth: true
            columns: mainCol.width >= 540 ? 2 : 1
            columnSpacing: 10
            rowSpacing: 10

            // Claude
            ProviderCard {
                title: "Claude"
                badgeChar: "C"
                sourceHint: "~/.claude/.credentials.json"
                brandColor: "#d97757"
                ok: accRoot.statusOk("claude")
                pillText: accRoot.shortBadge("claude")
                detail: accRoot.statusText("claude")

                Button {
                    text: "Sign in (CLI)"
                    icon.name: "utilities-terminal"
                    onClicked: accRoot.runAccountAction("launch-claude-cli")
                }
                Button {
                    text: "Desktop"
                    onClicked: accRoot.runAccountAction("launch-claude-desktop")
                }
            }

            // agy (Antigravity)
            ProviderCard {
                title: "agy (Antigravity)"
                badgeChar: "A"
                sourceHint: "agy usage --json"
                brandColor: "#4c8bf5"
                ok: accRoot.statusOk("agy")
                pillText: accRoot.shortBadge("agy")
                detail: accRoot.statusText("agy")

                Button {
                    text: "Sign in (CLI)"
                    icon.name: "utilities-terminal"
                    onClicked: accRoot.runAccountAction("launch-agy-cli")
                }
                Button {
                    text: "Antigravity"
                    onClicked: accRoot.runAccountAction("launch-antigravity")
                }
            }

            // Codex
            ProviderCard {
                title: "Codex"
                badgeChar: "X"
                sourceHint: "~/.codex/auth.json"
                brandColor: "#10a37f"
                ok: accRoot.statusOk("codex")
                pillText: accRoot.shortBadge("codex")
                detail: accRoot.statusText("codex")

                Button {
                    text: "Sign in (CLI)"
                    icon.name: "utilities-terminal"
                    onClicked: accRoot.runAccountAction("launch-codex-cli")
                }
            }

            // DeepSeek
            ProviderCard {
                title: "DeepSeek"
                badgeChar: "$"
                sourceHint: "~/.config/secrets/deepseek.env"
                brandColor: "#6366f1"
                ok: accRoot.statusOk("deepseek")
                pillText: accRoot.shortBadge("deepseek")
                detail: (accRoot.statusMap.deepseek && accRoot.statusMap.deepseek.configured)
                    ? "Key masked: sk-••••••••••••••••  (owner-only 0600)"
                    : "Add your DeepSeek API key to display remaining USD balance."

                Button {
                    text: (accRoot.statusMap.deepseek && accRoot.statusMap.deepseek.configured)
                        ? "Update Key…"
                        : "Set API Key…"
                    icon.name: "dialog-password"
                    onClicked: accRoot.runAccountAction("deepseek-set-key")
                }
                Button {
                    visible: Boolean(accRoot.statusMap.deepseek && accRoot.statusMap.deepseek.configured)
                    text: "Clear"
                    icon.name: "edit-delete"
                    onClicked: accRoot.runAccountAction("deepseek-clear-key")
                }
            }
        }

        // ---- Section 2: Local Engine ----------------------------------------
        Label {
            text: "LOCAL MODELS & GPU"
            font.pointSize: Kirigami.Theme.smallFont.pointSize
            font.bold: true
            font.letterSpacing: 0.8
            opacity: 0.58
            Layout.topMargin: 2
        }

        ProviderCard {
            title: "Local Ollama & AMD GPU"
            badgeChar: "O"
            sourceHint: "127.0.0.1:11434 · amd-smi VRAM"
            brandColor: Kirigami.Theme.positiveTextColor
            ok: accRoot.statusOk("ollama")
            pillText: accRoot.shortBadge("ollama")
            detail: accRoot.statusText("ollama")

            Button {
                readonly property bool isRunning: Boolean(accRoot.statusMap.ollama && accRoot.statusMap.ollama.running)
                text: isRunning ? "Stop Ollama" : "Start Ollama"
                icon.name: isRunning ? "media-playback-stop" : "media-playback-start"
                onClicked: accRoot.runAccountAction(isRunning ? "ollama-stop" : "ollama-start")
            }
            Button {
                text: "Open Hermes"
                icon.name: "system-run"
                onClicked: accRoot.runAccountAction("launch-hermes-desktop")
            }
        }
    }
}
