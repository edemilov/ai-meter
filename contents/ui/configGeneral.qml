// SPDX-License-Identifier: GPL-2.0-or-later
// SPDX-FileCopyrightText: 2026 Emil Emilov
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import org.kde.kcmutils as KCM

KCM.SimpleKCM {
    id: cfgRoot

    // One width for all number boxes, so the units after them line up
    readonly property real spinWidth: Math.max(refreshSpin.implicitWidth, glowSpin.implicitWidth, fireSpin.implicitWidth)

    property alias cfg_panelShowClaude: panelClaudeCb.checked
    property alias cfg_panelShowCodex: panelCodexCb.checked
    property alias cfg_panelShowAgy: panelAgyCb.checked
    property alias cfg_panelShowDeepseek: panelDeepseekCb.checked

    property alias cfg_popupShowClaude: popupClaudeCb.checked
    property alias cfg_popupShowCodex: popupCodexCb.checked
    property alias cfg_popupShowAgy: popupAgyCb.checked
    property alias cfg_popupShowDeepseek: popupDeepseekCb.checked
    property alias cfg_popupShowLocal: popupLocalCb.checked
    property alias cfg_popupShowModels: popupModelsCb.checked
    property alias cfg_popupShowLaunchButtons: popupLaunchCb.checked

    property alias cfg_refreshMinutes: refreshSpin.value
    property alias cfg_glowThreshold: glowSpin.value
    property alias cfg_fireThreshold: fireSpin.value
    property alias cfg_enableFireEffects: fireFxCb.checked
    property alias cfg_useFireFlames: fireFlamesCb.checked

    Kirigami.FormLayout {
        Layout.fillWidth: true

        Kirigami.Separator {
            Kirigami.FormData.isSection: true
            Kirigami.FormData.label: "Panel Bar"
        }

        CheckBox {
            id: panelClaudeCb
            Kirigami.FormData.label: "Show in panel:"
            text: "Claude meter (C)"
        }
        CheckBox {
            id: panelCodexCb
            text: "Codex meter (X)"
        }
        CheckBox {
            id: panelAgyCb
            text: "agy / Antigravity meter (A)"
        }
        CheckBox {
            id: panelDeepseekCb
            text: "DeepSeek balance ($)"
        }

        Kirigami.Separator {
            Kirigami.FormData.isSection: true
            Kirigami.FormData.label: "Popup Window"
        }

        CheckBox {
            id: popupClaudeCb
            Kirigami.FormData.label: "Show rows:"
            text: "Claude"
        }
        CheckBox {
            id: popupCodexCb
            text: "Codex"
        }
        CheckBox {
            id: popupAgyCb
            text: "agy (Antigravity)"
        }
        CheckBox {
            id: popupDeepseekCb
            text: "DeepSeek"
        }
        CheckBox {
            id: popupLocalCb
            text: "Local Ollama & GPU VRAM"
        }
        CheckBox {
            id: popupModelsCb
            // Sub-option of the Ollama row
            leftPadding: Kirigami.Units.gridUnit
            enabled: popupLocalCb.checked
            text: "Installed Ollama models list"
        }
        CheckBox {
            id: popupLaunchCb
            text: "CLI & app launch buttons"
        }

        Kirigami.Separator {
            Kirigami.FormData.isSection: true
            Kirigami.FormData.label: "Hot Meter & Refresh"
        }

        RowLayout {
            Kirigami.FormData.label: "Refresh every:"
            SpinBox {
                id: refreshSpin
                Layout.preferredWidth: cfgRoot.spinWidth
                from: 1
                to: 60
            }
            Label { text: "minutes" }
        }

        RowLayout {
            Kirigami.FormData.label: "Glow starts at:"
            SpinBox {
                id: glowSpin
                Layout.preferredWidth: cfgRoot.spinWidth
                from: 10
                to: 95
            }
            Label { text: "%" }
        }

        RowLayout {
            Kirigami.FormData.label: "Fire starts at:"
            SpinBox {
                id: fireSpin
                Layout.preferredWidth: cfgRoot.spinWidth
                from: 20
                to: 100
            }
            Label { text: "%" }
        }

        CheckBox {
            id: fireFxCb
            Kirigami.FormData.label: "Effects:"
            text: "Enable glow & red pulse animations"
        }

        CheckBox {
            id: fireFlamesCb
            leftPadding: Kirigami.Units.gridUnit
            enabled: fireFxCb.checked
            text: "Use flame particles at alert threshold (higher GPU/RAM)"
        }
    }
}
