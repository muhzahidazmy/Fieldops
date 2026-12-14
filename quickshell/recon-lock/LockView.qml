import Quickshell
import QtQuick

// RECON / REDACTED lock view.
//   idle      "SESSION SEALED" · clock · op/target/user · password shown as blocks
//   verifying scanning bar under the field
//   rejected  field shakes, red rule, "AKSES DITOLAK"
//   granted   "ACCESS GRANTED", the clock decrypts, then everything fades
Item {
    id: v
    required property var st
    property bool primary: true

    readonly property bool red: LockTheme.redacted
    property real fade: 1

    SystemClock { id: clock; precision: SystemClock.Seconds }

    // Background grid fading toward the centre, like the RECON wallpaper.
    Canvas {
        anchors.fill: parent
        property color line: LockTheme.line
        onLineChanged: requestPaint()
        onPaint: {
            const ctx = getContext("2d"), w = width, h = height, s = 48;
            ctx.reset();
            const cx = w / 2, cy = h / 2, r = Math.max(w, h) * 0.6;
            for (let x = 0; x <= w; x += s) for (let y = 0; y <= h; y += s) {
                const a = Math.max(0, 0.45 - Math.hypot(x - cx, y - cy) / r * 0.5);
                if (a <= 0.02) continue;
                ctx.fillStyle = Qt.rgba(line.r, line.g, line.b, a);
                ctx.fillRect(x, y, 1, s); ctx.fillRect(x, y, s, 1);
            }
        }
    }

    // Watermark
    Text {
        anchors { right: parent.right; bottom: parent.bottom; rightMargin: parent.width * 0.04; bottomMargin: parent.height * 0.06 }
        text: v.red ? "REDACTED" : "RECON"
        font.family: LockTheme.font; font.bold: true
        font.pixelSize: Math.min(parent.width * 0.1, 160); font.letterSpacing: v.red ? 6 : -4
        color: LockTheme.panel2
        opacity: v.fade
    }

    Column {
        id: centre
        anchors.centerIn: parent
        spacing: 14
        opacity: v.fade
        scale: 1 + (1 - v.fade) * 0.03

        // Status line / stamp
        Item {
            anchors.horizontalCenter: parent.horizontalCenter
            width: Math.max(stamp.width, 10); height: 34
            Rectangle {
                id: stamp
                anchors.centerIn: parent
                width: stampTxt.implicitWidth + 28; height: 30
                color: "transparent"
                border.width: v.red ? 3 : 0
                border.color: LockTheme.accent
                rotation: v.red ? -5 : 0
                Text {
                    id: stampTxt
                    anchors.centerIn: parent
                    text: v.st.granted ? (v.red ? "DECLASSIFIED" : "ACCESS GRANTED")
                         : v.st.busy ? (v.red ? "VERIFYING" : "VERIFYING…")
                         : (v.red ? "EYES ONLY" : "SESSION SEALED")
                    font.family: LockTheme.font; font.bold: true
                    font.pixelSize: v.red ? 15 : 13; font.letterSpacing: 4
                    color: v.st.granted ? LockTheme.ok : LockTheme.accent
                }
            }
        }

        // Clock: scrambles ("decrypts") on success.
        Text {
            id: clockTxt
            anchors.horizontalCenter: parent.horizontalCenter
            property string real: Qt.formatDateTime(clock.date, "HH:mm")
            property string shown: real
            onRealChanged: if (!scr.running) shown = real
            text: shown
            font.family: LockTheme.font; font.bold: true
            font.pixelSize: Math.min(v.width * 0.11, 150); font.letterSpacing: -4
            color: LockTheme.hi
            Timer {
                id: scr
                property int n: 0
                interval: 40; repeat: true
                onTriggered: {
                    const glyphs = "0123456789#@%&$*";
                    n++;
                    let s = "";
                    for (let i = 0; i < clockTxt.real.length; i++) {
                        const c = clockTxt.real[i];
                        s += (c === ":" || i < n / 2) ? c : glyphs[Math.floor(Math.random() * glyphs.length)];
                    }
                    clockTxt.shown = s;
                    if (n > clockTxt.real.length * 2 + 2) { stop(); clockTxt.shown = clockTxt.real; }
                }
            }
        }
        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            text: Qt.locale("id_ID").toString(clock.date, "dddd, d MMMM yyyy").toUpperCase()
            font.family: LockTheme.font; font.pixelSize: 13; font.letterSpacing: 3
            color: LockTheme.muted
        }

        // Engagement context
        Row {
            anchors.horizontalCenter: parent.horizontalCenter
            spacing: 14
            topPadding: 6
            Text { text: "user " + v.st.user; font.family: LockTheme.font; font.pixelSize: 13; color: LockTheme.muted }
            Text { visible: LockTheme.op !== ""; text: "op " + LockTheme.op; font.family: LockTheme.font; font.pixelSize: 13; color: LockTheme.fg }
            Text { visible: LockTheme.target !== ""; text: "tgt " + LockTheme.target; font.family: LockTheme.font; font.pixelSize: 13; font.bold: true; color: LockTheme.danger }
        }

        // Password field (primary screen only)
        Item {
            visible: v.primary
            anchors.horizontalCenter: parent.horizontalCenter
            width: 360; height: 92

            Rectangle {
                id: field
                width: parent.width; height: 46
                radius: LockTheme.radius
                color: LockTheme.a(LockTheme.panel, 0.9)
                border.width: 1
                border.color: v.st.err && !v.st.busy ? LockTheme.danger : input.activeFocus ? LockTheme.accent : LockTheme.line
                Behavior on border.color { ColorAnimation { duration: 140 } }
                clip: true
                property real shake: 0
                transform: Translate { x: field.shake }

                Text {
                    x: 14; anchors.verticalCenter: parent.verticalCenter
                    text: v.red ? "§" : "❯"
                    font.family: LockTheme.font; font.bold: true; font.pixelSize: 16
                    color: LockTheme.accent
                }
                // Blocks instead of dots, one per character.
                Row {
                    x: 40; anchors.verticalCenter: parent.verticalCenter
                    spacing: 4
                    // Fixed pool of blocks: typing only shows/hides them, so existing blocks never
                    // get rebuilt (rebuilding replayed every pop at once and made the row flicker).
                    Repeater {
                        model: 28
                        delegate: Rectangle {
                            id: blk
                            required property int index
                            readonly property bool on: index < input.text.length
                            visible: on
                            width: 8; height: 16
                            color: LockTheme.accent
                            onOnChanged: if (on) { scale = 0.4; pop.restart(); }
                            NumberAnimation { id: pop; target: blk; property: "scale"; to: 1; duration: 110; easing.type: Easing.OutCubic }
                        }
                    }
                    Rectangle {   // caret
                        width: 2; height: 18; color: LockTheme.fg
                        visible: input.activeFocus && !v.st.busy
                        SequentialAnimation on opacity {
                            loops: Animation.Infinite
                            NumberAnimation { to: 0; duration: 500 }
                            NumberAnimation { to: 1; duration: 500 }
                        }
                    }
                }
                Text {
                    visible: input.text.length === 0 && !v.st.busy
                    x: 40; anchors.verticalCenter: parent.verticalCenter
                    text: "password"
                    font.family: LockTheme.font; font.pixelSize: 14
                    color: LockTheme.dim
                }
                // Verifying scan
                Rectangle {
                    visible: v.st.busy
                    anchors.bottom: parent.bottom
                    width: parent.width * 0.3; height: 2
                    color: LockTheme.accent
                    SequentialAnimation on x {
                        running: v.st.busy; loops: Animation.Infinite
                        NumberAnimation { from: -field.width * 0.3; to: field.width; duration: 700; easing.type: Easing.InOutCubic }
                    }
                }

                TextInput {
                    id: input
                    anchors.fill: parent
                    opacity: 0            // invisible; drawn as blocks above
                    focus: v.primary
                    echoMode: TextInput.Password
                    selectByMouse: false
                    enabled: !v.st.busy && !v.st.granted
                    inputMethodHints: Qt.ImhSensitiveData | Qt.ImhNoPredictiveText | Qt.ImhNoAutoUppercase
                    Accessible.role: Accessible.EditableText
                    Accessible.name: "Password"
                    onTextChanged: { v.st.pass = text; if (text) v.st.err = ""; }
                    Keys.onReturnPressed: v.st.tryUnlock()
                    Keys.onEnterPressed: v.st.tryUnlock()
                    Keys.onEscapePressed: text = ""
                    Component.onCompleted: if (v.primary) forceActiveFocus()
                }
                MouseArea { anchors.fill: parent; onClicked: input.forceActiveFocus() }
            }

            Text {
                anchors { top: field.bottom; topMargin: 12; horizontalCenter: parent.horizontalCenter }
                text: v.st.err ? v.st.err.toUpperCase() + (v.st.fails > 1 ? "  ·  " + v.st.fails + "×" : "")
                     : v.st.busy ? "memeriksa kredensial…" : "enter untuk membuka · esc hapus"
                font.family: LockTheme.font; font.pixelSize: 12; font.letterSpacing: v.st.err ? 2 : 0
                color: v.st.err ? LockTheme.danger : LockTheme.dim
            }
        }
    }

    // Preview-only typing test: RECON_LOCK_PREVIEW=1 RECON_LOCK_TYPETEST=1 types a char every 150 ms.
    Timer {
        running: v.primary && Quickshell.env("RECON_LOCK_PREVIEW") === "1" && Quickshell.env("RECON_LOCK_TYPETEST") === "1"
        interval: 150; repeat: true
        onTriggered: if (input.text.length < 14) input.insert(input.text.length, "x")
    }

    // Rejected: shake + clear.
    Connections {
        target: v.st
        function onRejected() { input.text = ""; shakeAnim.restart(); }
        function onGrantedChanged() { if (v.st.granted) { scr.n = 0; scr.start(); grantAnim.start(); } }
    }
    SequentialAnimation {
        id: shakeAnim
        NumberAnimation { target: field; property: "shake"; to: -12; duration: 50 }
        NumberAnimation { target: field; property: "shake"; to: 10; duration: 70 }
        NumberAnimation { target: field; property: "shake"; to: -6; duration: 60 }
        NumberAnimation { target: field; property: "shake"; to: 0; duration: 60 }
    }
    SequentialAnimation {
        id: grantAnim
        PauseAnimation { duration: 380 }
        NumberAnimation { target: v; property: "fade"; to: 0; duration: 240; easing.type: Easing.InCubic }
    }
}
