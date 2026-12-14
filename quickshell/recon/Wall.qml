import Quickshell
import Quickshell.Wayland
import QtQuick

// Procedural wallpaper: ink field, fading grid, a crosshair, and the theme name as a watermark.
// Gives the blurred glass something to blur.
PanelWindow {
    id: wall
    required property var modelData
    screen: modelData
    anchors { top: true; bottom: true; left: true; right: true }
    exclusionMode: ExclusionMode.Ignore
    color: Theme.bg
    WlrLayershell.layer: WlrLayer.Background
    WlrLayershell.namespace: "recon-wall"

    Canvas {
        id: grid
        anchors.fill: parent
        property color line: Theme.line
        property color accent: Theme.accent
        onLineChanged: requestPaint()
        onAccentChanged: requestPaint()
        onPaint: {
            const ctx = getContext("2d"), w = width, h = height, s = 48;
            ctx.reset();
            const cx = w * 0.68, cy = h * 0.6, r = Math.max(w, h) * 0.62;
            for (let x = 0; x <= w; x += s) for (let y = 0; y <= h; y += s) {
                const d = Math.hypot(x - cx, y - cy) / r;
                const a = Math.max(0, 0.55 - d * 0.6);
                if (a <= 0.02) continue;
                ctx.fillStyle = Qt.rgba(line.r, line.g, line.b, a);
                ctx.fillRect(x, y, 1, s); ctx.fillRect(x, y, s, 1);
            }
            // crosshair on the focus point
            ctx.strokeStyle = Qt.rgba(accent.r, accent.g, accent.b, 0.55);
            ctx.lineWidth = 1;
            ctx.beginPath();
            ctx.moveTo(cx - 40, cy + 0.5); ctx.lineTo(cx - 10, cy + 0.5);
            ctx.moveTo(cx + 10, cy + 0.5); ctx.lineTo(cx + 40, cy + 0.5);
            ctx.moveTo(cx + 0.5, cy - 40); ctx.lineTo(cx + 0.5, cy - 10);
            ctx.moveTo(cx + 0.5, cy + 10); ctx.lineTo(cx + 0.5, cy + 40);
            ctx.stroke();
            ctx.strokeRect(Math.round(cx) - 3.5, Math.round(cy) - 3.5, 8, 8);
        }
    }

    // Target lock-on: brackets fly in and snap onto the crosshair when a target is set.
    Item {
        id: lock
        readonly property real cx: wall.width * 0.68
        readonly property real cy: wall.height * 0.6
        property real spread: Ops.target ? 18 : 120     // bracket half-size
        property real spin: 0
        property real ring: 0
        property bool acquiring: false
        readonly property color tone: Ops.target ? Theme.danger : Theme.dim

        Connections {
            target: Ops
            function onTargetEvent(ip) { if (ip) lockOn.restart(); else release.restart(); }
        }
        SequentialAnimation {
            id: lockOn
            ScriptAction { script: { lock.acquiring = true; brackets.opacity = 0; } }
            ParallelAnimation {
                NumberAnimation { target: lock; property: "spread"; from: 140; to: 18; duration: Theme.motion ? 520 : 0; easing.type: Easing.OutCubic }
                NumberAnimation { target: lock; property: "spin"; from: 45; to: 0; duration: Theme.motion ? 520 : 0; easing.type: Easing.OutCubic }
                NumberAnimation { target: brackets; property: "opacity"; from: 0; to: 1; duration: Theme.motion ? 200 : 0 }
            }
            ScriptAction { script: { lock.acquiring = false; lockStatus.opacity = 1; } }
            NumberAnimation { target: lock; property: "ring"; from: 0; to: 1; duration: Theme.motion ? 700 : 0; easing.type: Easing.OutCubic }
        }
        SequentialAnimation {
            id: release
            ParallelAnimation {
                NumberAnimation { target: lock; property: "spread"; to: 120; duration: Theme.motion ? 380 : 0; easing.type: Easing.InCubic }
                NumberAnimation { target: brackets; property: "opacity"; to: 0.35; duration: Theme.motion ? 380 : 0 }
            }
        }

        // Four corner brackets.
        Item {
            id: brackets
            x: lock.cx; y: lock.cy
            opacity: Ops.target ? 1 : 0.35
            rotation: lock.spin
            Repeater {
                model: 4
                delegate: Item {
                    required property int index
                    readonly property int sx: index % 2 === 0 ? -1 : 1
                    readonly property int sy: index < 2 ? -1 : 1
                    x: sx * lock.spread; y: sy * lock.spread
                    Rectangle { x: sx < 0 ? 0 : -10; y: sy < 0 ? 0 : -1; width: 10; height: 2; color: lock.tone }
                    Rectangle { x: sx < 0 ? 0 : -1; y: sy < 0 ? 0 : -10; width: 2; height: 10; color: lock.tone }
                }
            }
        }
        // Lock ring pulse.
        Rectangle {
            visible: lock.ring > 0 && lock.ring < 1
            width: 36 + lock.ring * 160; height: width; radius: width / 2
            x: lock.cx - width / 2; y: lock.cy - height / 2
            color: "transparent"
            border.width: 1; border.color: Theme.danger
            opacity: 1 - lock.ring
        }

        // Readout.
        Column {
            x: lock.cx + 52; y: lock.cy - 18
            spacing: 2
            Txt {
                id: lockStatus
                text: lock.acquiring ? "ACQUIRING…" : Ops.target ? "LOCKED" : "STANDBY"
                color: Ops.target && !lock.acquiring ? Theme.danger : Theme.dim
                font.pixelSize: Theme.small; font.letterSpacing: 3; font.bold: Ops.target !== ""
                SequentialAnimation on opacity {
                    running: lock.acquiring && Theme.motion; loops: Animation.Infinite
                    NumberAnimation { to: 0.3; duration: 120 }
                    NumberAnimation { to: 1; duration: 120 }
                }
            }
            TypeText {
                full: Ops.target ? "TGT " + Ops.target : "NO TARGET"
                color: Ops.target ? Theme.a(Theme.danger, 0.9) : Theme.dim
                font.pixelSize: Theme.small; font.letterSpacing: 2
            }
        }
    }

    Column {
        anchors { right: parent.right; bottom: parent.bottom; rightMargin: parent.width * 0.04; bottomMargin: parent.height * 0.09 }
        Text {
            anchors.right: parent.right
            text: Theme.name
            font.family: Theme.font; font.bold: true
            font.pixelSize: Math.min(wall.width * 0.11, 180)
            font.letterSpacing: Theme.redacted ? 6 : -4
            color: Theme.panel2
        }
        Txt {
            anchors.right: parent.right
            text: (Theme.redacted ? "EYES ONLY · " : "FIELD OPS · ") + "NIRI" + (Ops.op ? " · OP " + Ops.op.toUpperCase() : "")
            color: Theme.dim; font.letterSpacing: 4
        }
    }
}
