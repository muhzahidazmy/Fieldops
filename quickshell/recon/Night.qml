pragma Singleton
import Quickshell
import Quickshell.Io
import QtQuick

// Night mode: warm the screen through wlsunset (wlr-gamma-control, which niri supports).
// off:  no filter (wlsunset not running; it restores gamma when it exits)
// auto: warm between sunset and sunrise, 30-minute fade
// on:   warm right now, all day (low/high temps one kelvin apart, so the schedule is moot)
// Settings live in ~/.cache/recon/night.json.
Singleton {
    id: nt

    property string mode: "auto"
    property int temp: 3800
    property string sunset: "18:00"
    property string sunrise: "06:00"
    readonly property int dayTemp: 6500

    readonly property var modeNames: ({ off: "Mati", auto: "Terjadwal", on: "Selalu nyala" })
    function mins(t) { const p = (t || "0:0").split(":"); return parseInt(p[0]) * 60 + parseInt(p[1]); }
    // is "now" inside the night window (handles windows that cross midnight)
    readonly property bool nightTime: {
        const n = Ops.now.getHours() * 60 + Ops.now.getMinutes(), s = mins(sunset), r = mins(sunrise);
        return s > r ? (n >= s || n < r) : (n >= s && n < r);
    }
    readonly property bool active: mode === "on" || (mode === "auto" && nightTime)

    function setMode(m) { if (m === "off" || m === "auto" || m === "on") { mode = m; save(); } }
    function cycle() { setMode(mode === "off" ? "auto" : mode === "auto" ? "on" : "off"); }
    // quick toggle (keybind / control center): flip what you see right now
    function toggle() { setMode(active ? "off" : "on"); }
    function setTemp(k) { temp = Math.max(2000, Math.min(6000, Math.round(k / 100) * 100)); save(); }
    function setTimes(s, r) {
        const ok = t => /^([01]?\d|2[0-3]):[0-5]\d$/.test(t);
        if (ok(s)) sunset = s.length === 4 ? "0" + s : s;
        if (ok(r)) sunrise = r.length === 4 ? "0" + r : r;
        save();
    }
    function summary() {
        if (mode === "off") return "mati";
        if (mode === "on") return "nyala · " + temp + "K";
        return (active ? "nyala · " : "") + sunset + "–" + sunrise;
    }

    // ---- persistence ----
    property bool _loaded: false
    FileView {
        id: store
        path: Ops.cacheDir + "/night.json"
        blockLoading: true
        printErrors: false
        onLoaded: {
            try {
                const j = JSON.parse(text());
                if (["off", "auto", "on"].indexOf(j.mode) >= 0) nt.mode = j.mode;
                if (j.temp) nt.temp = j.temp;
                if (j.sunset) nt.sunset = j.sunset;
                if (j.sunrise) nt.sunrise = j.sunrise;
            } catch (e) {}
            nt._loaded = true; nt.restart();
        }
        onLoadFailed: { nt._loaded = true; nt.restart(); }
    }
    function save() {
        Quickshell.execDetached(["sh", "-c", 'mkdir -p "$1" && printf "%s\\n" "$2" > "$1/night.json.tmp" && mv "$1/night.json.tmp" "$1/night.json"',
                                 "sh", Ops.cacheDir, JSON.stringify({ mode: mode, temp: temp, sunset: sunset, sunrise: sunrise })]);
        restart();
    }

    // ---- wlsunset ----
    readonly property var args: mode === "on"
        ? ["-t", String(temp), "-T", String(temp + 1), "-s", sunset, "-S", sunrise]
        : ["-t", String(temp), "-T", String(dayTemp), "-s", sunset, "-S", sunrise, "-d", "1800"]
    // debounce: slider drags and rapid toggles collapse into one restart
    function restart() { if (_loaded) kick.restart(); }
    Timer {
        id: kick
        interval: 250
        onTriggered: {
            proc.running = false;
            if (nt.mode === "off") return;
            proc.command = ["sh", "-c", 'exec "$(command -v wlsunset || echo "$HOME/.local/bin/wlsunset")" "$@"', "sh"].concat(nt.args);
            start.restart();
        }
    }
    Timer { id: start; interval: 120; onTriggered: { nt.conflict = false; proc.running = true; } }
    // another gamma client (an old night-light service) owns the outputs: wlsunset keeps running but does nothing
    property bool conflict: false
    property bool _told: false
    onConflictChanged: if (conflict && !_told) {
        _told = true;
        Notifs.push("Mode malam terhalang", "Ada night light lain yang memegang layar. Matikan night light lain (wlsunset/gammastep/service lama) lalu coba lagi.", true, "mode malam");
    }
    Process {
        id: proc
        stdout: SplitParser { onRead: line => { if (/gamma control .* failed/.test(line)) nt.conflict = true; } }
        stderr: SplitParser { onRead: line => { if (/gamma control .* failed/.test(line)) nt.conflict = true; } }
        onExited: code => {
            if (code !== 0 && code !== 143 && code !== 15 && nt.mode !== "off") probe.running = true;
        }
    }
    // after a failure: is another wlsunset (e.g. an old night-light service) holding the gamma?
    Process {
        id: probe
        command: ["sh", "-c", "pgrep -a -x wlsunset | head -1"]
        stdout: StdioCollector {
            onStreamFinished: {
                const other = text.trim();
                Notifs.push("Mode malam gagal",
                            other ? "wlsunset lain sudah berjalan (" + other.split(" ")[0] + "), kemungkinan dari service night light lama. Matikan service itu: systemctl --user list-units | grep -i night"
                                  : "wlsunset keluar. Pasang paket wlsunset.", true, "mode malam");
            }
        }
    }
}
