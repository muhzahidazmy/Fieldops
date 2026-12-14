import Quickshell
import Quickshell.Io
import Quickshell.Services.Pipewire
import QtQuick
import QtQuick.Layouts

// Settings → Suara. Output/input device, volume + mute with a live level meter, per-app volume,
// and which apps are recording the mic right now. Everything goes through Quickshell's PipeWire
// service (no wpctl polling); picking a device sets WirePlumber's configured default.
ColumnLayout {
    id: sp
    spacing: 6
    property bool active: visible

    readonly property var all: Pipewire.ready ? Pipewire.nodes.values.filter(n => n.audio) : []
    readonly property var sinks: all.filter(n => n.isSink && !n.isStream)
    readonly property var sources: all.filter(n => !n.isSink && !n.isStream)
    // media.class is unambiguous: Stream/Output/Audio = playing, Stream/Input/Audio = recording.
    // Our own level meters are capture streams too, so drop quickshell's.
    function cls(n) { return (n.properties || {})["media.class"] || ""; }
    function ours(n) { return /quickshell/i.test((n.properties || {})["application.name"] || "") || /peak detect/i.test(n.description || ""); }
    readonly property var players: all.filter(n => n.isStream && cls(n) === "Stream/Output/Audio" && !ours(n))
    readonly property var recorders: all.filter(n => n.isStream && cls(n) === "Stream/Input/Audio" && !ours(n))
    readonly property var sink: Pipewire.defaultAudioSink
    readonly property var source: Pipewire.defaultAudioSource

    // volume/mute are only live for tracked nodes
    PwObjectTracker { objects: sp.active ? sp.all : [] }

    // ---- ports (speaker/headphones, internal/headset mic) ----
    // Quickshell's PwNode has no routes, so read/switch them with pactl. Combo jacks (e.g. ALC256)
    // can't tell headphones from a headset, so the headset mic must be picked by hand.
    property var ports: ({})            // node.name -> {active, ports:[{name, description, available}]}
    function loadPorts() { if (!portList.running) portList.running = true; }
    function setPort(node, port) {
        portSet.command = ["pactl", node.isSink ? "set-sink-port" : "set-source-port", node.name, port];
        portSet.running = true;
    }
    onActiveChanged: if (active) loadPorts()
    Connections { target: Pipewire; function onDefaultAudioSinkChanged() { sp.loadPorts(); } function onDefaultAudioSourceChanged() { sp.loadPorts(); } }
    Process {
        id: portList
        command: ["sh", "-c", 'printf "{\\"sinks\\":"; pactl -f json list sinks; printf ",\\"sources\\":"; pactl -f json list sources; printf "}"']
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const d = JSON.parse(text), m = {};
                    d.sinks.concat(d.sources).forEach(x => {
                        if (x.ports && x.ports.length > 1)
                            m[x.name] = { active: x.active_port, ports: x.ports.map(p => ({ name: p.name, description: p.description, available: p.availability !== "not available" })) };
                    });
                    sp.ports = m;
                } catch (e) { console.warn("recon sound ports:", e); }
            }
        }
    }
    Process { id: portSet; onExited: sp.loadPorts() }
    Timer { interval: 3000; repeat: true; running: sp.active; onTriggered: sp.loadPorts() }   // jack plug/unplug

    component PortChips: Flow {
        id: pc
        property var node: null
        readonly property var info: node ? sp.ports[node.name] : undefined
        visible: !!info
        Layout.fillWidth: true; Layout.leftMargin: 42
        spacing: 6
        Repeater {
            model: pc.info ? pc.info.ports : []
            delegate: Rectangle {
                id: ch
                required property var modelData
                readonly property bool on: pc.info && pc.info.active === modelData.name
                implicitWidth: chT.implicitWidth + 20; implicitHeight: 26
                radius: Theme.radius
                color: on ? Theme.accent : chMa.containsMouse ? Theme.panel2 : Theme.bg
                border.width: 1; border.color: on ? Theme.accent : chMa.containsMouse ? Theme.muted : Theme.line
                opacity: modelData.available || on ? 1 : 0.45
                scale: chMa.pressed ? Theme.press : 1
                Behavior on color { ColorAnimation { duration: Theme.fast } }
                Behavior on scale { NumberAnimation { duration: Theme.fast } }
                Txt { id: chT; anchors.centerIn: parent; text: ch.modelData.description + (ch.modelData.available ? "" : " · tidak terpasang")
                      font.pixelSize: Theme.small; font.bold: ch.on; color: ch.on ? Theme.onAccent : Theme.fg }
                MouseArea { id: chMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                            onClicked: if (!ch.on) sp.setPort(pc.node, ch.modelData.name) }
            }
        }
    }

    function label(n) {
        if (!n) return "-";
        const p = n.properties || {};
        return n.isStream ? (p["application.name"] || n.description || n.name)
                          : (n.description || n.nickname || n.name);
    }
    function sub(n) {
        const p = n.properties || {};
        if (n.isStream) return p["media.name"] || "";
        const api = p["device.api"] || "";
        const bus = p["api.bluez5.address"] || api === "bluez5" ? "bluetooth" : p["device.bus"] || api;
        return [p["device.form-factor"] || "", bus || ""].filter(x => x).join(" · ");
    }
    function pct(v) { return Math.round((v || 0) * 100) + "%"; }

    component Head: Txt { color: Theme.muted; font.pixelSize: Theme.small; font.letterSpacing: 1.5 }

    // Horizontal volume slider with an optional live peak bar underneath. Drag, click, or scroll.
    component VolSlider: Item {
        id: vs
        property real value: 0          // 0..max
        property real max: 1.0
        property bool muted: false
        property var peakNode: null     // show a live level meter for this node
        signal moved(real v)
        implicitHeight: 26
        readonly property real frac: Math.max(0, Math.min(1, value / max))

        Rectangle {
            id: track
            anchors.verticalCenter: parent.verticalCenter; anchors.verticalCenterOffset: vs.peakNode ? -3 : 0
            width: parent.width; height: 6
            radius: Theme.redacted ? 0 : 3
            color: Theme.panel2
            border.width: 1; border.color: Theme.line
            Rectangle {
                width: parent.width * vs.frac; height: parent.height
                radius: parent.radius
                color: vs.muted ? Theme.dim : Theme.accent
                Behavior on width { enabled: !drag.pressed; NumberAnimation { duration: Theme.fast; easing.type: Theme.ease } }
                Behavior on color { ColorAnimation { duration: Theme.fast } }
            }
        }
        Rectangle {
            id: knob
            width: 14; height: 14
            radius: Theme.redacted ? 0 : 7
            x: (vs.width - width) * vs.frac
            anchors.verticalCenter: track.verticalCenter
            color: drag.containsMouse || drag.pressed ? Theme.hi : Theme.fg
            border.width: 2; border.color: vs.muted ? Theme.dim : Theme.accent
            scale: drag.pressed ? 1.15 : 1
            Behavior on scale { NumberAnimation { duration: Theme.fast } }
            Behavior on x { enabled: !drag.pressed; NumberAnimation { duration: Theme.fast; easing.type: Theme.ease } }
        }
        // live level: thin bar under the track, falls back slowly
        PwNodePeakMonitor { id: peak; node: vs.peakNode; enabled: !!vs.peakNode && sp.active }
        Rectangle {
            visible: !!vs.peakNode
            anchors.top: track.bottom; anchors.topMargin: 4
            height: 2; radius: 1
            property real lvl: vs.muted ? 0 : Math.min(1, peak.peak)
            width: vs.width * lvl
            color: lvl > 0.9 ? Theme.danger : lvl > 0.7 ? Theme.warn : Theme.a(Theme.accent, 0.7)
            Behavior on width { NumberAnimation { duration: 90 } }
        }
        MouseArea {
            id: drag
            anchors.fill: parent; anchors.topMargin: -4; anchors.bottomMargin: -4
            hoverEnabled: true; cursorShape: Qt.PointingHandCursor
            function set(mx) { vs.moved(Math.max(0, Math.min(1, mx / width)) * vs.max); }
            onPressed: m => set(m.x)
            onPositionChanged: m => { if (pressed) set(m.x); }
            onWheel: w => vs.moved(Math.max(0, Math.min(vs.max, vs.value + (w.angleDelta.y > 0 ? 0.05 : -0.05))))
        }
    }

    // [mute] name --slider-- 63%
    component VolRow: RowLayout {
        id: vr
        property var node: null
        property string title: ""
        property string note: ""
        property bool meter: false
        Layout.fillWidth: true
        spacing: 12
        Rectangle {
            id: mb
            Layout.preferredWidth: 30; Layout.preferredHeight: 30
            radius: Theme.radius
            readonly property bool m: !!vr.node && !!vr.node.audio && vr.node.audio.muted
            color: m ? Theme.a(Theme.danger, 0.18) : mbMa.containsMouse ? Theme.panel2 : Theme.bg
            border.width: 1; border.color: m ? Theme.danger : mbMa.containsMouse ? Theme.muted : Theme.line
            scale: mbMa.pressed ? Theme.press : 1
            Behavior on color { ColorAnimation { duration: Theme.fast } }
            Behavior on scale { NumberAnimation { duration: Theme.fast } }
            Txt { anchors.centerIn: parent; text: mb.m ? "×" : (vr.node && vr.node.isSink && !vr.node.isStream ? "♪" : vr.node && !vr.node.isStream ? "◉" : "▸")
                  color: mb.m ? Theme.danger : Theme.fg; font.bold: true }
            MouseArea { id: mbMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                        onClicked: if (vr.node && vr.node.audio) vr.node.audio.muted = !vr.node.audio.muted }
        }
        Column {
            Layout.preferredWidth: 210
            spacing: 1
            Txt { width: parent.width; text: vr.title; color: Theme.fg; elide: Text.ElideRight }
            Txt { width: parent.width; visible: vr.note !== ""; text: vr.note; color: Theme.dim; font.pixelSize: Theme.small; elide: Text.ElideRight }
        }
        VolSlider {
            Layout.fillWidth: true
            value: vr.node && vr.node.audio ? vr.node.audio.volume : 0
            muted: !!vr.node && !!vr.node.audio && vr.node.audio.muted
            peakNode: vr.meter ? vr.node : null
            onMoved: v => { if (vr.node && vr.node.audio) { vr.node.audio.volume = v; if (v > 0 && vr.node.audio.muted) vr.node.audio.muted = false; } }
        }
        Txt {
            Layout.preferredWidth: 44; horizontalAlignment: Text.AlignRight
            text: vr.node && vr.node.audio ? (vr.node.audio.muted ? "bisu" : sp.pct(vr.node.audio.volume)) : "-"
            color: vr.node && vr.node.audio && vr.node.audio.muted ? Theme.danger : Theme.hi
            font.pixelSize: Theme.small; font.bold: true
        }
    }

    // selectable device row (radio)
    component DevRow: Rectangle {
        id: dr
        property var node: null
        property bool on: false
        signal picked()
        Layout.fillWidth: true
        implicitHeight: 40
        radius: Theme.radius
        color: on ? (Theme.redacted ? Theme.a(Theme.fg, 0.08) : Theme.a(Theme.accent, 0.07)) : drMa.containsMouse ? Theme.panel2 : "transparent"
        border.width: 1; border.color: on ? Theme.accent : drMa.containsMouse ? Theme.line : "transparent"
        scale: drMa.pressed ? Theme.press : 1
        Behavior on color { ColorAnimation { duration: Theme.fast } }
        Behavior on scale { NumberAnimation { duration: Theme.fast } }
        Rectangle {
            x: 12; anchors.verticalCenter: parent.verticalCenter
            width: 12; height: 12; radius: Theme.redacted ? 0 : 6
            color: "transparent"; border.width: 1; border.color: dr.on ? Theme.accent : Theme.muted
            Rectangle { anchors.centerIn: parent; width: dr.on ? 6 : 0; height: width; radius: Theme.redacted ? 0 : 3; color: Theme.accent
                        Behavior on width { NumberAnimation { duration: Theme.fast; easing.type: Theme.ease } } }
        }
        Column {
            x: 34; anchors.verticalCenter: parent.verticalCenter
            width: parent.width - 34 - 80
            Txt { width: parent.width; text: sp.label(dr.node); color: dr.on ? Theme.hi : Theme.fg; font.bold: dr.on; elide: Text.ElideRight }
            Txt { width: parent.width; visible: text !== ""; text: dr.node ? sp.sub(dr.node) : ""; color: Theme.dim; font.pixelSize: Theme.small; elide: Text.ElideRight }
        }
        Txt { anchors.right: parent.right; anchors.rightMargin: 12; anchors.verticalCenter: parent.verticalCenter
              text: dr.on ? "dipakai" : (dr.node && dr.node.audio ? sp.pct(dr.node.audio.volume) : "")
              color: dr.on ? Theme.accent : Theme.dim; font.pixelSize: Theme.small; font.bold: dr.on }
        MouseArea { id: drMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: dr.picked() }
    }

    Txt { text: "Suara"; font.bold: true; font.pixelSize: 18; color: Theme.hi }
    Txt { text: "Perangkat keluaran & masukan, volume, dan volume tiap aplikasi. Scroll di slider untuk ±5%."
          color: Theme.muted; font.pixelSize: Theme.small; Layout.bottomMargin: 8; Layout.fillWidth: true; wrapMode: Text.Wrap }
    Txt { visible: !Pipewire.ready; text: "menunggu PipeWire…"; color: Theme.dim }

    // ---- output ----
    Head { text: "KELUARAN"; Layout.topMargin: 4 }
    VolRow { node: sp.sink; title: sp.sink ? sp.label(sp.sink) : "tidak ada keluaran"; note: "volume utama"; meter: true }
    PortChips { node: sp.sink }
    Repeater {
        model: sp.sinks.length > 1 ? sp.sinks : []
        delegate: DevRow {
            required property var modelData
            node: modelData
            on: !!sp.sink && sp.sink.id === modelData.id
            onPicked: Pipewire.preferredDefaultAudioSink = modelData
        }
    }

    // ---- input ----
    Head { text: "MASUKAN"; Layout.topMargin: 14 }
    VolRow { node: sp.source; title: sp.source ? sp.label(sp.source) : "tidak ada mikrofon"; note: "bicara untuk tes level"; meter: true }
    PortChips { node: sp.source }
    Repeater {
        model: sp.sources.length > 1 ? sp.sources : []
        delegate: DevRow {
            required property var modelData
            node: modelData
            on: !!sp.source && sp.source.id === modelData.id
            onPicked: Pipewire.preferredDefaultAudioSource = modelData
        }
    }
    // who is listening: apps recording right now
    RowLayout {
        Layout.fillWidth: true; Layout.topMargin: 4
        spacing: 8
        Rectangle { width: 7; height: 7; radius: Theme.redacted ? 0 : 3.5
                    color: sp.recorders.length ? Theme.danger : Theme.ok
                    SequentialAnimation on opacity { running: sp.recorders.length > 0 && sp.active; loops: Animation.Infinite
                        NumberAnimation { to: 0.3; duration: 600 } NumberAnimation { to: 1; duration: 600 } } }
        Txt {
            Layout.fillWidth: true; wrapMode: Text.Wrap
            text: sp.recorders.length ? "sedang merekam audio: " + Array.from(new Set(sp.recorders.map(n => sp.label(n)))).join(", ")
                                      : "tidak ada aplikasi yang merekam"
            color: sp.recorders.length ? Theme.fg : Theme.muted; font.pixelSize: Theme.small
        }
    }

    // ---- per app ----
    Head { text: "APLIKASI"; Layout.topMargin: 14 }
    Txt { visible: sp.players.length === 0; text: "tidak ada aplikasi yang memutar suara"; color: Theme.dim; font.pixelSize: Theme.small }
    Repeater {
        model: sp.players
        delegate: VolRow {
            required property var modelData
            node: modelData
            title: sp.label(modelData)
            note: sp.sub(modelData)
        }
    }
    Item { Layout.preferredHeight: 8 }
}
