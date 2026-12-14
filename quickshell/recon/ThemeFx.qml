import Quickshell
import Quickshell.Wayland
import QtQuick

// Full-screen theme-switch transition. Click-through overlay.
// Cover → switch the theme while hidden → reveal. Drawn in the *destination* theme:
//   → RECON:    ink curtain with a lime scan line drops top→bottom, then slides off downward.
//   → REDACTED: bone redaction bar with a red rule sweeps left→right, then exits right.
PanelWindow {
    id: fx
    required property var modelData
    screen: modelData
    anchors { top: true; bottom: true; left: true; right: true }
    exclusionMode: ExclusionMode.Ignore
    exclusiveZone: 0
    color: "transparent"
    visible: run.running
    mask: Region {}                    // never takes input
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "recon-themefx"

    property string dest: "recon"
    readonly property bool toRed: dest === "redacted"
    property real a: 0                 // cover progress
    property real b: 0                 // reveal progress
    property real label: 0

    readonly property color curtain: toRed ? "#E8E2D6" : "#0A0C0B"
    readonly property color edge: toRed ? "#E5322D" : "#B8F35A"
    readonly property color ink: toRed ? "#141110" : "#B8F35A"

    Connections {
        target: Ops
        function onThemeRequested(name) { fx.dest = name; fx.a = 0; fx.b = 0; fx.label = 0; run.restart(); }
    }

    SequentialAnimation {
        id: run
        NumberAnimation { target: fx; property: "a"; from: 0; to: 1; duration: 340; easing.type: Easing.InOutCubic }
        ScriptAction { script: if (Ops.theme !== fx.dest) Ops.setTheme(fx.dest) }
        NumberAnimation { target: fx; property: "label"; to: 1; duration: 140; easing.type: Easing.OutCubic }
        PauseAnimation { duration: 220 }   // niri relayout + colour swap happen under the cover
        ParallelAnimation {
            NumberAnimation { target: fx; property: "label"; to: 0; duration: 160 }
            NumberAnimation { target: fx; property: "b"; from: 0; to: 1; duration: 420; easing.type: Easing.InOutCubic }
        }
    }

    // Curtain: spans [b, a] along the sweep axis.
    Rectangle {
        color: fx.curtain
        x: fx.toRed ? fx.b * fx.width : 0
        y: fx.toRed ? 0 : fx.b * fx.height
        width: fx.toRed ? Math.max(0, (fx.a - fx.b) * fx.width) : fx.width
        height: fx.toRed ? fx.height : Math.max(0, (fx.a - fx.b) * fx.height)
    }

    // RECON: faint scanlines on the curtain while it moves.
    Repeater {
        model: fx.toRed ? 0 : Math.ceil(fx.height / 4)
        delegate: Rectangle {
            required property int index
            readonly property real yy: index * 4
            visible: yy >= fx.b * fx.height && yy <= fx.a * fx.height
            y: yy; width: fx.width; height: 1
            color: "#B8F35A"; opacity: 0.05
        }
    }

    // Leading edge: bottom/right while covering, top/left while revealing.
    Rectangle {
        readonly property real pos: fx.b > 0 ? fx.b : fx.a
        visible: pos > 0 && pos < 1
        color: fx.edge
        x: fx.toRed ? pos * fx.width - width / 2 : 0
        y: fx.toRed ? 0 : pos * fx.height - height / 2
        width: fx.toRed ? 4 : fx.width
        height: fx.toRed ? fx.height : 3
    }
    // RECON scan glow trailing the line.
    Rectangle {
        visible: !fx.toRed && fx.a > 0 && fx.a < 1 && fx.b === 0
        width: fx.width; height: 90
        y: fx.a * fx.height - height
        gradient: Gradient {
            GradientStop { position: 0; color: "transparent" }
            GradientStop { position: 1; color: Qt.rgba(0.72, 0.95, 0.35, 0.22) }
        }
    }

    // Theme name while covered.
    Column {
        anchors.centerIn: parent
        opacity: fx.label
        scale: 0.96 + 0.04 * fx.label
        spacing: 10
        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            text: fx.toRed ? "REDACTED" : "RECON"
            font.family: "JetBrains Mono"; font.bold: true
            font.pixelSize: Math.min(fx.width * 0.09, 140)
            font.letterSpacing: fx.toRed ? 8 : -3
            color: fx.ink
        }
        Rectangle {   // REDACTED: a censor bar under the word; RECON: a scan rule
            anchors.horizontalCenter: parent.horizontalCenter
            width: parent.width * fx.label; height: fx.toRed ? 14 : 2
            color: fx.toRed ? "#141110" : "#B8F35A"
        }
        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            text: fx.toRed ? "EYES ONLY · DO NOT DISTRIBUTE" : "FIELD OPS · SWITCHING PROFILE"
            font.family: "JetBrains Mono"; font.pixelSize: 13; font.letterSpacing: 4
            color: fx.toRed ? "#5A4F47" : "#74827A"
        }
    }
}
