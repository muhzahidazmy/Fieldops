pragma Singleton
import Quickshell
import QtQuick

// RECON / REDACTED tokens. Switch with Ops.setTheme(); everything binds here.
Singleton {
    readonly property bool redacted: Ops.theme === "redacted"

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
    readonly property color warn:    redacted ? "#D9A441" : "#FFB020"
    readonly property color net:     redacted ? "#8FB8A8" : "#5CE1E6"
    readonly property color ok:      redacted ? "#9DB07A" : "#B8F35A"

    readonly property int radius: redacted ? 0 : 4
    readonly property int ring:   redacted ? 2 : 1
    readonly property int gap:    redacted ? 12 : 8
    readonly property int barH:   redacted ? 34 : 30
    readonly property bool barBottom: redacted
    readonly property string name: redacted ? "REDACTED" : "RECON"
    readonly property string prompt: redacted ? "§" : "❯"

    readonly property string font: "JetBrains Mono"
    readonly property int size: 12
    readonly property int small: 11

    // Motion. RECON: quick, decisive, no overshoot. REDACTED: shorter, a page turn.
    // Ops.motion=false (control center) collapses everything to instant.
    readonly property bool motion: Ops.motion
    readonly property int fast: !motion ? 0 : redacted ? 80 : 120     // hover, colour
    readonly property int med:  !motion ? 0 : redacted ? 120 : 180    // panels, indicators
    readonly property int slow: !motion ? 0 : redacted ? 180 : 260    // theme switch, peek
    readonly property int ease: Easing.OutCubic
    readonly property real press: motion ? 0.96 : 1                    // scale while pressed

    // Glass: panels are translucent and the compositor blurs what is behind them.
    readonly property real glassAlpha: redacted ? 0.86 : 0.74
    function a(c, alpha) { return Qt.rgba(c.r, c.g, c.b, alpha); }
    readonly property color glassBg: a(bg, glassAlpha)
    readonly property color glassPanel: a(panel, glassAlpha + 0.06)

    function wsLabel(idx) {
        return redacted ? (["I","II","III","IV","V","VI","VII","VIII","IX","X"][idx - 1] || String(idx))
                        : (idx < 10 ? "0" + idx : String(idx));
    }
}
