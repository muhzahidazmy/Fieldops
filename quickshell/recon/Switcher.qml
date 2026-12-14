import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import QtQuick

// RECON window switcher (Alt+Tab). A target-list HUD instead of the stock thumbnail strip.
//   RECON:    lime selection bracket slides between rows; the selected title types in.
//   REDACTED: the selected row is inverted bone; every other title stays behind a redaction bar.
// Alt+Tab / Alt+Shift+Tab (niri binds → IPC) open and step. Release Alt, Enter or click commits;
// Esc cancels. A short auto-commit countdown covers taps where the Alt release is missed.
PanelWindow {
    id: sw
    screen: Quickshell.screens.find(s => s.name === sw.outputName) || Quickshell.screens[0]
    anchors { top: true; bottom: true; left: true; right: true }
    exclusionMode: ExclusionMode.Ignore
    exclusiveZone: 0
    color: "transparent"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "recon-switcher"
    WlrLayershell.keyboardFocus: open ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    BackgroundEffect.blurRegion: Region { item: panel; radius: Theme.radius }

    property bool open: false
    property string outputName: ""
    property var rows: []
    property int sel: 0
    property int pendingStep: 0
    property bool preparing: false     // window list ready, waiting for the Alt watcher's first answer
    property bool altArmed: false      // watcher confirmed Alt is held → no countdown needed
    property real t: open ? 1 : 0
    Behavior on t { NumberAnimation { duration: Theme.med; easing.type: Theme.ease } }
    visible: open || t > 0.001

    readonly property int rowH: 46
    readonly property int maxRows: 9
    readonly property int autoMs: 1600

    // ---- public API (IPC) -------------------------------------------------------------
    function step(dir) {
        if (preparing && rows.length) { sel = (sel + dir + rows.length) % rows.length; return; }
        if (!open) { pendingStep = dir; if (!snap.running) snap.running = true; return; }
        if (rows.length === 0) return;
        sel = (sel + dir + rows.length) % rows.length;
        auto.restart();
    }
    function commit() {
        if (!open && !preparing) return;
        const r = rows[sel];
        open = false; preparing = false; auto.stop(); altWatch.running = false;
        if (r && !r.focused) Quickshell.execDetached(["niri", "msg", "action", "focus-window", "--id", String(r.id)]);
    }
    function cancel() { open = false; preparing = false; auto.stop(); altWatch.running = false; }
    function reveal() {
        if (!preparing) return;
        preparing = false; open = true;
        panel.forceActiveFocus();
        rowsView.enter();
        if (!altArmed) auto.restart();   // countdown only when Alt release can't be watched
    }

    // ---- data ---------------------------------------------------------------------------
    Process {
        id: snap
        command: ["sh", "-c", "printf '{\"windows\":'; niri msg -j windows; printf ',\"workspaces\":'; niri msg -j workspaces; printf ',\"output\":'; niri msg -j focused-output; printf '}'"]
        stdout: StdioCollector {
            onStreamFinished: {
                let d; try { d = JSON.parse(text); } catch (e) { console.warn("recon switcher:", e); return; }
                const out = d.output ? d.output.name : "";
                const wsById = {};
                d.workspaces.forEach(w => wsById[w.id] = w);
                const list = d.windows.filter(w => w.workspace_id === null || !wsById[w.workspace_id] || wsById[w.workspace_id].output === out)
                    .sort((a, b) => (b.is_focused - a.is_focused) || ((b.focus_timestamp ? b.focus_timestamp.secs * 1e9 + b.focus_timestamp.nanos : 0) - (a.focus_timestamp ? a.focus_timestamp.secs * 1e9 + a.focus_timestamp.nanos : 0)))
                    .map(w => {
                        const entry = DesktopEntries.heuristicLookup(w.app_id || "");
                        const short = (w.app_id || "window").split(".").pop();
                        const ws = wsById[w.workspace_id];
                        return { id: w.id, focused: w.is_focused, floating: w.is_floating, urgent: w.is_urgent,
                                 name: entry ? entry.name : short, short: short, title: w.title || "",
                                 ws: ws ? ws.idx : 0,
                                 icon: Quickshell.iconPath(entry ? entry.icon : (w.app_id || ""), "application-x-executable") };
                    });
                if (list.length === 0) return;
                sw.outputName = out;
                sw.rows = list;
                sw.sel = list.length > 1 ? (sw.pendingStep < 0 ? list.length - 1 : 1) : 0;
                sw.altArmed = false;
                sw.preparing = true;
                altWatch.running = true;
                revealFallback.restart();
            }
        }
    }

    Timer { id: auto; interval: sw.autoMs; onTriggered: sw.commit() }

    // Alt-release watcher (scripts/altwatch.py): quick tap → switch without showing the panel;
    // held → show the panel and switch the moment Alt goes up.
    Process {
        id: altWatch
        command: ["python3", "-I", Quickshell.shellDir + "/scripts/altwatch.py"]
        stdout: SplitParser {
            onRead: line => {
                if (line === "released") sw.commit();
                else if (line === "armed") { sw.altArmed = true; sw.reveal(); }
                else sw.reveal();          // "error": fall back to the countdown
            }
        }
    }
    // If the watcher is slow to answer, show the panel anyway (with the countdown).
    Timer { id: revealFallback; interval: 250; onTriggered: sw.reveal() }

    // Click outside cancels.
    MouseArea { anchors.fill: parent; onClicked: sw.cancel() }

    Rectangle {
        id: panel
        focus: true
        width: Math.min(680, sw.width - 64)
        height: head.height + list.height + foot.height + 28
        anchors.centerIn: parent
        color: Theme.glassPanel
        radius: Theme.radius
        border.width: 1
        border.color: Theme.line
        opacity: sw.t
        scale: 0.97 + 0.03 * sw.t
        MouseArea { anchors.fill: parent }

        Keys.onPressed: e => {
            if (e.key === Qt.Key_Tab || e.key === Qt.Key_Down || e.key === Qt.Key_J) { sw.step(1); e.accepted = true; }
            else if (e.key === Qt.Key_Backtab || e.key === Qt.Key_Up || e.key === Qt.Key_K) { sw.step(-1); e.accepted = true; }
            else if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter || e.key === Qt.Key_Space) { sw.commit(); e.accepted = true; }
            else if (e.key === Qt.Key_Escape) { sw.cancel(); e.accepted = true; }
            else if (e.key >= Qt.Key_1 && e.key <= Qt.Key_9) { const i = e.key - Qt.Key_1; if (i < sw.rows.length) { sw.sel = i; sw.commit(); } e.accepted = true; }
        }
        Keys.onReleased: e => { if (e.key === Qt.Key_Alt || e.key === Qt.Key_Meta || e.key === Qt.Key_Super_L) { sw.commit(); e.accepted = true; } }

        // Accent corner like every RECON surface.
        Rectangle { width: 16; height: Theme.ring + 1; color: Theme.accent }
        Rectangle { width: Theme.ring + 1; height: 16; color: Theme.accent }

        // Header
        Item {
            id: head
            x: 16; y: 14; width: parent.width - 32; height: 22
            Row {
                spacing: 10; anchors.verticalCenter: parent.verticalCenter
                Txt { text: Theme.redacted ? "§ INDEX" : "SWITCH"; font.bold: true; font.letterSpacing: 2; color: Theme.hi }
                Txt { text: sw.rows.length + (Theme.redacted ? " BERKAS" : " jendela") + " · " + sw.outputName; color: Theme.muted; font.pixelSize: Theme.small }
            }
            Txt {
                anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter
                text: Ops.target ? "tgt " + Ops.target : (Ops.op ? "op " + Ops.op : "")
                color: Ops.target ? Theme.danger : Theme.muted; font.pixelSize: Theme.small
            }
        }

        // Rows
        Item {
            id: list
            x: 8; y: head.y + head.height + 10
            width: parent.width - 16
            height: Math.min(sw.rows.length, sw.maxRows) * sw.rowH
            clip: true

            readonly property int first: Math.max(0, Math.min(sw.sel - sw.maxRows + 1, sw.rows.length - sw.maxRows))
            property real scrollY: Math.max(0, sw.sel - sw.maxRows + 1) * sw.rowH
            Behavior on scrollY { NumberAnimation { duration: Theme.med; easing.type: Theme.ease } }

            // Sliding selection marker.
            Rectangle {
                id: marker
                x: 0; width: list.width; height: sw.rowH - 4
                y: sw.sel * sw.rowH - list.scrollY + 2
                radius: Theme.redacted ? 0 : 3
                color: Theme.redacted ? Theme.fg : Theme.panel2
                Behavior on y { NumberAnimation { duration: Theme.med; easing.type: Theme.ease } }
                Rectangle { width: 3; height: parent.height; color: Theme.accent }
                // Brackets
                Repeater {
                    model: Theme.redacted ? 0 : 4
                    delegate: Item {
                        required property int index
                        readonly property bool isR: index % 2 === 1
                        readonly property bool isB: index >= 2
                        x: isR ? marker.width : 0; y: isB ? marker.height : 0
                        Rectangle { x: parent.isR ? -12 : 0; y: parent.isB ? -2 : 0; width: 12; height: 2; color: Theme.accent }
                        Rectangle { x: parent.isR ? -2 : 0; y: parent.isB ? -12 : 0; width: 2; height: 12; color: Theme.accent }
                    }
                }
                // Auto-commit countdown along the bottom of the selection.
                Rectangle {
                    id: countdown
                    anchors.bottom: parent.bottom
                    height: 2
                    color: Theme.accent
                    opacity: 0.8
                    width: 0
                }
            }
            Connections {
                target: auto
                function onRunningChanged() {
                    if (auto.running && Theme.motion) cdAnim.restart(); else { cdAnim.stop(); countdown.width = 0; }
                }
            }
            NumberAnimation { id: cdAnim; target: countdown; property: "width"; from: list.width; to: 0; duration: sw.autoMs }

            Column {
                id: rowsView
                y: -list.scrollY
                width: list.width
                function enter() { for (let i = 0; i < rep.count; i++) { const it = rep.itemAt(i); if (it) it.enter(); } }
                Repeater {
                    id: rep
                    model: sw.rows
                    delegate: Item {
                        id: row
                        required property var modelData
                        required property int index
                        readonly property bool on: index === sw.sel
                        readonly property color ink: on && Theme.redacted ? Theme.bg : Theme.fg
                        width: list.width; height: sw.rowH
                        opacity: 1
                        property real dx: 0
                        transform: Translate { x: row.dx }
                        function enter() {
                            if (!Theme.motion) return;
                            opacity = 0; dx = -10; ent.restart();
                        }
                        SequentialAnimation {
                            id: ent
                            PauseAnimation { duration: Math.min(row.index, 8) * 22 }
                            ParallelAnimation {
                                NumberAnimation { target: row; property: "opacity"; to: 1; duration: Theme.med; easing.type: Theme.ease }
                                NumberAnimation { target: row; property: "dx"; to: 0; duration: Theme.med; easing.type: Theme.ease }
                            }
                        }

                        Txt {
                            id: num
                            x: 14; anchors.verticalCenter: parent.verticalCenter
                            text: (Theme.redacted ? "§" : "") + (row.index < 9 ? "0" + (row.index + 1) : row.index + 1)
                            font.pixelSize: Theme.small; font.bold: row.on
                            color: row.on ? (Theme.redacted ? Theme.danger : Theme.accent) : Theme.dim
                        }
                        Image {
                            id: ico
                            x: 48; anchors.verticalCenter: parent.verticalCenter
                            width: 24; height: 24; sourceSize: Qt.size(48, 48)
                            source: row.modelData.icon
                            smooth: true; mipmap: true; asynchronous: true
                            scale: row.on && Theme.motion ? 1.08 : 1
                            Behavior on scale { NumberAnimation { duration: Theme.fast; easing.type: Theme.ease } }
                        }
                        Column {
                            x: 84; anchors.verticalCenter: parent.verticalCenter
                            width: parent.width - x - 140
                            spacing: 1
                            Txt {
                                width: parent.width
                                text: Theme.redacted ? row.modelData.name.toUpperCase() : row.modelData.name
                                font.bold: row.on; font.letterSpacing: Theme.redacted ? 1 : 0
                                color: row.on ? (Theme.redacted ? Theme.bg : Theme.hi) : Theme.fg
                            }
                            Item {
                                width: parent.width; height: 15
                                // RECON: selected title types in; others dimmed.
                                TypeText {
                                    visible: !Theme.redacted || row.on
                                    width: parent.width
                                    full: row.on ? row.modelData.title : ""
                                    speed: 8
                                    font.pixelSize: Theme.small
                                    color: Theme.redacted ? Theme.a(Theme.bg, 0.75) : Theme.muted
                                }
                                Txt {
                                    visible: !Theme.redacted && !row.on
                                    width: parent.width
                                    text: row.modelData.title
                                    font.pixelSize: Theme.small; color: Theme.dim
                                }
                                // REDACTED: unselected titles stay censored.
                                Rectangle {
                                    visible: Theme.redacted && !row.on
                                    anchors.verticalCenter: parent.verticalCenter
                                    height: 9
                                    width: Math.min(parent.width, 40 + (row.modelData.title.length * 5.5))
                                    color: Theme.a(Theme.fg, 0.82)
                                }
                            }
                        }
                        Row {
                            anchors { right: parent.right; rightMargin: 14; verticalCenter: parent.verticalCenter }
                            spacing: 8
                            Rectangle {
                                visible: row.modelData.urgent
                                width: 6; height: 6; radius: 3; anchors.verticalCenter: parent.verticalCenter
                                color: Theme.warn
                            }
                            Txt {
                                text: row.modelData.focused ? (Theme.redacted ? "AKTIF" : "aktif") : (row.modelData.floating ? "float" : "tile")
                                font.pixelSize: Theme.small
                                color: row.on && Theme.redacted ? Theme.a(Theme.bg, 0.7) : Theme.muted
                            }
                            Txt {
                                visible: row.modelData.ws > 0
                                text: Theme.wsLabel(row.modelData.ws)
                                font.pixelSize: Theme.small; font.bold: true
                                color: row.on ? (Theme.redacted ? Theme.danger : Theme.accent) : Theme.dim
                            }
                        }
                        MouseArea {
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onEntered: { sw.sel = row.index; auto.restart(); }
                            onClicked: { sw.sel = row.index; sw.commit(); }
                        }
                    }
                }
            }
        }

        // Footer hints
        Item {
            id: foot
            x: 16; y: list.y + list.height + 8; width: parent.width - 32; height: 22
            Txt {
                anchors.verticalCenter: parent.verticalCenter
                text: "tab · shift+tab · 1–9 · enter · esc"
                color: Theme.dim; font.pixelSize: Theme.small
            }
            Txt {
                anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter
                text: Theme.redacted ? "LEPAS ALT UNTUK BUKA" : "lepas alt untuk pindah"
                color: Theme.muted; font.pixelSize: Theme.small; font.letterSpacing: Theme.redacted ? 1.5 : 0
            }
        }
    }
}
