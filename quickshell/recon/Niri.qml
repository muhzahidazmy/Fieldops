pragma Singleton
import Quickshell
import Quickshell.Io
import QtQuick

// Workspace + window state from `niri msg -j event-stream`.
Singleton {
    id: niri
    property var workspaces: []
    property var windows: ({})
    property int focusedWindowId: -1
    property string focusedTitle: ""
    property string focusedApp: ""

    function workspacesFor(output) {
        return workspaces.filter(w => w.output === output);
    }

    function focusWorkspace(idx) {
        action.command = ["niri", "msg", "action", "focus-workspace", String(idx)];
        action.running = true;
    }
    function focusWindow(id) {
        if (!Number.isInteger(id) || id < 0) return;
        action.command=["niri","msg","action","focus-window","--id",String(id)];action.running=true;
    }
    function overview() { action.command=["niri","msg","action","toggle-overview"];action.running=true; }

    function updateTitle() {
        const w = windows[focusedWindowId];
        focusedTitle = w ? (w.title || "") : "";
        focusedApp = w ? (w.app_id || "") : "";
    }

    function handle(line) {
        let ev;
        try { ev = JSON.parse(line); } catch (e) { return; }
        if (ev.WorkspacesChanged) {
            workspaces = ev.WorkspacesChanged.workspaces.slice().sort((a, b) => a.idx - b.idx);
        } else if (ev.WorkspaceActivated) {
            const id = ev.WorkspaceActivated.id;
            const focused = ev.WorkspaceActivated.focused;
            const target = workspaces.find(w => w.id === id);
            const out = target ? target.output : null;
            workspaces = workspaces.map(w => {
                const c = Object.assign({}, w);
                if (c.output === out) c.is_active = (c.id === id);
                if (focused) c.is_focused = (c.id === id);
                return c;
            });
        } else if (ev.WorkspaceActiveWindowChanged) {
            const event = ev.WorkspaceActiveWindowChanged;
            workspaces = workspaces.map(w => w.id === event.workspace_id
                ? Object.assign({}, w, {active_window_id: event.active_window_id}) : w);
        } else if (ev.WindowsChanged) {
            const m = {};
            ev.WindowsChanged.windows.forEach(w => {
                m[w.id] = w;
                if (w.is_focused) focusedWindowId = w.id;
            });
            windows = m;
            updateTitle();
        } else if (ev.WindowOpenedOrChanged) {
            const w = ev.WindowOpenedOrChanged.window;
            const m = Object.assign({}, windows);
            m[w.id] = w;
            windows = m;
            if (w.is_focused) focusedWindowId = w.id;
            updateTitle();
        } else if (ev.WindowClosed) {
            const m = Object.assign({}, windows);
            delete m[ev.WindowClosed.id];
            windows = m;
            updateTitle();
        } else if (ev.WindowFocusChanged) {
            const id = ev.WindowFocusChanged.id;
            focusedWindowId = (id === null || id === undefined) ? -1 : id;
            updateTitle();
        }
    }

    Process {
        id: stream
        command: ["niri", "msg", "-j", "event-stream"]
        running: true
        stdout: SplitParser { onRead: data => niri.handle(data) }
        onExited: restart.start()
    }
    Timer { id: restart; interval: 1500; onTriggered: stream.running = true }
    Process { id: action }
}
