// SPDX-License-Identifier: GPL-2.0-or-later
// SPDX-FileCopyrightText: 2026 Emil Emilov
/*
    Popup row for Local Ollama + AMD GPU VRAM + installed models.
*/
import QtQuick
import QtQuick.Layouts
import org.kde.plasma.components as PlasmaComponents3
import org.kde.kirigami as Kirigami

Rectangle {
    id: localCard
    Layout.fillWidth: true
    implicitHeight: contentCol.implicitHeight + Kirigami.Units.smallSpacing * 4
    radius: Kirigami.Units.cornerRadius
    color: Qt.alpha(Kirigami.Theme.textColor, 0.05)
    border.width: 1
    border.color: Qt.alpha(Kirigami.Theme.textColor, 0.10)

    property var serviceData: null
    property bool showModels: true
    property bool showLaunchButtons: true
    property var formatTimeFn: null
    property var formatDateTimeFn: null

    signal triggerAction(string actionName, string arg)

    readonly property bool isRunning: serviceData !== null && Boolean(serviceData.running)
    readonly property bool isOk: serviceData !== null && Boolean(serviceData.ok)
    readonly property string errMsg: (serviceData && serviceData.error) ? String(serviceData.error) : ""
    readonly property var loadedModels: (serviceData && serviceData.loaded_models) ? serviceData.loaded_models : []
    readonly property var models: (serviceData && serviceData.models) ? serviceData.models : []
    readonly property bool hasGpu: serviceData !== null
        && serviceData.gpu_mem_used_mb !== null && serviceData.gpu_mem_used_mb !== undefined
        && serviceData.gpu_mem_total_mb !== null && serviceData.gpu_mem_total_mb !== undefined
        && Number(serviceData.gpu_mem_total_mb) > 0
    readonly property real gpuPct: hasGpu
        ? Math.max(0, Math.min(100, Number(serviceData.gpu_mem_used_mb) * 100.0 / Number(serviceData.gpu_mem_total_mb)))
        : 0

    function formatSize(bytes) {
        const b = Number(bytes) || 0
        if (b >= 1024 * 1024 * 1024) return (b / (1024 * 1024 * 1024)).toFixed(1) + " GB"
        if (b >= 1024 * 1024) return Math.round(b / (1024 * 1024)) + " MB"
        return b + " B"
    }

    function formatMbToGb(mb) {
        return (Number(mb) / 1024.0).toFixed(1)
    }

    ColumnLayout {
        id: contentCol
        anchors.fill: parent
        anchors.margins: Kirigami.Units.smallSpacing * 2
        spacing: Kirigami.Units.smallSpacing

        // Header: Local + on/off pill + timestamp + Start/Stop + Hermes
        RowLayout {
            Layout.fillWidth: true
            spacing: Kirigami.Units.smallSpacing

            Rectangle {
                width: 8
                height: 8
                radius: 4
                color: isRunning ? Kirigami.Theme.positiveTextColor : Kirigami.Theme.disabledTextColor
            }

            PlasmaComponents3.Label {
                text: "Local (Ollama)"
                font.bold: true
            }

            Rectangle {
                radius: 3
                color: isRunning
                    ? Qt.alpha(Kirigami.Theme.positiveTextColor, 0.18)
                    : Qt.alpha(Kirigami.Theme.disabledTextColor, 0.20)
                implicitWidth: stateLbl.implicitWidth + 8
                implicitHeight: stateLbl.implicitHeight + 2
                PlasmaComponents3.Label {
                    id: stateLbl
                    anchors.centerIn: parent
                    text: isRunning ? "on" : "off"
                    font.pointSize: Kirigami.Theme.smallFont.pointSize
                    color: isRunning ? Kirigami.Theme.positiveTextColor : Kirigami.Theme.disabledTextColor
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
                text: isRunning ? "Stop" : "Start"
                font.pointSize: Kirigami.Theme.smallFont.pointSize
                display: PlasmaComponents3.AbstractButton.TextOnly
                onClicked: localCard.triggerAction(isRunning ? "ollama-stop" : "ollama-start", "")
            }

            PlasmaComponents3.ToolButton {
                visible: localCard.showLaunchButtons
                text: "Hermes"
                font.pointSize: Kirigami.Theme.smallFont.pointSize
                display: PlasmaComponents3.AbstractButton.TextOnly
                onClicked: localCard.triggerAction("launch-hermes-desktop", "")
            }
        }

        // Error if any
        PlasmaComponents3.Label {
            visible: !isOk && errMsg !== ""
            Layout.fillWidth: true
            text: "unavailable: " + errMsg
            font.pointSize: Kirigami.Theme.smallFont.pointSize
            color: Kirigami.Theme.negativeTextColor
        }

        // GPU VRAM usage
        ColumnLayout {
            visible: hasGpu
            Layout.fillWidth: true
            spacing: 2

            RowLayout {
                Layout.fillWidth: true
                PlasmaComponents3.Label {
                    text: "GPU VRAM"
                    font.pointSize: Kirigami.Theme.smallFont.pointSize
                    opacity: 0.75
                }
                Item { Layout.fillWidth: true }
                PlasmaComponents3.Label {
                    text: hasGpu
                        ? (formatMbToGb(serviceData.gpu_mem_used_mb) + " / " + formatMbToGb(serviceData.gpu_mem_total_mb) + " GB (" + Math.round(gpuPct) + "%)")
                        : ""
                    font.pointSize: Kirigami.Theme.smallFont.pointSize
                    font.bold: gpuPct >= 70
                    color: gpuPct >= 90 ? "#ff4a18" : (gpuPct >= 70 ? "#ffb030" : Kirigami.Theme.textColor)
                }
            }
            Rectangle {
                Layout.fillWidth: true
                height: 5
                radius: 2.5
                color: Qt.alpha(Kirigami.Theme.textColor, 0.12)
                Rectangle {
                    height: parent.height
                    width: Math.max(gpuPct > 0 ? 4 : 0, parent.width * (gpuPct / 100.0))
                    radius: 2.5
                    color: gpuPct >= 90 ? "#ff4a18" : (gpuPct >= 70 ? "#ffb030" : Kirigami.Theme.highlightColor)
                }
            }
        }

        // Loaded model(s)
        PlasmaComponents3.Label {
            visible: isRunning
            Layout.fillWidth: true
            wrapMode: Text.WordWrap
            font.pointSize: Kirigami.Theme.smallFont.pointSize
            text: {
                if (loadedModels.length === 0) return "Loaded: none"
                const parts = loadedModels.map(m => {
                    const vram = m.size_vram_mb ? (" (" + localCard.formatMbToGb(m.size_vram_mb) + " GB)") : ""
                    return String(m.name) + vram
                })
                return "Loaded: " + parts.join(", ")
            }
            opacity: loadedModels.length > 0 ? 1.0 : 0.7
        }

        // Installed models list (scrollable)
        PlasmaComponents3.Label {
            visible: isRunning && localCard.showModels
            text: "Installed models (" + models.length + ")"
            font.pointSize: Kirigami.Theme.smallFont.pointSize
            opacity: 0.75
        }

        PlasmaComponents3.ScrollView {
            visible: isRunning && localCard.showModels && models.length > 0
            Layout.fillWidth: true
            Layout.preferredHeight: Math.min(180, models.length * 30 + 4)
            clip: true

            ListView {
                id: modelList
                model: localCard.models
                spacing: 2
                clip: true
                delegate: RowLayout {
                    required property var modelData
                    width: modelList.width - 8
                    height: 28
                    spacing: Kirigami.Units.smallSpacing

                    PlasmaComponents3.Label {
                        Layout.fillWidth: true
                        text: String(modelData.name || "")
                        elide: Text.ElideMiddle
                        font.pointSize: Kirigami.Theme.smallFont.pointSize
                    }
                    PlasmaComponents3.Label {
                        text: localCard.formatSize(modelData.size_bytes)
                        font.pointSize: Kirigami.Theme.smallFont.pointSize
                        opacity: 0.75
                    }
                    PlasmaComponents3.Label {
                        text: (modelData.modified_at && localCard.formatDateTimeFn)
                            ? localCard.formatDateTimeFn(modelData.modified_at)
                            : ""
                        font.pointSize: Kirigami.Theme.smallFont.pointSize
                        opacity: 0.60
                    }
                    PlasmaComponents3.ToolButton {
                        text: "Run"
                        font.pointSize: Kirigami.Theme.smallFont.pointSize
                        display: PlasmaComponents3.AbstractButton.TextOnly
                        onClicked: localCard.triggerAction("ollama-run", String(modelData.name || ""))
                    }
                }
            }
        }
    }
}
