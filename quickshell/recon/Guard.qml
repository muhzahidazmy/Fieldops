pragma Singleton
import Quickshell
import Quickshell.Io
import QtQuick

// Jaga: host-intrusion monitor. scripts/guard.py scans /proc every 3 s and streams one JSON line per
// scan; commands (ignore, accept file, allow parent) go back over its stdin. New confirmed findings
// raise notifications: kritis ones stay on screen until dismissed.
Singleton {
    id: g

    property bool enabled: true
    property bool running: proc.running
    property var findings: []
    property var outbound: []
    property var inbound: []
    property var listening: []
    property var files: []
    property var history: []
    property var allowParents: []
    property var ignore: []
    property real ms: 0
    property int procs: 0
    property real ts: 0
    property var intel: ({ count: 0, updated: 0, busy: false, ioc: 0, feeds: {}, err: {} })
    property var taps: []
    property bool autoTap: true
    property string tapDir: ""
    readonly property int tapsRunning: taps.filter(t => t.running).length
    property real learnUntil: 0
    property int known: 0
    readonly property int learnLeft: Math.max(0, Math.ceil((learnUntil - ts) / 60))     // minutes

    readonly property int count: findings.length
    readonly property string worst: findings.length ? findings[0].sev : ""     // sorted kritis → sedang by the scanner
    readonly property var changedFiles: files.filter(f => f.state !== "ok")
    readonly property var sevColor: ({ kritis: Theme.danger, tinggi: Theme.danger, sedang: Theme.warn })
    function status() {
        if (!enabled) return "mati";
        if (!running) return "memulai…";
        if (!count) return "aman";
        return count + " temuan";
    }

    function setEnabled(on) {
        enabled = on;
        Quickshell.execDetached(["sh", "-c", 'mkdir -p "$1" && printf "%s\\n" "$2" > "$1/guard-on"', "sh", Ops.cacheDir, on ? "on" : "off"]);
        if (!on) { findings = []; outbound = []; inbound = []; listening = []; }
    }
    FileView {
        path: Ops.cacheDir + "/guard-on"
        blockLoading: true
        printErrors: false
        onLoaded: g.enabled = text().trim() !== "off"
    }

    // ---- actions ----
    function send(obj) { if (proc.running) proc.write(JSON.stringify(obj) + "\n"); }
    function ignoreFinding(f) { send({ cmd: "ignore", rule: f.rule, match: f.match }); }
    function unignore(i) { send({ cmd: "unignore", rule: i.rule, match: i.match }); }
    function trust(f) { send({ cmd: "trust", key: f.key, path: f.path || "" }); }
    function trustBeacon(f) { send({ cmd: "trustBeacon", key: f.bkey }); }
    function learn(minutes) { send({ cmd: "learn", minutes: minutes }); }
    function refreshIntel() { send({ cmd: "refreshIntel" }); }
    function acceptFile(path) { send({ cmd: "accept", path: path }); }
    // activity recorder: what a process sends/receives, runs, reads and writes (scripts/guard_tap.py)
    function tap(f) { if (f.pid) send({ cmd: "tap", pid: f.pid }); }
    function untap(t) { send({ cmd: "untap", dir: t.dir }); }
    function capture(f) {     // root packet capture on one remote (pkexec tcpdump), for processes we can't attach to
        const r = (f.remote || "").match(/^\[?([^\]]+?)\]?:(\d+)$/);
        if (r) send({ cmd: "capture", remote: r[1], port: Number(r[2]), pid: f.pid || 0, comm: f.comm || "" });
    }
    function setAutoTap(on) { autoTap = on; send({ cmd: "autoTap", on: on }); }
    function forgetTaps() { send({ cmd: "forgetTaps" }); }
    function openPath(p) { if (p) Quickshell.execDetached(["xdg-open", p]); }
    function tapOf(f) { return f.tap ? taps.find(t => t.dir === f.tap.dir) : f.tapDir ? taps.find(t => t.dir === f.tapDir) : null; }
    function human(n) { n = n || 0; return n < 1024 ? n + " B" : n < 1048576 ? (n / 1024).toFixed(1) + " KB" : (n / 1048576).toFixed(1) + " MB"; }
    function acceptAll() { send({ cmd: "acceptAll" }); }
    function allowParent(name) { if (name) send({ cmd: "allowParent", name: name }); }
    function disallowParent(name) { send({ cmd: "disallowParent", name: name }); }
    function kill(f, force) {
        if (!f.pid) return;
        if (f.own) Quickshell.execDetached(["kill", force ? "-KILL" : "-TERM", String(f.pid)]);
        else { copyText("sudo kill " + (force ? "-9 " : "") + f.pid); Notifs.push("Butuh root", "Proses milik user lain. Perintah kill disalin ke clipboard.", false, "jaga"); }
    }
    function copyText(t) { Quickshell.execDetached(["wl-copy", "--", t]); }
    // evidence block for a report / ticket
    function evidence(f) {
        const L = ["[RECON Jaga] " + f.sev.toUpperCase() + ": " + f.title,
                   "waktu   : " + new Date(f.since * 1000).toISOString(),
                   "alasan  : " + f.why];
        if (f.pid) L.push("proses  : " + f.comm + " (pid " + f.pid + ")" + (f.exe ? " " + f.exe : ""));
        if (f.cmd) L.push("perintah: " + f.cmd);
        if (f.remote) L.push("jaringan: " + (f.proto || "tcp") + " " + f.remote + (f.portNote ? " (" + f.portNote + ")" : ""));
        if (f.chain) L.push("induk   : " + f.chain.map(c => c.comm + "[" + c.pid + "]").reverse().join(" > "));
        if (f.path) L.push("file    : " + f.path);
        if (f.ioc) L.push("IOC     : " + f.ioc);
        if (f.added && f.added.length) L.push("baris baru:\n  " + f.added.join("\n  "));
        const t = tapOf(f);
        if (t) {
            L.push("rekaman : " + t.dir + "/transcript.txt");
            L.push("data    : terkirim " + human(t.sent) + ", diterima " + human(t.recv) + ", " + (t.nexec || 0) + " perintah dijalankan");
            for (const r of (t.remotes || []).slice(0, 5)) L.push("  " + r.remote + "  ↑" + human(r.sent) + " ↓" + human(r.recv) + (r.notes.length ? "  " + r.notes.join(" · ") : ""));
            for (const a of t.alerts || []) L.push("  ! [" + a.sev + "] " + a.title + ": " + a.why);
            for (const r of t.relays || []) L.push("  ⇄ " + r.from + " → " + r.to + "  " + human(r.n) + " (" + r.how + ")");
            for (const e of (t.execs || []).slice(-15)) L.push("  $ " + e.cmd);
        }
        return L.join("\n");
    }

    // ---- notifications: once per finding ----
    property var _told: ({})
    function announce(list) {
        const told = Object.assign({}, _told), live = {};
        for (const f of list) {
            live[f.id] = true;
            if (told[f.id]) continue;
            told[f.id] = true;
            const where = (f.comm ? f.comm + (f.pid ? " · pid " + f.pid : "") : f.detail || "") + (f.remote ? " → " + f.remote : "");
            Notifs.push("JAGA · " + f.title, where + "\n" + f.why, f.sev !== "sedang", "jaga", f.sev === "kritis");
        }
        // forget ended findings so a recurrence alerts again
        for (const k in told) if (!live[k]) delete told[k];
        _told = told;
    }

    // ---- scanner process ----
    Process {
        id: proc
        running: g.enabled && g._alive
        stdinEnabled: true
        command: ["python3", "-u", Quickshell.shellDir + "/scripts/guard.py"]
        stdout: SplitParser {
            splitMarker: "\n"
            onRead: line => {
                let o;
                try { o = JSON.parse(line); } catch (e) { return; }
                g.findings = o.findings; g.outbound = o.outbound; g.inbound = o.inbound || []; g.listening = o.listening; g.files = o.files;
                g.history = o.history; g.allowParents = o.allowParents; g.ignore = o.ignore;
                g.ms = o.ms; g.procs = o.procs; g.ts = o.ts;
                if (o.intel) g.intel = o.intel;
                g.taps = o.taps || []; g.autoTap = o.autoTap !== false; g.tapDir = o.tapDir || "";
                g.learnUntil = o.learnUntil || 0; g.known = o.known || 0;
                g.announce(o.findings);
            }
        }
        stderr: StdioCollector { id: err }
        onExited: code => { if (g.enabled) { console.warn("guard.py exited", code, err.text); g._alive = false; revive.restart(); } }
    }
    property bool _alive: true
    Timer { id: revive; interval: 5000; onTriggered: g._alive = true }
}
