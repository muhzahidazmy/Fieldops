pragma Singleton
import Quickshell
import Quickshell.Io
import QtQuick

// System monitor data for the desktop widgets: 2s, 1s while peeking.
Singleton {
    id: sm
    readonly property int histLen: 60

    property string host: ""
    property int cpu: 0
    property var cores: []          // [%]
    property var cpuHist: []
    property real memUsed: 0
    property real memTotal: 1
    property real memCached: 0
    property real swapUsed: 0
    property real swapTotal: 0
    property real diskUsed: 0
    property real diskTotal: 1
    property int temp: 0
    property var load: [0, 0, 0]
    property int uptime: 0
    property var procs: []
    // recon-memd (RAM trimmer) stats
    property bool memdOn: false
    property real memdSaved: 0        // RAM actually freed: zram uncompressed − zram used
    property real memdSwapped: 0
    property string memdState: ""
    property var ifaces: []         // [{if, rxRate, txRate, primary, vpn}]
    property string primaryIf: ""
    property var rxHist: []
    property var txHist: []

    property var _prev: null
    property real _prevT: 0

    function push(arr, v) { const a = arr.concat([v]); while (a.length > histLen) a.shift(); return a; }
    function pct(cur, prev) {
        const db = cur[0] - prev[0], di = cur[1] - prev[1];
        return db + di > 0 ? Math.max(0, Math.min(100, Math.round(100 * db / (db + di)))) : 0;
    }

    function apply(d) {
        const t = Date.now();
        host = d.host;
        const m = d.memd;
        memdOn = !!m && (Date.now() / 1000 - m.ts) < 60;
        if (memdOn) { memdSaved = Math.max(0, m.saved); memdSwapped = m.swapped; memdState = m.state; } temp = d.temp; load = d.load; uptime = d.uptime; procs = d.procs;
        memUsed = d.mem.used; memTotal = d.mem.total || 1; memCached = d.mem.cached;
        swapUsed = d.mem.swapUsed; swapTotal = d.mem.swapTotal;
        diskUsed = d.disk[0]; diskTotal = d.disk[1] || 1;
        primaryIf = d.vpnIf || d.defIf || "";
        if (_prev) {
            const dt = Math.max(0.2, (t - _prevT) / 1000);
            cpu = pct(d.total, _prev.total);
            cpuHist = push(cpuHist, cpu);
            cores = d.cores.map((c, i) => _prev.cores[i] ? pct(c, _prev.cores[i]) : 0);
            const prevNet = {};
            _prev.net.forEach(n => prevNet[n.if] = n);
            ifaces = d.net.filter(n => n.rx + n.tx > 0 || n.if === primaryIf).map(n => {
                const p = prevNet[n.if];
                return { name: n.if, rxRate: p ? Math.max(0, (n.rx - p.rx) / dt) : 0, txRate: p ? Math.max(0, (n.tx - p.tx) / dt) : 0,
                         primary: n.if === primaryIf, vpn: n.if === d.vpnIf };
            }).sort((x, y) => (y.primary - x.primary) || (y.rxRate - x.rxRate));
            const pi = ifaces.find(n => n.primary);
            rxHist = push(rxHist, pi ? pi.rxRate : 0);
            txHist = push(txHist, pi ? pi.txRate : 0);
        }
        _prev = d; _prevT = t;
    }

    function bytes(b) {
        const u = ["B", "K", "M", "G", "T"]; let i = 0;
        while (b >= 1024 && i < u.length - 1) { b /= 1024; i++; }
        return (i === 0 ? Math.round(b) : b.toFixed(b < 10 ? 1 : 0)) + u[i];
    }
    function rate(b) { return bytes(b) + "/s"; }
    function dur(s) {
        const d = Math.floor(s / 86400), h = Math.floor(s % 86400 / 3600), m = Math.floor(s % 3600 / 60);
        return (d ? d + "h " : "") + h + "j " + m + "m";
    }

    Process {
        id: poll
        command: ["sh", Quickshell.shellDir + "/scripts/sysmon.sh"]
        stdout: StdioCollector {
            onStreamFinished: { try { sm.apply(JSON.parse(text)); } catch (e) { console.warn("recon sysmon:", e); } }
        }
    }
    Timer {
        interval: Ops.monOpen ? 1000 : 2000
        running: true; repeat: true; triggeredOnStart: true
        onTriggered: if (!poll.running) poll.running = true
    }
}
