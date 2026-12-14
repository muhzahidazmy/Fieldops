import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import QtQuick

// Clipboard history (Mod+V). Backed by scripts/clipboard-history.py: RAM-only, 1 h TTL,
// and anything that looks like a password, token, key or OTP is never stored.
// Type to filter · ↑/↓ · Enter copies · Ctrl+Del clears all · Esc closes.
PanelWindow {
    id: cb
    anchors { top: true; bottom: true; left: true; right: true }
    exclusionMode: ExclusionMode.Ignore
    exclusiveZone: 0
    color: "transparent"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "recon-clipboard"
    WlrLayershell.keyboardFocus: open ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    BackgroundEffect.blurRegion: Region { item: panel; radius: Theme.radius }

    property bool open: false
    property var items: []
    property string error: ""
    property int sel: 0
    property real t: open ? 1 : 0
    Behavior on t { NumberAnimation { duration: Theme.med; easing.type: Theme.ease } }
    visible: open || t > 0.001

    readonly property string script: Quickshell.shellDir + "/scripts/clipboard-history.py"
    readonly property int rowH: 40

    function toggle() { if (open) close(); else show(); }
    function show() { query.text = ""; sel = 0; open = true; refresh(); query.forceActiveFocus(); }
    function close() { open = false; }
    function refresh() { lister.command = ["python3", "-I", script, "list", query.text]; lister.running = true; }
    function pick() {
        const it = items[sel]; if (!it) return;
        Quickshell.execDetached(["python3", "-I", script, "copy", it.id]);
        Notifs.push("Disalin", it.title.length > 70 ? it.title.slice(0, 70) + "…" : it.title, false);
        close();
    }
    function clearAll() { Quickshell.execDetached(["python3", "-I", script, "clear"]); items = []; Notifs.push("Riwayat clipboard dihapus", "Semua entri sesi ini dibuang dari memori", false); }

    Process {
        id: lister
        stdout: StdioCollector {
            onStreamFinished: {
                try { const r = JSON.parse(text); cb.items = r.items || []; cb.error = r.error || ""; }
                catch (e) { cb.items = []; cb.error = "Riwayat clipboard tidak tersedia."; }
                cb.sel = Math.min(cb.sel, Math.max(0, cb.items.length - 1));
                rows.enter();
            }
        }
    }

    MouseArea { anchors.fill: parent; onClicked: cb.close() }

    Rectangle {
        id: panel
        width: Math.min(640, cb.width - 64)
        height: head.height + list.height + foot.height + 34
        x: (cb.width - width) / 2
        y: cb.height * 0.16
        color: Theme.glassPanel
        radius: Theme.radius
        border.width: 1
        border.color: Theme.line
        opacity: cb.t
        transform: Translate { y: (1 - cb.t) * -12 }
        MouseArea { anchors.fill: parent }

        Rectangle { width: 16; height: Theme.ring + 1; color: Theme.accent }
        Rectangle { width: Theme.ring + 1; height: 16; color: Theme.accent }

        // Header + search
        Item {
            id: head
            x: 16; y: 14; width: parent.width - 32; height: 56
            Row {
                spacing: 10
                Txt { text: Theme.redacted ? "§ CLIPBOARD" : "CLIPBOARD"; font.bold: true; font.letterSpacing: 2; color: Theme.hi }
                Txt { text: cb.items.length + " entri · hanya di memori · 1 jam"; color: Theme.muted; font.pixelSize: Theme.small }
            }
            Rectangle {
                y: 24; width: parent.width; height: 30
                radius: Theme.radius
                color: Theme.bg
                border.width: 1
                border.color: query.activeFocus ? Theme.accent : Theme.line
                Behavior on border.color { ColorAnimation { duration: Theme.fast } }
                Txt { x: 10; anchors.verticalCenter: parent.verticalCenter; text: Theme.prompt; color: Theme.accent; font.bold: true }
                TextInput {
                    id: query
                    anchors { fill: parent; leftMargin: 28; rightMargin: 10 }
                    verticalAlignment: TextInput.AlignVCenter
                    color: Theme.hi
                    selectionColor: Theme.accent; selectedTextColor: Theme.onAccent
                    font.family: Theme.font; font.pixelSize: Theme.size
                    clip: true
                    onTextChanged: { cb.sel = 0; debounce.restart(); }
                    Timer { id: debounce; interval: 90; onTriggered: cb.refresh() }
                    Txt { visible: !query.text; text: "cari…"; color: Theme.dim; anchors.verticalCenter: parent.verticalCenter }
                    Keys.onPressed: e => {
                        if (e.key === Qt.Key_Escape) { cb.close(); e.accepted = true; }
                        else if (e.key === Qt.Key_Down || e.key === Qt.Key_Tab) { cb.sel = Math.min(cb.sel + 1, cb.items.length - 1); e.accepted = true; }
                        else if (e.key === Qt.Key_Up || e.key === Qt.Key_Backtab) { cb.sel = Math.max(cb.sel - 1, 0); e.accepted = true; }
                        else if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter) { cb.pick(); e.accepted = true; }
                        else if (e.key === Qt.Key_Delete && (e.modifiers & Qt.ControlModifier)) { cb.clearAll(); e.accepted = true; }
                    }
                }
            }
        }

        // List
        Item {
            id: list
            x: 8; y: head.y + head.height + 10
            width: parent.width - 16
            height: Math.max(56, Math.min(cb.items.length, 8) * cb.rowH)
            clip: true
            property real scrollY: Math.max(0, cb.sel - 7) * cb.rowH
            Behavior on scrollY { NumberAnimation { duration: Theme.med; easing.type: Theme.ease } }

            Txt {
                visible: cb.items.length === 0
                anchors.centerIn: parent
                text: cb.error ? cb.error : query.text ? "Tidak ada yang cocok." : "Belum ada riwayat. Salin sesuatu dulu."
                color: cb.error ? Theme.warn : Theme.dim
            }

            Rectangle {   // sliding selection
                visible: cb.items.length > 0
                width: list.width; height: cb.rowH - 4
                y: cb.sel * cb.rowH - list.scrollY + 2
                radius: Theme.redacted ? 0 : 3
                color: Theme.redacted ? Theme.fg : Theme.panel2
                Behavior on y { NumberAnimation { duration: Theme.med; easing.type: Theme.ease } }
                Rectangle { width: 3; height: parent.height; color: Theme.accent }
            }

            Column {
                id: rows
                y: -list.scrollY
                width: list.width
                function enter() { for (let i = 0; i < rep.count; i++) { const it = rep.itemAt(i); if (it) it.enter(); } }
                Repeater {
                    id: rep
                    model: cb.items
                    delegate: Item {
                        id: row
                        required property var modelData
                        required property int index
                        readonly property bool on: index === cb.sel
                        width: list.width; height: cb.rowH
                        property real dy: 0
                        transform: Translate { y: row.dy }
                        function enter() { if (!Theme.motion) return; opacity = 0; dy = 6; ent.restart(); }
                        SequentialAnimation {
                            id: ent
                            PauseAnimation { duration: Math.min(row.index, 8) * 18 }
                            ParallelAnimation {
                                NumberAnimation { target: row; property: "opacity"; to: 1; duration: Theme.med; easing.type: Theme.ease }
                                NumberAnimation { target: row; property: "dy"; to: 0; duration: Theme.med; easing.type: Theme.ease }
                            }
                        }
                        Txt {
                            x: 14; anchors.verticalCenter: parent.verticalCenter
                            text: (row.index < 9 ? "0" : "") + (row.index + 1)
                            font.pixelSize: Theme.small
                            color: row.on ? (Theme.redacted ? Theme.danger : Theme.accent) : Theme.dim
                        }
                        Txt {
                            x: 46; width: parent.width - 60
                            anchors.verticalCenter: parent.verticalCenter
                            text: row.modelData.title
                            textFormat: Text.PlainText
                            color: row.on ? (Theme.redacted ? Theme.bg : Theme.hi) : Theme.fg
                            transform: Translate { x: row.on && Theme.motion ? 3 : 0; Behavior on x { NumberAnimation { duration: Theme.fast } } }
                        }
                        MouseArea {
                            anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                            onEntered: cb.sel = row.index
                            onClicked: { cb.sel = row.index; cb.pick(); }
                        }
                    }
                }
            }
        }

        Item {
            id: foot
            x: 16; y: list.y + list.height + 8; width: parent.width - 32; height: 20
            Txt { anchors.verticalCenter: parent.verticalCenter; text: "↑↓ · enter salin · ctrl+del hapus semua · esc"; color: Theme.dim; font.pixelSize: Theme.small }
            Txt {
                anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter
                text: "password/token tidak disimpan"
                color: Theme.muted; font.pixelSize: Theme.small
            }
        }
    }
}
