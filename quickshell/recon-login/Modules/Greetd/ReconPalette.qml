pragma Singleton
import Quickshell
import Quickshell.Io
import QtQuick

// RECON / REDACTED tokens for the login screen.
// The greeter runs as the `greeter` user and never reads home folders, so the active theme is
// read from `<shell dir>/theme` (written by the RECON shell when you switch themes).
Singleton {
    id: p
    property string theme: "recon"
    property string host: ""
    readonly property bool red: theme === "redacted"

    readonly property color bg:      red ? "#141110" : "#0A0C0B"
    readonly property color panel:   red ? "#1C1816" : "#121614"
    readonly property color panel2:  red ? "#26201D" : "#1B211E"
    readonly property color line:    red ? "#3A322D" : "#2A332E"
    readonly property color dim:     red ? "#8A7C70" : "#74827A"
    readonly property color muted:   red ? "#A89C8E" : "#8A978F"
    readonly property color fg:      red ? "#E8E2D6" : "#D7DED9"
    readonly property color hi:      red ? "#F6F2EA" : "#F0F4F1"
    readonly property color accent:  red ? "#E5322D" : "#B8F35A"
    readonly property color onAccent:red ? "#F6F2EA" : "#0A0C0B"
    readonly property color danger:  red ? "#E5322D" : "#FF4D4D"
    readonly property color warn:    red ? "#D9A441" : "#FFB020"
    readonly property int radius: red ? 0 : 4
    // Bundled font: the greeter cannot see the user's ~/.local/share/fonts.
    FontLoader { id: mono; source: Qt.resolvedUrl("../../assets/recon/JetBrainsMono.ttf") }
    readonly property string font: mono.status === FontLoader.Ready ? mono.name : "JetBrains Mono"
    function a(c, al) { return Qt.rgba(c.r, c.g, c.b, al); }

    Process {
        running: true
        command: ["sh", "-c", 'head -n1 "$1/theme" 2>/dev/null; echo; head -n1 /etc/hostname 2>/dev/null', "sh", Quickshell.shellDir]
        stdout: StdioCollector {
            onStreamFinished: {
                const v = text.split("\n").map(s => s.trim()).filter(s => s !== "");
                if (v[0] === "recon" || v[0] === "redacted") { p.theme = v[0]; p.host = v[1] || ""; }
                else p.host = v[0] || "";
            }
        }
    }
}
