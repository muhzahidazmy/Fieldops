import Quickshell
import Quickshell.Wayland
import QtQuick

// Volume / mic / brightness OSD. Slides up from the bottom centre (down from the top in
// REDACTED, where the bar sits at the bottom), bar fills with the value, hides after 1.4 s.
PanelWindow {
    id: osd
    anchors { bottom: !Theme.barBottom; top: Theme.barBottom }
    margins { bottom: 80; top: 80 }
    implicitWidth: 320
    implicitHeight: 64
    exclusiveZone: 0
    color: "transparent"
    mask: Region {}
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "recon-osd"
    BackgroundEffect.blurRegion: Region { item: box; radius: Theme.radius }

    property string kind: "volume"
    property int value: 0
    property bool muted: false
    property bool shown: false
    property real t: shown ? 1 : 0
    Behavior on t { NumberAnimation { duration: Theme.med; easing.type: Theme.ease } }
    visible: shown || t > 0.001

    function show(k, v, m) { kind = k; value = v; muted = m; shown = true; hide.restart(); }
    Timer { id: hide; interval: 1400; onTriggered: osd.shown = false }

    readonly property string label: kind === "brightness" ? "brt" : kind === "mic" ? "mic" : "vol"
    readonly property string glyph: kind === "brightness" ? "☀" : muted ? "✕" : kind === "mic" ? "◉" : "♪"

    Rectangle {
        id: box
        anchors.fill: parent
        color: Theme.glassPanel
        radius: Theme.radius
        border.width: 1
        border.color: osd.muted ? Theme.danger : Theme.line
        opacity: osd.t
        transform: Translate { y: (1 - osd.t) * (Theme.barBottom ? -14 : 14) }

        Rectangle { width: 14; height: Theme.ring + 1; color: Theme.accent }
        Rectangle { width: Theme.ring + 1; height: 14; color: Theme.accent }

        Txt {
            x: 16; anchors.verticalCenter: parent.verticalCenter
            text: osd.glyph; font.pixelSize: 20
            color: osd.muted ? Theme.danger : Theme.accent
        }
        Txt {
            x: 48; y: 12
            text: (Theme.redacted ? osd.label.toUpperCase() : osd.label) + (osd.muted ? (Theme.redacted ? " · MUTE" : " · mute") : "")
            font.pixelSize: Theme.small; font.letterSpacing: 2
            color: osd.muted ? Theme.danger : Theme.muted
        }
        Txt {
            anchors { right: parent.right; rightMargin: 16 }
            y: 10
            text: osd.value + "%"
            font.bold: true; color: Theme.hi
        }
        Rectangle {
            x: 48; y: 38; width: parent.width - 64; height: 8
            radius: Theme.redacted ? 0 : 2
            color: Theme.panel2
            Rectangle {
                width: parent.width * Math.min(1, osd.value / 100); height: parent.height
                radius: parent.radius
                color: osd.muted ? Theme.dim : osd.value > 100 ? Theme.warn : Theme.accent
                Behavior on width { NumberAnimation { duration: Theme.fast; easing.type: Theme.ease } }
            }
            // 10% ticks
            Repeater {
                model: 9
                delegate: Rectangle { required property int index; x: parent.width * (index + 1) / 10; width: 1; height: parent.height; color: Theme.bg; opacity: 0.6 }
            }
        }
    }
}
