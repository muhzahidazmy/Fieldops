pragma Singleton
import Quickshell
import Quickshell.Io
import QtQuick

// Lock-screen tokens. Reads the active RECON theme + engagement once at start
// (the lock is its own process and must not depend on the main shell).
Singleton {
    id: lt
    property string theme: "recon"
    property string op: ""
    property string target: ""
    readonly property bool redacted: theme === "redacted"

    readonly property color bg:      redacted ? "#141110" : "#0A0C0B"
    readonly property color panel:   redacted ? "#1C1816" : "#121614"
    readonly property color panel2:  redacted ? "#26201D" : "#1B211E"
    readonly property color line:    redacted ? "#3A322D" : "#2A332E"
    readonly property color dim:     redacted ? "#8A7C70" : "#74827A"
    readonly property color muted:   redacted ? "#A89C8E" : "#8A978F"
    readonly property color fg:      redacted ? "#E8E2D6" : "#D7DED9"
    readonly property color hi:      redacted ? "#F6F2EA" : "#F0F4F1"
    readonly property color accent:  redacted ? "#E5322D" : "#B8F35A"
    readonly property color onAccent:redacted ? "#F6F2EA" : "#0A0C0B"
    readonly property color danger:  redacted ? "#E5322D" : "#FF4D4D"
    readonly property color ok:      redacted ? "#9DB07A" : "#B8F35A"
    readonly property int radius: redacted ? 0 : 4
    readonly property string font: "JetBrains Mono"
    function a(c, al) { return Qt.rgba(c.r, c.g, c.b, al); }

    Process {
        running: true
        command: ["sh", "-c", 'd="${XDG_CACHE_HOME:-$HOME/.cache}/recon"; for k in theme engagement target; do printf "%s\\n" "$(head -n1 "$d/$k" 2>/dev/null)"; done']
        stdout: StdioCollector {
            onStreamFinished: {
                const v = text.split("\n");
                if (v[0] === "redacted" || v[0] === "recon") lt.theme = v[0];
                lt.op = (v[1] || "").trim(); lt.target = (v[2] || "").trim();
            }
        }
    }
}
