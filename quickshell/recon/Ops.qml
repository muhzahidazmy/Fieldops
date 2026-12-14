pragma Singleton
import Quickshell
import Quickshell.Io
import QtQuick

// Engagement context (~/.cache/recon) + VPN + cpu/mem, polled every 2s.
// The same files are read by starship and fastfetch, and written by bin/target.
Singleton {
    id: st
    property string theme: "recon"
    property string op: ""
    property string target: ""
    property string vpnIf: ""
    property string vpnIp: ""
    property string wifiSsid: ""
    property int wifiSignal: 0
    readonly property bool vpn: vpnIp !== ""
    property int cpu: 0
    property real mem: 0
    property bool ccOpen: false
    property bool monOpen: false
    property bool netOpen: false
    property bool settingsOpen: false
    property bool dnd: false
    property bool motion: true
    property bool floating: false
    // Events for animations. Not fired for the first poll (startup), only for real changes.
    signal vpnEvent(bool up, string iface, string ip)
    signal targetEvent(string ip)          // "" = target cleared
    signal themeRequested(string name)     // ThemeFx plays the transition, then calls setTheme()
    signal settingsPageRequested(string page)
    property string settingsPageName: "look"      // mirrored by SettingsWindow
    function openSettings(page) {
        // clicking the same entry point again closes it
        if (settingsOpen && page && page === settingsPageName) { settingsOpen = false; return; }
        if (page) settingsPageRequested(page); ccOpen = false; settingsOpen = true;
    }
    property bool _seen: false
    property bool _prevVpn: false
    property string _prevTarget: ""
    function checkTarget() { if (target !== _prevTarget) { _prevTarget = target; targetEvent(target); } }
    function requestTheme(t) {
        if (t === theme) return;
        if (!motion) setTheme(t); else themeRequested(t);
    }
    property var trayItem: null      // SystemTrayItem whose themed menu is open
    property real trayX: 0
    function openTrayMenu(item, x) { trayX = x; trayItem = trayItem === item ? null : item; if (trayItem) ccOpen = false; }

    readonly property string cacheDir: (Quickshell.env("XDG_CACHE_HOME") || (Quickshell.env("HOME") + "/.cache")) + "/recon"
    readonly property string configDir: Quickshell.env("XDG_CONFIG_HOME") || (Quickshell.env("HOME") + "/.config")

    SystemClock { id: clock; precision: SystemClock.Seconds }
    readonly property date now: clock.date

    property real _busy: 0
    property real _idle: 0

    function apply(s) {
        if (s.theme === "recon" || s.theme === "redacted") theme = s.theme;
        motion = s.motion !== "off";
        floating = s.floating === true;
        wifiSsid = s.wifiSsid || ""; wifiSignal = s.wifiSignal || 0;
        op = s.op; target = s.target; vpnIf = s.vpnIf; vpnIp = s.vpnIp; mem = s.mem;
        if (_busy > 0) {
            const db = s.cpuBusy - _busy, di = s.cpuIdle - _idle;
            if (db + di > 0) cpu = Math.round(100 * db / (db + di));
        }
        _busy = s.cpuBusy; _idle = s.cpuIdle;
        writeStartState();
        if (!_seen) { _seen = true; _prevVpn = vpn; _prevTarget = target; return; }
        if (vpn !== _prevVpn) { _prevVpn = vpn; vpnEvent(vpn, vpnIf, vpnIp); }
        checkTarget();
    }
    function refresh() { if (!poll.running) poll.running = true; }

    // Firefox start page (firefox/start/index.html, linked into startDir) reads this state.js.
    // Rewritten only when something it shows changes.
    readonly property string startDir: (Quickshell.env("XDG_DATA_HOME") || (Quickshell.env("HOME") + "/.local/share")) + "/recon-start"
    property string _startState: ""
    function writeStartState() {
        const j = JSON.stringify({ theme: theme, op: op, target: target, vpnIf: vpnIf, vpnIp: vpnIp,
                                   user: Quickshell.env("USER") || "" });
        if (j === _startState) return;
        _startState = j;
        run(["sh", "-c", '[ -d "$1" ] || exit 0; h=$(tr -cd "A-Za-z0-9._-" < /proc/sys/kernel/hostname); printf "window.RECON_STATE = Object.assign(%s, {host: \\"%s\\"});\\n" "$2" "$h" > "$1/state.js.tmp" && mv "$1/state.js.tmp" "$1/state.js"',
             "sh", startDir, j]);
    }


    // Writes go through sh with positional args, never string-interpolated into a command.
    function writeKey(key, value) {
        run(["sh", "-c", 'mkdir -p "$1" && printf "%s\\n" "$3" > "$1/$2"', "sh", cacheDir, key, value]);
    }
    function setOp(v) { op = v; writeKey("engagement", v); }
    function setTarget(v) { target = v; writeKey("target", v); if (_seen) checkTarget(); }
    function setFloating(on) { floating = on; run(["sh", Quickshell.shellDir + "/scripts/float.sh", on ? "on" : "off"]); }
    function setMotion(on) { motion = on; writeKey("motion", on ? "on" : "off"); }
    function clearContext() { setOp(""); setTarget(""); }
    function setTheme(t) {
        theme = t; writeKey("theme", t);
        // Swap niri + terminal layers, only where install.sh created the rice-active links.
        // niri hot-reloads; kitty reloads on SIGUSR1; ghostty/fish/GTK apps pick it up in new windows.
        run(["sh", "-c",
            'c="$1"; t="$2"; ' +
            'l="$c/niri/rice-active.kdl"; [ -L "$l" ] && [ -f "$c/niri/$t.kdl" ] && ln -sfn "$t.kdl" "$l"; ' +
            'l="$c/ghostty/rice-active.ghostty"; [ -L "$l" ] && ln -sfn "$t.ghostty" "$l"; ' +
            'l="$c/kitty/rice-active.conf"; [ -L "$l" ] && ln -sfn "$t.conf" "$l" && pkill -USR1 -x kitty; ' +
            'for v in 3 4; do l="$c/gtk-$v.0/gtk.css"; [ -L "$l" ] && ln -sfn "$t-gtk$v.css" "$l"; done; ' +
            'g="$c/quickshell/recon-login"; [ -d "$g" ] && printf "%s\\n" "$t" > "$g/theme"; ' +
            // greeter installed system-wide by install.sh --greeter (the theme file there is owned by this user)
            '[ -w /var/lib/recon-login/theme ] && printf "%s\\n" "$t" > /var/lib/recon-login/theme; ' +
            // Firefox (both profile roots): flip chrome/*.css links that point at this rice (applies on next Firefox start).
            'for l in "$c"/mozilla/firefox/*/chrome/user*.css "$HOME"/.mozilla/firefox/*/chrome/user*.css; do ' +
            '[ -L "$l" ] || continue; d=$(dirname "$(readlink "$l")"); [ -f "$d/recon-userChrome.css" ] && ln -sfn "$d/$t-$(basename "$l")" "$l"; done; true',
            "sh", configDir, t]);
    }
    function run(cmd) {
        const p = runner.createObject(st, { command: cmd });
        p.exited.connect(() => { p.destroy(); st.refresh(); });
        p.running = true;
    }
    function spawn(cmd) { Quickshell.execDetached(cmd); }

    Component { id: runner; Process {} }

    Process {
        id: poll
        command: ["sh", Quickshell.shellDir + "/scripts/status.sh"]
        stdout: StdioCollector {
            onStreamFinished: { try { st.apply(JSON.parse(text)); } catch (e) { console.warn("recon status:", e, text); } }
        }
    }
    Timer { interval: 2000; running: true; repeat: true; triggeredOnStart: true; onTriggered: st.refresh() }
}
