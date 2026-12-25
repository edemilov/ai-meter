// SPDX-License-Identifier: GPL-2.0-or-later
// SPDX-FileCopyrightText: 2026 Emil Emilov
/*
    Popup row for one cloud service (Claude, Codex, agy, or DeepSeek).
*/
import QtQuick
import QtQuick.Layouts
import org.kde.plasma.components as PlasmaComponents3
import org.kde.kirigami as Kirigami

Rectangle {
    id: rowCard
    Layout.fillWidth: true
    implicitHeight: contentCol.implicitHeight + Kirigami.Units.smallSpacing * 4
    radius: Kirigami.Units.cornerRadius
    color: Qt.alpha(Kirigami.Theme.textColor, 0.05)
    border.width: 1
    border.color: Qt.alpha(Kirigami.Theme.textColor, 0.10)

    property string title: ""
    property color accentColor: Kirigami.Theme.highlightColor
    property var serviceData: null     // { ok, stale, error, read_at, windows, balance, currency }
    property bool isBalance: false
    property string cliAction: ""
    property string cliLabel: "CLI"
    property string appAction: ""
    property string appLabel: ""
    property bool showLaunchButtons: true
    property int glowAt: 70
    property int fireAt: 90
    property var formatTimeFn: null
    property var formatCountdownFn: null

    signal triggerAction(string actionName, string arg)

    readonly property bool isOk: serviceData !== null && Boolean(serviceData.ok)
    readonly property bool isStale: serviceData !== null && Boolean(serviceData.stale)
    readonly property string errMsg: (serviceData && serviceData.error) ? String(serviceData.error) : ""
    readonly property var windows: (serviceData && serviceData.windows) ? serviceData.windows : []
    readonly property bool hasNumbers: isBalance
        ? (serviceData !== null && serviceData.balance !== null && serviceData.balance !== undefined)
        : (windows.length > 0)

    function pctColor(pct) {
        if (pct >= fireAt) return "#ff4a18"
        if (pct >= glowAt) return "#ffb030"
        return accentColor
    }

    ColumnLayout {
        id: contentCol
        anchors.fill: parent
        anchors.margins: Kirigami.Units.smallSpacing * 2
        spacing: Kirigami.Units.smallSpacing

        // Header line: dot + title + status badge + last-good time + launch buttons
        RowLayout {
            Layout.fillWidth: true
            spacing: Kirigami.Units.smallSpacing

            Rectangle {
                width: 8
                height: 8
                radius: 4
                color: isOk ? accentColor : Kirigami.Theme.disabledTextColor
            }

            PlasmaComponents3.Label {
                text: rowCard.title
                font.bold: true
            }

            // Status tag when unavailable / stale
            Rectangle {
                visible: !isOk
                radius: 3
                color: Qt.alpha(Kirigami.Theme.negativeTextColor, 0.18)
                implicitWidth: statusLbl.implicitWidth + 8
                implicitHeight: statusLbl.implicitHeight + 2
                PlasmaComponents3.Label {
                    id: statusLbl
                    anchors.centerIn: parent
                    text: isStale ? "unavailable · old" : "unavailable"
                    font.pointSize: Kirigami.Theme.smallFont.pointSize
                    color: Kirigami.Theme.negativeTextColor
                }
            }

            Item { Layout.fillWidth: true }

            PlasmaComponents3.Label {
                visible: serviceData !== null && Boolean(serviceData.read_at)
                text: (serviceData && serviceData.read_at && formatTimeFn) ? formatTimeFn(serviceData.read_at) : ""
                font.pointSize: Kirigami.Theme.smallFont.pointSize
                opacity: 0.65
            }

            PlasmaComponents3.ToolButton {
                visible: rowCard.showLaunchButtons && cliAction !== ""
                text: cliLabel
                font.pointSize: Kirigami.Theme.smallFont.pointSize
                display: PlasmaComponents3.AbstractButton.TextOnly
                onClicked: rowCard.triggerAction(cliAction, "")
            }

            PlasmaComponents3.ToolButton {
                visible: rowCard.showLaunchButtons && appAction !== "" && appLabel !== ""
                text: appLabel
                font.pointSize: Kirigami.Theme.smallFont.pointSize
                display: PlasmaComponents3.AbstractButton.TextOnly
                onClicked: rowCard.triggerAction(appAction, "")
            }
        }

        // Error reason line
        PlasmaComponents3.Label {
            visible: !isOk && errMsg !== ""
            Layout.fillWidth: true
            text: errMsg
            wrapMode: Text.WordWrap
            font.pointSize: Kirigami.Theme.smallFont.pointSize
            color: Kirigami.Theme.negativeTextColor
            opacity: 0.9
        }

        // DeepSeek balance display (no glow/fire)
        RowLayout {
            visible: isBalance && hasNumbers
            Layout.fillWidth: true
            opacity: isStale ? 0.6 : 1.0
            spacing: Kirigami.Units.smallSpacing

            PlasmaComponents3.Label {
                text: "Balance:"
                font.pointSize: Kirigami.Theme.smallFont.pointSize
                opacity: 0.75
            }
            PlasmaComponents3.Label {
                text: {
                    if (!serviceData || serviceData.balance === null || serviceData.balance === undefined) return "–"
                    const sym = (serviceData.currency === "USD") ? "$" : ""
                    const cur = (serviceData.currency && serviceData.currency !== "USD") ? (" " + serviceData.currency) : ""
                    return sym + Number(serviceData.balance).toFixed(2) + cur
                }
                font.bold: true
            }
            Item { Layout.fillWidth: true }
        }

        // Quota windows (5h / 7d / etc.)
        Repeater {
            model: isBalance ? [] : windows
            delegate: ColumnLayout {
                required property var modelData
                Layout.fillWidth: true
                spacing: 2
                opacity: rowCard.isStale ? 0.6 : 1.0

                readonly property real pct: Math.max(0, Math.min(100, Number(modelData.used_pct) || 0))

                RowLayout {
                    Layout.fillWidth: true
                    spacing: Kirigami.Units.smallSpacing

                    PlasmaComponents3.Label {
                        text: String(modelData.label || "")
                        font.pointSize: Kirigami.Theme.smallFont.pointSize
                        font.bold: true
                        Layout.minimumWidth: 36
                    }
                    PlasmaComponents3.Label {
                        text: Math.round(pct) + "%"
                        font.pointSize: Kirigami.Theme.smallFont.pointSize
                        font.bold: pct >= 70
                        color: pct >= 70 ? rowCard.pctColor(pct) : Kirigami.Theme.textColor
                    }
                    Item { Layout.fillWidth: true }
                    PlasmaComponents3.Label {
                        visible: Boolean(modelData.resets_at)
                        text: (modelData.resets_at && rowCard.formatCountdownFn)
                            ? ("resets " + rowCard.formatCountdownFn(modelData.resets_at))
                            : ""
                        font.pointSize: Kirigami.Theme.smallFont.pointSize
                        opacity: 0.70
                    }
                }

                // Progress bar
                Rectangle {
                    Layout.fillWidth: true
                    height: 5
                    radius: 2.5
                    color: Qt.alpha(Kirigami.Theme.textColor, 0.12)
                    Rectangle {
                        height: parent.height
                        width: Math.max(pct > 0 ? 4 : 0, parent.width * (pct / 100.0))
                        radius: 2.5
                        color: rowCard.pctColor(pct)
                    }
                }
            }
        }
    }
}
