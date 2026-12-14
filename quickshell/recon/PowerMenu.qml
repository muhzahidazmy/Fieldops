import Quickshell
import Quickshell.Wayland
import QtQuick

// Power menu (Super+X). Six tiles; the destructive three need a second press within 3 s
// (first press arms the tile and starts a red countdown; the "abort sequence").
// ←/→/↑/↓ or 1–6 select · Enter runs/arms · Esc closes.
PanelWindow {
    id: pm
    anchors { top: true; bottom: true; left: true; right: true }
    exclusionMode: ExclusionMode.Ignore
    exclusiveZone: 0
    color: Theme.a(Theme.bg, 0.45 * t)
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "recon-power"
    WlrLayershell.keyboardFocus: open ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    BackgroundEffect.blurRegion: Region { item: panel; radius: Theme.radius }

    property bool open: false
    property int sel: 0
    property int armed: -1
    property real t: open ? 1 : 0
    Behavior on t { NumberAnimation { duration: Theme.med; easing.type: Theme.ease } }
    visible: open || t > 0.001

    readonly property string sh: Quickshell.shellDir + "/scripts"
    readonly property var actions: [
        { key: "lock",     label: "Kunci",        sub: "kunci sesi",          glyph: "▣", danger: false, cmd: ["sh", sh + "/lock.sh"] },
        { key: "reload",   label: "Muat ulang",   sub: "restart shell",       glyph: "↻", danger: false, cmd: ["systemctl", "--user", "restart", "recon-shell.service"] },
        { key: "sleep",    label: "Tidur",        sub: "suspend (terkunci)",  glyph: "◐", danger: false, cmd: ["systemctl", "suspend"] },
        { key: "logout",   label: "Keluar",       sub: "tutup sesi niri",     glyph: "⇥", danger: true,  cmd: ["niri", "msg", "action", "quit", "--skip-confirmation"] },
        { key: "reboot",   label: "Mulai ulang",  sub: "reboot",              glyph: "⟲", danger: true,  cmd: ["systemctl", "reboot"] },
        { key: "poweroff", label: "Matikan",      sub: "poweroff",            glyph: "⏻", danger: true,  cmd: ["systemctl", "poweroff"] }
    ]

    function toggle() { if (open) close(); else { sel = 0; armed = -1; open = true; panel.forceActiveFocus(); grid.enter(); } }
    function close() { open = false; armed = -1; disarm.stop(); }
    function activate(i) {
        const a = actions[i]; if (!a) return;
        if (a.danger && armed !== i) { armed = i; disarm.restart(); return; }
        close();
        // Detached: survives the shell restart/logout it may trigger.
        Quickshell.execDetached(a.cmd);
    }
    Timer { id: disarm; interval: 3000; onTriggered: pm.armed = -1 }

    MouseArea { anchors.fill: parent; onClicked: pm.close() }

    Rectangle {
        id: panel
        focus: true
        width: grid.width + 32
        height: head.height + grid.height + foot.height + 40
        anchors.centerIn: parent
        color: Theme.glassPanel
        radius: Theme.radius
        border.width: 1
        border.color: pm.armed >= 0 ? Theme.danger : Theme.line
        Behavior on border.color { ColorAnimation { duration: Theme.fast } }
        opacity: pm.t
        scale: 0.96 + 0.04 * pm.t
        MouseArea { anchors.fill: parent }

        Keys.onPressed: e => {
            const cols = 3, n = pm.actions.length;
            if (e.key === Qt.Key_Escape) { if (pm.armed >= 0) pm.armed = -1; else pm.close(); }
            else if (e.key === Qt.Key_Right || e.key === Qt.Key_L || e.key === Qt.Key_Tab) pm.sel = (pm.sel + 1) % n;
            else if (e.key === Qt.Key_Left || e.key === Qt.Key_H || e.key === Qt.Key_Backtab) pm.sel = (pm.sel - 1 + n) % n;
            else if (e.key === Qt.Key_Down || e.key === Qt.Key_J) pm.sel = (pm.sel + cols) % n;
            else if (e.key === Qt.Key_Up || e.key === Qt.Key_K) pm.sel = (pm.sel - cols + n) % n;
            else if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter || e.key === Qt.Key_Space) pm.activate(pm.sel);
            else if (e.key >= Qt.Key_1 && e.key <= Qt.Key_6) { pm.sel = e.key - Qt.Key_1; pm.activate(pm.sel); }
            else return;
            if (pm.armed >= 0 && pm.armed !== pm.sel) pm.armed = -1;
            e.accepted = true;
        }

        Rectangle { width: 16; height: Theme.ring + 1; color: Theme.accent }
        Rectangle { width: Theme.ring + 1; height: 16; color: Theme.accent }

        Item {
            id: head
            x: 16; y: 14; width: parent.width - 32; height: 22
            Txt { text: Theme.redacted ? "§ DAYA" : "POWER"; font.bold: true; font.letterSpacing: 2; color: Theme.hi; anchors.verticalCenter: parent.verticalCenter }
            Txt {
                anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter
                text: Ops.op ? "op " + Ops.op + (Ops.target ? " · tgt " + Ops.target : "") : Qt.formatDateTime(Ops.now, "HH:mm")
                color: Theme.muted; font.pixelSize: Theme.small
            }
        }

        Grid {
            id: grid
            x: 16; y: head.y + head.height + 12
            columns: 3; spacing: 10
            function enter() { for (let i = 0; i < rep.count; i++) { const it = rep.itemAt(i); if (it) it.enter(); } }
            Repeater {
                id: rep
                model: pm.actions
                delegate: Rectangle {
                    id: tile
                    required property var modelData
                    required property int index
                    readonly property bool on: index === pm.sel
                    readonly property bool isArmed: index === pm.armed
                    width: 150; height: 112
                    radius: Theme.radius
                    clip: true
                    color: isArmed ? Theme.a(Theme.danger, 0.18) : on ? Theme.panel2 : Theme.bg
                    border.width: on || isArmed ? Theme.ring + 1 : 1
                    border.color: isArmed ? Theme.danger : on ? Theme.accent : Theme.line
                    scale: ma.pressed ? Theme.press : 1
                    Behavior on color { ColorAnimation { duration: Theme.fast } }
                    Behavior on border.color { ColorAnimation { duration: Theme.fast } }
                    Behavior on scale { NumberAnimation { duration: Theme.fast; easing.type: Theme.ease } }

                    property real dy: 0
                    transform: Translate { y: tile.dy + (tile.on && Theme.motion ? -2 : 0) }
                    function enter() { if (!Theme.motion) return; opacity = 0; dy = 10; ent.restart(); }
                    SequentialAnimation {
                        id: ent
                        PauseAnimation { duration: tile.index * 30 }
                        ParallelAnimation {
                            NumberAnimation { target: tile; property: "opacity"; to: 1; duration: Theme.slow; easing.type: Theme.ease }
                            NumberAnimation { target: tile; property: "dy"; to: 0; duration: Theme.slow; easing.type: Theme.ease }
                        }
                    }

                    Txt {
                        x: 14; y: 12
                        text: "0" + (tile.index + 1)
                        font.pixelSize: Theme.small
                        color: tile.isArmed ? Theme.danger : tile.on ? Theme.accent : Theme.dim
                    }
                    Txt {
                        anchors.horizontalCenter: parent.horizontalCenter; y: 22
                        text: tile.modelData.glyph
                        font.pixelSize: 30
                        color: tile.isArmed ? Theme.danger : tile.modelData.danger ? (tile.on ? Theme.danger : Theme.muted) : (tile.on ? Theme.accent : Theme.fg)
                        rotation: tile.on && tile.modelData.key === "reload" && Theme.motion ? 180 : 0
                        Behavior on rotation { NumberAnimation { duration: Theme.slow; easing.type: Theme.ease } }
                    }
                    Column {
                        anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 12 }
                        spacing: 1
                        Txt {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: tile.isArmed ? (Theme.redacted ? "KONFIRMASI?" : "tekan lagi") : (Theme.redacted ? tile.modelData.label.toUpperCase() : tile.modelData.label)
                            font.bold: tile.on || tile.isArmed
                            color: tile.isArmed ? Theme.danger : tile.on ? Theme.hi : Theme.fg
                        }
                        Txt {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: tile.modelData.sub
                            font.pixelSize: Theme.small; color: Theme.muted
                        }
                    }
                    // Abort-sequence countdown.
                    Rectangle {
                        id: cd
                        anchors.bottom: parent.bottom
                        height: 3; color: Theme.danger
                        width: 0
                        visible: tile.isArmed
                    }
                    NumberAnimation { id: cdAnim; target: cd; property: "width"; from: tile.width; to: 0; duration: 3000 }
                    onIsArmedChanged: if (isArmed) cdAnim.restart(); else { cdAnim.stop(); cd.width = 0; }

                    MouseArea {
                        id: ma
                        anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                        onEntered: { pm.sel = tile.index; if (pm.armed >= 0 && pm.armed !== tile.index) pm.armed = -1; }
                        onClicked: pm.activate(tile.index)
                    }
                }
            }
        }

        Item {
            id: foot
            x: 16; y: grid.y + grid.height + 10; width: parent.width - 32; height: 20
            Txt {
                anchors.verticalCenter: parent.verticalCenter
                text: pm.armed >= 0 ? "tekan sekali lagi dalam 3 detik · esc batal" : "panah · 1–6 · enter · esc"
                color: pm.armed >= 0 ? Theme.danger : Theme.dim; font.pixelSize: Theme.small
            }
        }
    }
}
