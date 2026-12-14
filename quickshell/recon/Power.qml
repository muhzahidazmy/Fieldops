pragma Singleton
import Quickshell
import Quickshell.Io
import Quickshell.Services.UPower
import QtQuick

// Battery (UPower), power mode (power-profiles API, served here by tuned-ppd) and the battery
// charge limit (UPower EnableChargeThreshold; polkit allows it for the active session, no password).
Singleton {
    id: pw

    // the real laptop battery (has health, model, native path); the composite display device as fallback
    readonly property var dev: UPower.devices.values.find(d => d.isLaptopBattery) || UPower.displayDevice
    readonly property bool present: !!dev && dev.isLaptopBattery && dev.isPresent
    // Quickshell reports 0..1 (older builds 0..100)
    readonly property int pct: !dev ? 0 : Math.round(dev.percentage > 1 ? dev.percentage : dev.percentage * 100)
    readonly property bool onBattery: UPower.onBattery
    readonly property bool charging: !!dev && dev.state === UPowerDeviceState.Charging
    readonly property bool full: !!dev && (dev.state === UPowerDeviceState.FullyCharged || (!onBattery && pct >= 99))
    readonly property bool pending: !!dev && dev.state === UPowerDeviceState.PendingCharge   // plugged in, held by the charge limit
    readonly property real rate: dev ? Math.abs(dev.changeRate) : 0                           // W
    readonly property int secsLeft: !dev ? 0 : charging ? dev.timeToFull : onBattery ? dev.timeToEmpty : 0
    readonly property real health: dev && dev.healthSupported ? dev.healthPercentage : 0
    readonly property real energy: dev ? dev.energy : 0
    readonly property real energyFull: dev ? dev.energyCapacity : 0
    readonly property bool low: onBattery && pct <= 20
    readonly property bool critical: onBattery && pct <= 10

    function stateText() {
        if (!present) return "tidak ada baterai";
        if (charging) return "mengisi";
        if (pending) return "dibatasi · tidak mengisi";
        if (full) return "penuh";
        if (!onBattery) return "tersambung listrik";
        return "baterai";
    }
    function dur(s) {
        if (!s || s <= 0) return "";
        const h = Math.floor(s / 3600), m = Math.round(s % 3600 / 60);
        return h ? h + "j " + m + "m" : m + "m";
    }
    function timeText() {
        const d = dur(secsLeft);
        if (!d) return "";
        return charging ? "penuh dalam " + d : "sisa " + d;
    }

    // ---- power mode ----
    readonly property int profile: PowerProfiles.profile
    readonly property bool hasPerformance: PowerProfiles.hasPerformanceProfile
    readonly property string profileKey: profile === PowerProfile.PowerSaver ? "saver" : profile === PowerProfile.Performance ? "performance" : "balanced"
    readonly property var profileNames: ({ saver: "Hemat daya", balanced: "Seimbang", performance: "Performa" })
    readonly property string degraded: PowerProfiles.degradationReason === PerformanceDegradationReason.LapDetected ? "laptop terdeteksi di pangkuan"
                                     : PowerProfiles.degradationReason === PerformanceDegradationReason.HighTemperature ? "suhu terlalu tinggi" : ""
    function setProfile(key) {
        PowerProfiles.profile = key === "saver" ? PowerProfile.PowerSaver : key === "performance" ? PowerProfile.Performance : PowerProfile.Balanced;
    }
    function cycleProfile() {
        const order = hasPerformance ? ["saver", "balanced", "performance"] : ["saver", "balanced"];
        setProfile(order[(order.indexOf(profileKey) + 1) % order.length]);
    }

    // ---- charge limit ----
    property bool limitSupported: false
    property bool limitOn: false
    property int limitStart: 0
    property int limitEnd: 0
    property bool limitBusy: false
    readonly property string batPath: dev && dev.nativePath ? "/org/freedesktop/UPower/devices/battery_" + dev.nativePath : ""
    function loadLimit() { if (batPath && !limitGet.running) limitGet.running = true; }
    function setLimit(on) {
        if (!batPath) return;
        limitBusy = true;
        limitSet.command = ["busctl", "--system", "call", "org.freedesktop.UPower", batPath, "org.freedesktop.UPower.Device", "EnableChargeThreshold", "b", on ? "true" : "false"];
        limitSet.running = true;
    }
    onBatPathChanged: loadLimit()
    Process {
        id: limitGet
        command: ["busctl", "--system", "get-property", "org.freedesktop.UPower", pw.batPath, "org.freedesktop.UPower.Device",
                  "ChargeThresholdSupported", "ChargeThresholdEnabled", "ChargeStartThreshold", "ChargeEndThreshold"]
        stdout: StdioCollector {
            onStreamFinished: {
                // "b true\nb false\nu 75\nu 80"
                const v = text.trim().split("\n").map(l => l.split(" ")[1]);
                if (v.length < 4) return;
                pw.limitSupported = v[0] === "true"; pw.limitOn = v[1] === "true";
                pw.limitStart = parseInt(v[2]) || 0; pw.limitEnd = parseInt(v[3]) || 0;
            }
        }
    }
    Process {
        id: limitSet
        stderr: StdioCollector { id: limitErr }
        onExited: code => {
            pw.limitBusy = false;
            if (code !== 0) Notifs.push("Batas pengisian gagal", limitErr.text.trim() || "UPower menolak perubahan", true);
            pw.loadLimit();
        }
    }
    Timer { interval: 60000; running: pw.present; repeat: true; onTriggered: pw.loadLimit() }

    // ---- low-battery alerts: once per threshold per discharge ----
    property int _warned: 101
    onPctChanged: check()
    onOnBatteryChanged: { if (!onBattery) _warned = 101; check(); }
    function check() {
        if (!present || !onBattery) return;
        if (pct <= 5 && _warned > 5) { _warned = 5; Notifs.push("Baterai kritis · " + pct + "%", "Colokkan charger sekarang dan simpan pekerjaanmu.", true, "baterai", true); }
        else if (pct <= 10 && _warned > 10) { _warned = 10; Notifs.push("Baterai lemah · " + pct + "%", "Sisa " + (dur(secsLeft) || "sedikit") + ". Mode hemat daya bisa memperpanjang.", true, "baterai"); }
        else if (pct <= 20 && _warned > 20) { _warned = 20; Notifs.push("Baterai " + pct + "%", "Sisa " + (dur(secsLeft) || "?") + ".", false, "baterai"); }
    }
}
