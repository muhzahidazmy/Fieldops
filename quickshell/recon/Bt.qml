pragma Singleton
import Quickshell
import Quickshell.Bluetooth
import QtQuick

// Bluetooth over Quickshell's BlueZ service: power, scan, pair/connect/forget, device battery.
// There's no pairing agent in this session, so BlueZ pairs as NoInputNoOutput ("just works");
// fine for headsets, speakers, mice. Devices that want a PIN (some keyboards) need `bluetoothctl`.
Singleton {
    id: bt

    readonly property var adapter: Bluetooth.defaultAdapter
    readonly property bool present: !!adapter
    readonly property bool enabled: present && adapter.enabled
    readonly property bool blocked: present && adapter.state === BluetoothAdapterState.Blocked
    readonly property bool busy: present && (adapter.state === BluetoothAdapterState.Enabling || adapter.state === BluetoothAdapterState.Disabling)
    readonly property bool scanning: enabled && adapter.discovering

    readonly property var devices: present ? adapter.devices.values.slice() : []
    readonly property var connected: devices.filter(d => d.connected)
    readonly property var saved: devices.filter(d => d.paired && !d.connected)
    // nearby: unpaired devices that announce a real name (skip the anonymous MAC-only beacons)
    readonly property var nearby: devices.filter(d => !d.paired && !d.connected && d.deviceName && !isMacName(d))
    readonly property var first: connected.length ? connected[0] : null

    function isMacName(d) { return /^([0-9A-F]{2}[-:]){5}[0-9A-F]{2}$/i.test(d.deviceName || ""); }
    function label(d) { return d ? (d.name || d.deviceName || d.address) : ""; }
    function batt(d) { return d && d.batteryAvailable ? Math.round(d.battery > 1 ? d.battery : d.battery * 100) : -1; }
    function busyDev(d) { return d.pairing || d.state === BluetoothDeviceState.Connecting || d.state === BluetoothDeviceState.Disconnecting; }

    // BlueZ icon names → kind (used for the glyph + Indonesian label)
    function kind(d) {
        const i = (d && d.icon) || "";
        if (/headset|headphone/.test(i)) return "headset";
        if (/audio|speaker/.test(i)) return "speaker";
        if (/keyboard/.test(i)) return "keyboard";
        if (/mouse|tablet/.test(i)) return "mouse";
        if (/gaming|joystick/.test(i)) return "gamepad";
        if (/phone/.test(i)) return "phone";
        if (/computer/.test(i)) return "computer";
        if (/watch/.test(i)) return "watch";
        return "other";
    }
    readonly property var kindNames: ({ headset: "headset", speaker: "speaker", keyboard: "keyboard", mouse: "mouse",
                                       gamepad: "gamepad", phone: "ponsel", computer: "komputer", watch: "jam", other: "perangkat" })
    function stateText(d) {
        if (!d) return "";
        if (d.pairing) return "memasangkan…";
        if (d.state === BluetoothDeviceState.Connecting) return "menyambung…";
        if (d.state === BluetoothDeviceState.Disconnecting) return "memutus…";
        if (d.connected) return "tersambung";
        if (d.paired) return "tersimpan";
        return "di sekitar";
    }

    function setEnabled(on) { if (present) adapter.enabled = on; }
    function toggle() { setEnabled(!enabled); }

    // scan stops by itself after 30 s: discovery drains battery and floods the list
    function scan(on) {
        if (!enabled) return;
        adapter.discovering = on;
    }
    Timer { running: bt.scanning; interval: 30000; onTriggered: bt.scan(false) }

    function connect(d) { d.connect(); }
    function disconnect(d) { d.disconnect(); }
    function forget(d) { d.forget(); }
    // pair → trust (so it reconnects on its own) → connect
    property var _pairing: []
    function pair(d) {
        if (d.paired) { d.connect(); return; }
        _pairing = _pairing.concat([d.address]);
        d.pair();
    }

    // watch every device: finish pair flows, announce connects/disconnects
    Instantiator {
        model: bt.present ? bt.adapter.devices : null
        delegate: Connections {
            required property var modelData
            target: modelData
            function onPairedChanged() {
                const d = modelData;
                if (!d.paired || bt._pairing.indexOf(d.address) < 0) return;
                bt._pairing = bt._pairing.filter(a => a !== d.address);
                d.trusted = true;
                d.connect();
            }
            function onPairingChanged() {
                const d = modelData;
                if (d.pairing || d.paired || bt._pairing.indexOf(d.address) < 0) return;
                bt._pairing = bt._pairing.filter(a => a !== d.address);
                Notifs.push("Gagal memasangkan", bt.label(d) + ". Kalau minta PIN, pakai bluetoothctl.", true, "bluetooth");
            }
            function onConnectedChanged() {
                const d = modelData, b = bt.batt(d);
                Notifs.push(d.connected ? "Bluetooth tersambung" : "Bluetooth terputus",
                            bt.label(d) + (d.connected && b >= 0 ? " · baterai " + b + "%" : ""), false, "bluetooth");
            }
        }
    }

    function status() {
        if (!present) return "tidak ada adapter";
        if (blocked) return "diblokir (rfkill)";
        if (!enabled) return "mati";
        if (connected.length === 1) return label(connected[0]);
        if (connected.length > 1) return connected.length + " tersambung";
        return "nyala · tidak tersambung";
    }
}
