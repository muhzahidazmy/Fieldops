import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import QtQuick

// Focus lock: when focus moves to an existing window (Alt+Tab, click, keyboard), corner brackets
// snap onto its edges, an accent rule sweeps the top edge and a tag types the app name.
// Click-through overlay; skips windows that just opened (they have their own open shader).
PanelWindow {
    id: fx
    required property var modelData
    screen: modelData
    anchors { top: true; bottom: true; left: true; right: true }
    exclusionMode: ExclusionMode.Ignore
    exclusiveZone: 0
    color: "transparent"
    mask: Region {}
    visible: play.running
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "recon-focusfx"

    property rect box: Qt.rect(0, 0, 0, 0)
    property int shownId: -1
    property var shownWs: null        // workspace id of the animated window (null = sticky/floating everywhere)

    function cancel() { play.stop(); fx.alpha = 0; fx.shownId = -1; }
    // Is workspace `id` the one currently visible on this output?
    function visibleWs(id) {
        if (id === null || id === undefined) return true;
        const ws = Niri.workspaces.find(x => x.id === id);
        return !!ws && ws.output === fx.screen.name && ws.is_active;
    }
    property string label: ""
    property real snap: 0          // 0 = brackets outside, 1 = on the corners
    property real sweep: 0
    property real alpha: 0

    // First-seen time per window id, to skip freshly opened ones.
    property var seen: ({})
    Connections {
        target: Niri
        function onWindowsChanged() {
            const now = Date.now(), m = Object.assign({}, fx.seen);
            for (const id in Niri.windows) if (!(id in m)) m[id] = now;
            fx.seen = m;
        }
        // Switching workspace mid-animation must not leave brackets on the old window's spot.
        function onWorkspacesChanged() { if (play.running && !fx.visibleWs(fx.shownWs)) fx.cancel(); }
        function onFocusedWindowIdChanged() {
            if (play.running && Niri.focusedWindowId !== fx.shownId) fx.cancel();
            if (!Theme.motion || Niri.focusedWindowId < 0) return;
            const t0 = fx.seen[Niri.focusedWindowId];
            if (t0 && Date.now() - t0 < 900) return;
            if (!query.running) query.running = true;
        }
    }

    // Fresh geometry straight from niri (the event stream's layout data can be stale).
    Process {
        id: query
        command: ["niri", "msg", "-j", "focused-window"]
        stdout: StdioCollector {
            onStreamFinished: {
                let w; try { w = JSON.parse(text); } catch (e) { return; }
                if (!w || !w.layout || !w.layout.tile_pos_in_workspace_view) return;
                if (w.id !== Niri.focusedWindowId || !fx.visibleWs(w.workspace_id)) return;
                fx.shownId = w.id; fx.shownWs = w.workspace_id;
                const p = w.layout.tile_pos_in_workspace_view, s = w.layout.tile_size;
                fx.box = Qt.rect(p[0], p[1], s[0], s[1]);
                const id = (w.app_id || "window").split(".").pop();
                fx.label = Theme.redacted ? "§ " + id.toUpperCase() : "▸ " + id.toLowerCase();
                play.restart();
            }
        }
    }

    SequentialAnimation {
        id: play
        PropertyAction { target: fx; property: "snap"; value: 0 }
        PropertyAction { target: fx; property: "sweep"; value: 0 }
        PropertyAction { target: fx; property: "alpha"; value: 1 }
        ScriptAction { script: tag.play() }
        ParallelAnimation {
            NumberAnimation { target: fx; property: "snap"; to: 1; duration: Theme.redacted ? 160 : 220; easing.type: Easing.OutCubic }
            NumberAnimation { target: fx; property: "sweep"; to: 1; duration: Theme.redacted ? 220 : 300; easing.type: Easing.OutCubic }
        }
        PauseAnimation { duration: 260 }
        NumberAnimation { target: fx; property: "alpha"; to: 0; duration: 280; easing.type: Easing.InCubic }
    }

    readonly property real off: (1 - snap) * 26     // brackets start this far outside
    readonly property int arm: 22
    readonly property int thick: Theme.ring + 1

    Item {
        opacity: fx.alpha
        x: fx.box.x; y: fx.box.y; width: fx.box.width; height: fx.box.height

        Repeater {
            model: 4
            delegate: Item {
                required property int index
                readonly property bool isR: index % 2 === 1
                readonly property bool isB: index >= 2
                x: isR ? parent.width + fx.off : -fx.off
                y: isB ? parent.height + fx.off : -fx.off
                Rectangle { x: isR ? -fx.arm : 0; y: isB ? -fx.thick : 0; width: fx.arm; height: fx.thick; color: Theme.accent }
                Rectangle { x: isR ? -fx.thick : 0; y: isB ? -fx.arm : 0; width: fx.thick; height: fx.arm; color: Theme.accent }
            }
        }

        // Top-edge sweep.
        Rectangle {
            y: -1; height: 1
            width: parent.width * fx.sweep
            color: Theme.accent
            opacity: 1 - fx.sweep * 0.6
        }

        // App tag above the top-left corner.
        Rectangle {
            x: -fx.off; y: -fx.off - height - 6
            width: tag.implicitWidth + 14; height: 20
            radius: Theme.redacted ? 0 : 2
            color: Theme.accent
            TypeText {
                id: tag
                anchors.centerIn: parent
                full: fx.label
                speed: 16
                color: Theme.onAccent
                font.pixelSize: Theme.small; font.bold: true; font.letterSpacing: Theme.redacted ? 1.5 : 0
            }
        }
    }
}
