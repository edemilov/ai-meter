// SPDX-License-Identifier: GPL-2.0-or-later
// SPDX-FileCopyrightText: 2026 Emil Emilov
/*
    Compact Hot Meter ring for one cloud quota service in the Plasma panel.
      calm (< 70%):   ring + number, nothing animates
      glow (70..89%): soft amber halo + slow 12 fps pulse
      alert (>= 90%): crimson pulse waves (20 fps, RedPulse.qml; optional Fire.qml)
      no data:        grey dash "–"
*/
import QtQuick
import QtQuick.Shapes
import QtQuick.Window
import org.kde.kirigami as Kirigami

Item {
    id: meter

    property real value: 0          // 0..100
    property bool hasData: false
    property bool stale: false
    property string shortLabel: ""  // e.g. "C", "X", "A"
    property color baseColor: Kirigami.Theme.highlightColor
    property int glowAt: 70
    property int fireAt: 90
    property bool enableEffects: true
    property bool useFireFlames: false

    readonly property int level: (!hasData || !enableEffects) ? 0 : (value >= fireAt ? 2 : (value >= glowAt ? 1 : 0))
    readonly property real heat: !hasData ? 0 : Math.max(0, Math.min(1, (value - glowAt) / Math.max(1, fireAt - glowAt)))
    readonly property bool shown: visible && Window.window !== null && Window.window.visible
    readonly property bool animate: shown && level > 0

    readonly property real side: Math.min(width, height)
    readonly property real ringD: Math.round(side * 0.80)
    readonly property real stroke: Math.max(2, Math.round(side * 0.09))

    readonly property color amber: "#ffb030"
    readonly property color fireRed: "#ff2a1a"
    function mix(a, b, t) {
        return Qt.rgba(a.r + (b.r - a.r) * t, a.g + (b.g - a.g) * t, a.b + (b.b - a.b) * t, a.a + (b.a - a.a) * t)
    }

    property real stateEase: level
    Behavior on stateEase { NumberAnimation { duration: 500; easing.type: Easing.InOutQuad } }
    property real heatEase: level > 0 ? heat : 0
    Behavior on heatEase { NumberAnimation { duration: 400; easing.type: Easing.OutQuad } }

    readonly property color accent: !hasData
        ? Qt.alpha(Kirigami.Theme.disabledTextColor, 0.5)
        : (stateEase <= 1
            ? mix(baseColor, amber, Math.min(1, stateEase) * (0.35 + 0.65 * heatEase))
            : mix(amber, fireRed, stateEase - 1))
    readonly property color haloColor: stateEase <= 1 ? amber : mix(amber, fireRed, stateEase - 1)
    readonly property real glowStrength: Math.min(1, stateEase) * (0.45 + 0.55 * Math.max(heatEase, stateEase - 1))

    property real pulse: 1.0
    property real phase: 0.0
    Timer {
        running: meter.animate
        repeat: true
        interval: meter.level === 2 ? 50 : 83
        readonly property real period: meter.level === 2 ? 950 : 2600
        onTriggered: {
            meter.phase = (meter.phase + interval / period) % 1
            meter.pulse = 0.775 + 0.225 * Math.cos(meter.phase * 2 * Math.PI)
        }
        onRunningChanged: if (!running) { meter.pulse = 1.0; meter.phase = 0.0 }
    }

    // Radial halo (only visible in glow / fire)
    Shape {
        id: halo
        anchors.centerIn: parent
        width: meter.side
        height: meter.side
        visible: meter.stateEase > 0.01
        opacity: meter.glowStrength * (0.55 + 0.45 * meter.pulse)
        preferredRendererType: Shape.CurveRenderer
        ShapePath {
            strokeWidth: -1
            fillGradient: RadialGradient {
                centerX: halo.width / 2; centerY: halo.height / 2
                focalX: centerX; focalY: centerY
                centerRadius: halo.width / 2
                focalRadius: 0
                GradientStop { position: 0.0;  color: Qt.alpha(meter.haloColor, 0.0) }
                GradientStop { position: 0.55; color: Qt.alpha(meter.haloColor, 0.25) }
                GradientStop { position: 0.78; color: Qt.alpha(meter.haloColor, 0.95) }
                GradientStop { position: 1.0;  color: Qt.alpha(meter.haloColor, 0.0) }
            }
            PathAngleArc {
                centerX: halo.width / 2; centerY: halo.height / 2
                radiusX: halo.width / 2; radiusY: halo.height / 2
                startAngle: 0; sweepAngle: 360
            }
        }
    }

    // Ring track + value arc
    Shape {
        id: ring
        anchors.centerIn: parent
        width: meter.ringD
        height: meter.ringD
        opacity: meter.stale ? 0.65 : 1.0
        preferredRendererType: Shape.CurveRenderer
        readonly property real r: (width - meter.stroke) / 2

        ShapePath {
            strokeWidth: meter.stroke
            strokeColor: Qt.alpha(Kirigami.Theme.textColor, 0.15)
            fillColor: meter.level === 2
                ? Qt.rgba(0.18, 0.04, 0.02, 0.85)
                : Qt.alpha(Kirigami.Theme.backgroundColor, 0.55)
            PathAngleArc {
                centerX: ring.width / 2; centerY: ring.height / 2
                radiusX: ring.r; radiusY: ring.r
                startAngle: 0; sweepAngle: 360
            }
        }
        ShapePath {
            strokeWidth: meter.hasData ? meter.stroke : 0
            strokeColor: meter.accent
            fillColor: "transparent"
            capStyle: ShapePath.RoundCap
            PathAngleArc {
                centerX: ring.width / 2; centerY: ring.height / 2
                radiusX: ring.r; radiusY: ring.r
                startAngle: -90
                sweepAngle: meter.hasData ? Math.max(1.5, Math.min(100, meter.value)) * 3.6 : 0
            }
        }
    }

    // Alert effect (loaded ONLY while >= fireAt and visible):
    // lightweight RedPulse.qml by default (0 particles, 0 165 Hz redraws);
    // Fire.qml particles only when opted in via useFireFlames.
    Loader {
        id: fireLoader
        anchors.fill: parent
        active: meter.level === 2 && meter.shown
        source: Qt.resolvedUrl(meter.useFireFlames ? "Fire.qml" : "RedPulse.qml")
        opacity: Math.max(0, meter.stateEase - 1)
        onLoaded: {
            item.emitRect = Qt.binding(() => Qt.rect((meter.width - meter.ringD) / 2, (meter.height - meter.ringD) / 2, meter.ringD, meter.ringD))
            item.outline = true
            if (meter.useFireFlames) {
                item.flameRate = 1.0
                item.emberRate = 1.0
            } else {
                item.phase = Qt.binding(() => meter.phase)
                item.pulse = Qt.binding(() => meter.pulse)
            }
        }
    }

    // Center value (or grey dash when no data)
    Text {
        anchors.centerIn: parent
        width: meter.ringD - meter.stroke * 2
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
        text: meter.hasData ? String(Math.round(meter.value)) : "–"
        color: !meter.hasData
            ? Kirigami.Theme.disabledTextColor
            : (meter.level === 2 ? "white" : Kirigami.Theme.textColor)
        font.family: Kirigami.Theme.defaultFont.family
        font.pixelSize: Math.max(8, Math.round(meter.ringD * 0.42))
        font.bold: meter.level > 0
        fontSizeMode: Text.HorizontalFit
        minimumPixelSize: 6
        style: meter.level > 0 ? Text.Outline : Text.Normal
        styleColor: Qt.rgba(0, 0, 0, 0.85)
    }

    // Tiny corner tag so Claude / Codex / agy are distinguishable in the panel
    Rectangle {
        visible: meter.shortLabel !== ""
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        width: Math.max(10, Math.round(meter.side * 0.30))
        height: width
        radius: width / 2
        color: meter.hasData ? meter.baseColor : Qt.alpha(Kirigami.Theme.disabledTextColor, 0.6)
        border.width: 1
        border.color: Qt.alpha(Kirigami.Theme.backgroundColor, 0.9)

        Text {
            anchors.centerIn: parent
            text: meter.shortLabel
            color: "white"
            font.pixelSize: Math.max(6, Math.round(parent.height * 0.68))
            font.bold: true
        }
    }
}
