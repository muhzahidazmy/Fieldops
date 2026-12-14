import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import QtQuick
import QtQuick.Layouts

// RECON settings (Mod+Alt+S / control center). Pages: Tampilan, Layar, Suara, Daya, Jendela, Startup, Tentang.
// Startup manages XDG autostart via scripts/autostart.py (user overrides only; /etc untouched).
PanelWindow {
    id: sw
    anchors { top: true; bottom: true; left: true; right: true }
    exclusionMode: ExclusionMode.Ignore
    exclusiveZone: 0
    color: Theme.a(Theme.bg, 0.4 * t)
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "recon-settings"
    WlrLayershell.keyboardFocus: Ops.settingsOpen ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None
    BackgroundEffect.blurRegion: Region { item: win; radius: Theme.radius }

    property real t: Ops.settingsOpen ? 1 : 0
    Behavior on t { NumberAnimation { duration: Theme.med; easing.type: Theme.ease } }
    visible: Ops.settingsOpen || t > 0.001

    property string page: "look"
    property string repoDir: ""
    onPageChanged: Ops.settingsPageName = page
    property var auto: ({ entries: [], niri: [] })

    // ---- displays (scripts/outputs.py) ----
    readonly property string outScript: Quickshell.shellDir + "/scripts/outputs.py"
    property var outs: []
    property string outSel: ""
    property var draft: ({})            // desired state for outSel
    property var snapshot: null         // {name, state} to revert to while confirming
    property int confirmLeft: 0
    property string outBusy: ""
    readonly property var selOut: outs.find(o => o.name === outSel) || null
    function loadOuts() { if (!outList.running) outList.running = true; }
    function stateOf(o) { return { enabled: o.enabled, mode: o.mode, scale: o.scale, transform: o.transform, x: o.x, y: o.y, vrr: o.vrr }; }
    function selectOut(name) { outSel = name; const o = outs.find(x => x.name === name); if (o) draft = stateOf(o); }
    function setDraft(k, v) { const d = Object.assign({}, draft); d[k] = v; draft = d; }
    function draftDirty() { return !!selOut && JSON.stringify(stateOf(selOut)) !== JSON.stringify(draft); }
    function outRun(label, args, after) {
        outBusy = label;
        const p = outC.createObject(sw, { command: ["python3", "-I", outScript].concat(args), label: label, after: after || "" });
        p.running = true;
    }
    function applyDraft() {
        if (!selOut) return;
        snapshot = { name: selOut.name, state: stateOf(selOut) };
        outRun("terapkan", ["apply", selOut.name, JSON.stringify(draft)], "confirm");
    }
    function keepChanges() { confirmTimer.stop(); confirmLeft = 0; snapshot = null; outRun("simpan", ["save"], "saved"); }
    function revertChanges() {
        confirmTimer.stop(); confirmLeft = 0;
        if (snapshot) outRun("kembalikan", ["apply", snapshot.name, JSON.stringify(snapshot.state)], "reverted");
        snapshot = null;
    }
    // logical size of an output for a given draft (mode / scale, rotated)
    function logical(o, d) {
        const m = (d.mode || o.mode || "").match(/^(\d+)x(\d+)/);
        let w = m ? +m[1] : o.lw, h = m ? +m[2] : o.lh;
        if (d.transform === "90" || d.transform === "270" || d.transform === "flipped-90" || d.transform === "flipped-270") { const t = w; w = h; h = t; }
        return { w: Math.round(w / (d.scale || 1)), h: Math.round(h / (d.scale || 1)) };
    }
    Process {
        id: outList
        command: ["python3", "-I", sw.outScript, "list"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const d = JSON.parse(text); if (!d.ok) return;
                    sw.outs = d.outputs;
                    if (!sw.outs.find(o => o.name === sw.outSel)) { const on = sw.outs.find(o => o.enabled) || sw.outs[0]; if (on) sw.selectOut(on.name); }
                    else if (!sw.confirmLeft) sw.selectOut(sw.outSel);
                } catch (e) {}
            }
        }
    }
    Component {
        id: outC
        Process {
            id: op
            property string label: ""
            property string after: ""
            stdout: StdioCollector {
                onStreamFinished: {
                    let d = { ok: false, error: "tidak ada jawaban" };
                    try { d = JSON.parse(text); } catch (e) {}
                    sw.outBusy = "";
                    if (!d.ok) { Notifs.push("Layar gagal", op.label + " · " + (d.error || ""), true); if (op.after === "confirm") sw.snapshot = null; }
                    else if (op.after === "confirm") { sw.confirmLeft = 15; confirmTimer.restart(); }
                    else if (op.after === "saved") Notifs.push("Layar disimpan", "pengaturan layar dipakai juga setelah restart", false);
                    else if (op.after === "reverted") Notifs.push("Layar dikembalikan", "pengaturan sebelumnya dipulihkan", false);
                    sw.loadOuts(); op.destroy();
                }
            }
        }
    }
    Timer {
        id: confirmTimer
        interval: 1000; repeat: true
        onTriggered: { sw.confirmLeft--; if (sw.confirmLeft <= 0) sw.revertChanges(); }
    }
    property bool picking: false
    property string busy: ""
    readonly property string script: Quickshell.shellDir + "/scripts/autostart.py"

    Connections { target: Ops; function onSettingsPageRequested(page) { sw.page = page; sw.picking = false; } }
    onVisibleChanged: if (visible) { loadAuto(); loadOuts(); win.forceActiveFocus(); } else picking = false

    function loadAuto() { if (!autoList.running) autoList.running = true; }
    function autoAct(label, args) {
        busy = label;
        const p = actC.createObject(sw, { command: ["python3", "-I", script].concat(args), label: label });
        p.running = true;
    }
    Process {
        id: autoList
        command: ["python3", "-I", sw.script, "list"]
        stdout: StdioCollector { onStreamFinished: { try { const d = JSON.parse(text); if (d.ok) sw.auto = d; } catch (e) {} } }
    }
    Component {
        id: actC
        Process {
            id: ap
            property string label: ""
            stdout: StdioCollector {
                onStreamFinished: {
                    let d = { ok: false, error: "tidak ada jawaban" };
                    try { d = JSON.parse(text); } catch (e) {}
                    if (!d.ok) Notifs.push("Startup gagal", ap.label + " · " + (d.error || ""), true);
                    sw.busy = ""; sw.loadAuto(); ap.destroy();
                }
            }
        }
    }

    MouseArea { anchors.fill: parent; onClicked: Ops.settingsOpen = false }

    component Head: Txt { color: Theme.muted; font.pixelSize: Theme.small; font.letterSpacing: 1.5 }
    component Chip: Rectangle {
        id: ch
        property string text: ""
        property bool on: false
        property bool dim: false
        signal clicked()
        implicitWidth: chTxt.implicitWidth + 20; implicitHeight: 28
        radius: Theme.radius
        color: on ? Theme.accent : chMa.containsMouse ? Theme.panel2 : Theme.bg
        border.width: 1; border.color: on ? Theme.accent : chMa.containsMouse ? Theme.muted : Theme.line
        opacity: dim ? 0.45 : 1
        scale: chMa.pressed ? Theme.press : 1
        Behavior on color { ColorAnimation { duration: Theme.fast } }
        Behavior on scale { NumberAnimation { duration: Theme.fast } }
        Txt { id: chTxt; anchors.centerIn: parent; text: ch.text; font.pixelSize: Theme.small; font.bold: ch.on; color: ch.on ? Theme.onAccent : Theme.fg }
        MouseArea { id: chMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: ch.clicked() }
    }
    component SettingRow: Item {
        id: sr
        property string label: ""
        property string hint: ""
        default property alias control: slot.data
        Layout.fillWidth: true
        implicitHeight: Math.max(44, col.implicitHeight + 16)
        Column {
            id: col
            anchors { left: parent.left; right: slot.left; rightMargin: 12; verticalCenter: parent.verticalCenter }
            spacing: 2
            Txt { width: parent.width; text: sr.label; color: Theme.fg }
            Txt { width: parent.width; visible: sr.hint !== ""; text: sr.hint; color: Theme.muted; font.pixelSize: Theme.small; wrapMode: Text.Wrap }
        }
        Item { id: slot; anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter; width: childrenRect.width; height: childrenRect.height }
        Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: Theme.line; opacity: 0.6 }
    }

    Rectangle {
        id: win
        width: Math.min(820, sw.width - 64)
        height: Math.min(580, sw.height - 64)
        anchors.centerIn: parent
        color: Theme.glassPanel
        radius: Theme.radius
        border.width: 1; border.color: Theme.line
        opacity: sw.t
        scale: 0.97 + 0.03 * sw.t
        focus: true
        Keys.onEscapePressed: { if (sw.picking) sw.picking = false; else Ops.settingsOpen = false; }
        MouseArea { anchors.fill: parent }

        Rectangle { width: 18; height: Theme.ring + 1; color: Theme.accent }
        Rectangle { width: Theme.ring + 1; height: 18; color: Theme.accent }

        // ---- sidebar ----
        Rectangle {
            id: side
            width: 190; height: parent.height
            color: Theme.a(Theme.bg, 0.5)
            radius: Theme.radius
            Rectangle { anchors.right: parent.right; width: 1; height: parent.height; color: Theme.line }

            Column {
                x: 14; y: 18; width: parent.width - 28
                spacing: 4
                Txt { text: Theme.redacted ? "§ SETELAN" : "SETELAN"; font.bold: true; font.letterSpacing: 2; color: Theme.hi; bottomPadding: 14 }
                Repeater {
                    model: [["look", "Tampilan", "01"], ["display", "Layar", "02"], ["sound", "Suara", "03"], ["bluetooth", "Bluetooth", "04"], ["power", "Daya", "05"], ["guard", "Jaga", "06"], ["window", "Jendela", "07"], ["startup", "Startup", "08"], ["about", "Tentang", "09"]]
                    delegate: Rectangle {
                        id: nav
                        required property var modelData
                        readonly property bool on: sw.page === modelData[0]
                        width: parent.width; height: 34
                        radius: Theme.radius
                        color: on ? (Theme.redacted ? Theme.fg : Theme.panel2) : navMa.containsMouse ? Theme.a(Theme.panel2, 0.6) : "transparent"
                        Behavior on color { ColorAnimation { duration: Theme.fast } }
                        Rectangle { width: 3; height: nav.on ? parent.height : 0; color: Theme.accent; anchors.verticalCenter: parent.verticalCenter
                                    Behavior on height { NumberAnimation { duration: Theme.med; easing.type: Theme.ease } } }
                        Txt { x: 14; anchors.verticalCenter: parent.verticalCenter; text: nav.modelData[2]; font.pixelSize: Theme.small; color: nav.on ? Theme.accent : Theme.dim }
                        Txt { x: 44; anchors.verticalCenter: parent.verticalCenter; text: nav.modelData[1]; font.bold: nav.on
                              color: nav.on ? (Theme.redacted ? Theme.bg : Theme.hi) : Theme.fg }
                        MouseArea { id: navMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: { sw.page = nav.modelData[0]; sw.picking = false; } }
                    }
                }
            }
            Txt { x: 16; anchors.bottom: parent.bottom; anchors.bottomMargin: 14; text: "esc tutup"; color: Theme.dim; font.pixelSize: Theme.small }
        }

        // ---- pages ----
        Flickable {
            id: content
            anchors { left: side.right; right: parent.right; top: parent.top; bottom: parent.bottom; margins: 22 }
            contentHeight: pageCol.implicitHeight
            clip: true; boundsBehavior: Flickable.StopAtBounds

            ColumnLayout {
                id: pageCol
                width: content.width
                spacing: 6
                // slide each page in
                property real dx: 0
                transform: Translate { x: pageCol.dx }
                Connections { target: sw; function onPageChanged() { pageSlide.restart(); content.contentY = 0; } }
                SequentialAnimation {
                    id: pageSlide
                    PropertyAction { target: pageCol; property: "opacity"; value: 0 }
                    PropertyAction { target: pageCol; property: "dx"; value: 14 }
                    ParallelAnimation {
                        NumberAnimation { target: pageCol; property: "opacity"; to: 1; duration: Theme.med; easing.type: Theme.ease }
                        NumberAnimation { target: pageCol; property: "dx"; to: 0; duration: Theme.med; easing.type: Theme.ease }
                    }
                }

                // ===== Tampilan =====
                Txt { visible: sw.page === "look"; text: "Tampilan"; font.bold: true; font.pixelSize: 18; color: Theme.hi }
                Txt { visible: sw.page === "look"; text: "Tema berlaku untuk niri, bar, terminal, GTK, lock & login screen."; color: Theme.muted; font.pixelSize: Theme.small; Layout.bottomMargin: 10 }
                RowLayout {
                    visible: sw.page === "look"
                    Layout.fillWidth: true; spacing: 12
                    Repeater {
                        model: [["recon", "RECON", "konsol operasi · lime", "#0A0C0B", "#B8F35A", "#2A332E", 4], ["redacted", "REDACTED", "berkas rahasia · merah", "#141110", "#E5322D", "#3A322D", 0]]
                        delegate: Rectangle {
                            id: card
                            required property var modelData
                            readonly property bool on: Ops.theme === modelData[0]
                            Layout.fillWidth: true; height: 130
                            radius: Theme.radius
                            color: modelData[3]
                            border.width: on ? 2 : 1; border.color: on ? modelData[4] : (cardMa.containsMouse ? Theme.muted : modelData[5])
                            scale: cardMa.pressed ? Theme.press : 1
                            Behavior on scale { NumberAnimation { duration: Theme.fast } }
                            // mini preview: bar + two windows
                            Rectangle { x: 12; y: 12; width: parent.width - 24; height: 6; color: card.modelData[5] }
                            Rectangle { x: 12; y: 26; width: (parent.width - 30) * 0.6; height: 50; color: "transparent"; border.width: card.modelData[0] === "redacted" ? 2 : 1; border.color: card.modelData[4]; radius: card.modelData[6] }
                            Rectangle { x: 18 + (parent.width - 30) * 0.6; y: 26; width: (parent.width - 30) * 0.4; height: 50; color: "transparent"; border.width: 1; border.color: card.modelData[5]; radius: card.modelData[6] }
                            Txt { x: 12; y: 86; text: card.modelData[1]; font.bold: true; color: card.modelData[0] === "redacted" ? "#E8E2D6" : "#D7DED9" }
                            Txt { x: 12; y: 104; text: card.modelData[2]; font.pixelSize: Theme.small; color: card.modelData[0] === "redacted" ? "#A89C8E" : "#8A978F" }
                            Txt { anchors.right: parent.right; anchors.rightMargin: 12; anchors.top: parent.top; anchors.topMargin: 84; visible: card.on; text: "aktif"; color: card.modelData[4]; font.pixelSize: Theme.small; font.bold: true }
                            MouseArea { id: cardMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: Ops.requestTheme(card.modelData[0]) }
                        }
                    }
                }
                SettingRow { visible: sw.page === "look"; Layout.topMargin: 10; label: "Animasi"; hint: "transisi, hover, focus lock, animasi buka/tutup panel"
                             Toggle { on: Ops.motion; onToggled: Ops.setMotion(!Ops.motion) } }
                SettingRow { visible: sw.page === "look"; label: "Jangan ganggu"; hint: "notifikasi biasa disembunyikan, yang kritis tetap muncul"
                             Toggle { on: Ops.dnd; onToggled: Ops.dnd = !Ops.dnd } }

                // ===== Suara =====
                SoundPage { visible: sw.page === "sound"; Layout.fillWidth: true }

                // ===== Bluetooth =====
                BluetoothPage { visible: sw.page === "bluetooth"; Layout.fillWidth: true }

                // ===== Daya =====
                PowerPage { visible: sw.page === "power"; Layout.fillWidth: true }

                // ===== Jaga =====
                GuardPage { visible: sw.page === "guard"; Layout.fillWidth: true }

                // ===== Jendela =====
                Txt { visible: sw.page === "window"; text: "Jendela"; font.bold: true; font.pixelSize: 18; color: Theme.hi }
                Txt { visible: sw.page === "window"; text: "Perilaku jendela niri."; color: Theme.muted; font.pixelSize: Theme.small; Layout.bottomMargin: 10 }
                SettingRow { visible: sw.page === "window"; label: "Floating global"; hint: "semua jendela baru melayang; mematikan menyusun ulang jendela ke tiling"
                             Toggle { on: Ops.floating; onToggled: Ops.setFloating(!Ops.floating) } }
                SettingRow { visible: sw.page === "window"; label: "Widget desktop ke depan"; hint: "Mod+Shift+M"
                             Toggle { on: Ops.monOpen; onToggled: Ops.monOpen = !Ops.monOpen } }
                SettingRow { visible: sw.page === "window"; label: "Alt+Tab"; hint: "switcher RECON · cadangan niri di Mod+Alt+Tab"
                             Txt { text: "aktif"; color: Theme.accent; font.pixelSize: Theme.small } }

                // ===== Layar =====
                Txt { visible: sw.page === "display"; text: "Layar"; font.bold: true; font.pixelSize: 18; color: Theme.hi }
                Txt { visible: sw.page === "display"; text: "Resolusi, refresh, skala, rotasi dan posisi tiap monitor. Perubahan dicoba dulu 15 detik."; color: Theme.muted; font.pixelSize: Theme.small; Layout.bottomMargin: 8; Layout.fillWidth: true; wrapMode: Text.Wrap }

                // Night mode (global, above the per-monitor settings)
                NightSection { visible: sw.page === "display"; Layout.fillWidth: true; Layout.bottomMargin: 10 }

                // Arrangement map
                Rectangle {
                    id: map
                    visible: sw.page === "display"
                    Layout.fillWidth: true; implicitHeight: 150
                    color: Theme.a(Theme.bg, 0.6); radius: Theme.radius
                    border.width: 1; border.color: Theme.line
                    readonly property var on: sw.outs.filter(o => o.enabled)
                    readonly property var off: sw.outs.filter(o => !o.enabled)
                    readonly property real minX: Math.min.apply(null, on.map(o => o.x).concat([0]))
                    readonly property real minY: Math.min.apply(null, on.map(o => o.y).concat([0]))
                    readonly property real maxX: Math.max.apply(null, on.map(o => o.x + o.lw).concat([1]))
                    readonly property real maxY: Math.max.apply(null, on.map(o => o.y + o.lh).concat([1]))
                    readonly property real k: Math.min((width - 40 - off.length * 110) / Math.max(1, maxX - minX), (height - 30) / Math.max(1, maxY - minY))
                    Repeater {
                        model: map.on
                        delegate: Rectangle {
                            required property var modelData
                            readonly property bool sel: modelData.name === sw.outSel
                            x: 20 + (modelData.x - map.minX) * map.k
                            y: 15 + (modelData.y - map.minY) * map.k
                            width: Math.max(40, modelData.lw * map.k - 4); height: Math.max(26, modelData.lh * map.k - 4)
                            radius: Theme.radius
                            color: sel ? Theme.a(Theme.accent, 0.18) : Theme.panel2
                            border.width: sel ? 2 : 1; border.color: sel ? Theme.accent : Theme.line
                            Behavior on x { NumberAnimation { duration: Theme.med; easing.type: Theme.ease } }
                            Behavior on width { NumberAnimation { duration: Theme.med; easing.type: Theme.ease } }
                            Column {
                                anchors.centerIn: parent
                                Txt { anchors.horizontalCenter: parent.horizontalCenter; text: modelData.name; font.bold: true; font.pixelSize: Theme.small; color: parent.parent.sel ? Theme.hi : Theme.fg }
                                Txt { anchors.horizontalCenter: parent.horizontalCenter; text: modelData.mode.replace(/\.\d+$/, "") + "Hz"; font.pixelSize: Theme.small; color: Theme.muted }
                            }
                            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: sw.selectOut(modelData.name) }
                        }
                    }
                    Column {
                        anchors { right: parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter }
                        spacing: 6
                        Repeater {
                            model: map.off
                            delegate: Rectangle {
                                required property var modelData
                                readonly property bool sel: modelData.name === sw.outSel
                                width: 96; height: 40; radius: Theme.radius
                                color: "transparent"
                                border.width: sel ? 2 : 1; border.color: sel ? Theme.accent : Theme.line
                                opacity: 0.7
                                Column { anchors.centerIn: parent
                                    Txt { anchors.horizontalCenter: parent.horizontalCenter; text: modelData.name; font.pixelSize: Theme.small }
                                    Txt { anchors.horizontalCenter: parent.horizontalCenter; text: "mati"; font.pixelSize: Theme.small; color: Theme.dim } }
                                MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: sw.selectOut(modelData.name) }
                            }
                        }
                    }
                }

                // Selected output controls
                Txt { visible: sw.page === "display" && !!sw.selOut; Layout.topMargin: 8; text: sw.selOut ? sw.selOut.label + "  ·  " + sw.selOut.name : ""; color: Theme.hi; font.bold: true }
                SettingRow {
                    visible: sw.page === "display" && !!sw.selOut
                    label: "Nyala"; hint: "layar terakhir yang menyala tidak bisa dimatikan"
                    Toggle { on: !!sw.draft.enabled; onToggled: sw.setDraft("enabled", !sw.draft.enabled) }
                }
                Head { visible: sw.page === "display" && !!sw.selOut && !!sw.draft.enabled; text: "RESOLUSI"; Layout.topMargin: 6 }
                Flow {
                    visible: sw.page === "display" && !!sw.selOut && !!sw.draft.enabled
                    Layout.fillWidth: true; spacing: 6
                    Repeater {
                        model: {
                            if (!sw.selOut) return [];
                            const seen = {}, out = [];
                            sw.selOut.modes.forEach(m => { const k = m.w + "x" + m.h; if (!seen[k]) { seen[k] = 1; out.push({ k: k, px: m.w * m.h, pref: m.preferred }); } });
                            return out.sort((a, b) => b.px - a.px).slice(0, 10);
                        }
                        delegate: Chip {
                            required property var modelData
                            text: modelData.k + (modelData.pref ? " ★" : "")
                            on: (sw.draft.mode || "").startsWith(modelData.k + "@")
                            onClicked: {
                                const ms = sw.selOut.modes.filter(m => (m.w + "x" + m.h) === modelData.k).sort((a, b) => b.hz - a.hz);
                                if (ms.length) sw.setDraft("mode", ms[0].id);
                            }
                        }
                    }
                }
                Head { visible: sw.page === "display" && !!sw.selOut && !!sw.draft.enabled; text: "REFRESH"; Layout.topMargin: 6 }
                Flow {
                    visible: sw.page === "display" && !!sw.selOut && !!sw.draft.enabled
                    Layout.fillWidth: true; spacing: 6
                    Repeater {
                        model: {
                            if (!sw.selOut || !sw.draft.mode) return [];
                            const res = sw.draft.mode.split("@")[0];
                            return sw.selOut.modes.filter(m => (m.w + "x" + m.h) === res).sort((a, b) => b.hz - a.hz);
                        }
                        delegate: Chip { required property var modelData; text: modelData.hz + " Hz"; on: sw.draft.mode === modelData.id; onClicked: sw.setDraft("mode", modelData.id) }
                    }
                }
                Head { visible: sw.page === "display" && !!sw.selOut && !!sw.draft.enabled; text: "SKALA"; Layout.topMargin: 6 }
                Flow {
                    visible: sw.page === "display" && !!sw.selOut && !!sw.draft.enabled
                    Layout.fillWidth: true; spacing: 6
                    Repeater {
                        model: [1, 1.25, 1.5, 1.75, 2]
                        delegate: Chip { required property var modelData; text: Math.round(modelData * 100) + "%"; on: Math.abs((sw.draft.scale || 1) - modelData) < 0.01; onClicked: sw.setDraft("scale", modelData) }
                    }
                }
                Head { visible: sw.page === "display" && !!sw.selOut && !!sw.draft.enabled; text: "ROTASI"; Layout.topMargin: 6 }
                Flow {
                    visible: sw.page === "display" && !!sw.selOut && !!sw.draft.enabled
                    Layout.fillWidth: true; spacing: 6
                    Repeater {
                        model: [["normal", "normal"], ["90", "90°"], ["180", "180°"], ["270", "270°"]]
                        delegate: Chip { required property var modelData; text: modelData[1]; on: sw.draft.transform === modelData[0]; onClicked: sw.setDraft("transform", modelData[0]) }
                    }
                }
                Head { visible: sw.page === "display" && !!sw.selOut && !!sw.draft.enabled && sw.outs.filter(o => o.enabled && o.name !== sw.outSel).length > 0; text: "POSISI"; Layout.topMargin: 6 }
                Flow {
                    visible: sw.page === "display" && !!sw.selOut && !!sw.draft.enabled
                    Layout.fillWidth: true; spacing: 6
                    Repeater {
                        model: {
                            if (!sw.selOut) return [];
                            const me = sw.logical(sw.selOut, sw.draft), out = [];
                            sw.outs.filter(o => o.enabled && o.name !== sw.outSel).forEach(o => {
                                out.push({ t: "kanan " + o.name, x: o.x + o.lw, y: o.y });
                                out.push({ t: "kiri " + o.name, x: o.x - me.w, y: o.y });
                                out.push({ t: "atas " + o.name, x: o.x, y: o.y - me.h });
                                out.push({ t: "bawah " + o.name, x: o.x, y: o.y + o.lh });
                            });
                            return out;
                        }
                        delegate: Chip {
                            required property var modelData
                            text: modelData.t
                            on: sw.draft.x === modelData.x && sw.draft.y === modelData.y
                            onClicked: { const d = Object.assign({}, sw.draft); d.x = modelData.x; d.y = modelData.y; sw.draft = d; }
                        }
                    }
                }
                SettingRow {
                    visible: sw.page === "display" && !!sw.selOut && !!sw.draft.enabled && !!sw.selOut.vrr_supported
                    label: "VRR / adaptive sync"; hint: "refresh rate menyesuaikan konten (game, video)"
                    Toggle { on: !!sw.draft.vrr; onToggled: sw.setDraft("vrr", !sw.draft.vrr) }
                }

                // Apply / confirm bar
                Rectangle {
                    visible: sw.page === "display" && !!sw.selOut
                    Layout.fillWidth: true; Layout.topMargin: 12
                    implicitHeight: 46
                    radius: Theme.radius
                    color: sw.confirmLeft > 0 ? Theme.a(Theme.warn, 0.14) : "transparent"
                    border.width: sw.confirmLeft > 0 ? 1 : 0; border.color: Theme.warn
                    Rectangle {   // countdown
                        visible: sw.confirmLeft > 0
                        anchors.bottom: parent.bottom
                        height: 2; color: Theme.warn
                        width: parent.width * sw.confirmLeft / 15
                        Behavior on width { NumberAnimation { duration: 1000 } }
                    }
                    Txt {
                        x: 12; anchors.verticalCenter: parent.verticalCenter
                        text: sw.confirmLeft > 0 ? "Pertahankan perubahan? Kembali otomatis dalam " + sw.confirmLeft + " detik"
                             : sw.outBusy ? sw.outBusy + "…" : sw.draftDirty() ? "Ada perubahan yang belum diterapkan" : "Tidak ada perubahan"
                        color: sw.confirmLeft > 0 ? Theme.warn : Theme.muted; font.pixelSize: Theme.small
                    }
                    Row {
                        anchors { right: parent.right; rightMargin: 8; verticalCenter: parent.verticalCenter }
                        spacing: 8
                        Btn { visible: sw.confirmLeft > 0; width: 120; text: "kembalikan"; onClicked: sw.revertChanges() }
                        Btn { visible: sw.confirmLeft > 0; width: 120; text: "pertahankan"; primary: true; onClicked: sw.keepChanges() }
                        Btn { visible: sw.confirmLeft === 0 && sw.draftDirty(); width: 90; text: "reset"; onClicked: sw.selectOut(sw.outSel) }
                        Btn { visible: sw.confirmLeft === 0; width: 110; text: "terapkan"; primary: sw.draftDirty(); opacity: sw.draftDirty() && !sw.outBusy ? 1 : 0.5
                              onClicked: if (sw.draftDirty() && !sw.outBusy) sw.applyDraft() }
                    }
                }

                // ===== Startup =====
                RowLayout {
                    visible: sw.page === "startup"
                    Layout.fillWidth: true
                    Column {
                        Layout.fillWidth: true
                        Layout.rightMargin: 12
                        Txt { width: parent.width; text: "Startup Applications"; font.bold: true; font.pixelSize: 18; color: Theme.hi }
                        Txt { width: parent.width; wrapMode: Text.Wrap; text: "Dijalankan otomatis saat login (XDG autostart). Berlaku di login berikutnya."; color: Theme.muted; font.pixelSize: Theme.small }
                    }
                    Btn { implicitWidth: 150; text: sw.picking ? "batal" : "+ tambah aplikasi"; primary: !sw.picking; onClicked: { sw.picking = !sw.picking; if (sw.picking) Qt.callLater(() => appQuery.forceActiveFocus()); } }
                }

                // App picker
                Rectangle {
                    visible: sw.page === "startup" && sw.picking
                    Layout.fillWidth: true; Layout.topMargin: 8
                    implicitHeight: pickCol.implicitHeight + 20
                    color: Theme.a(Theme.bg, 0.6); radius: Theme.radius
                    border.width: 1; border.color: Theme.accent
                    Column {
                        id: pickCol
                        x: 10; y: 10; width: parent.width - 20; spacing: 6
                        Rectangle {
                            width: parent.width; height: 30; radius: Theme.radius
                            color: Theme.bg; border.width: 1; border.color: appQuery.activeFocus ? Theme.accent : Theme.line
                            TextInput {
                                id: appQuery
                                anchors { fill: parent; leftMargin: 10; rightMargin: 10 }
                                verticalAlignment: TextInput.AlignVCenter
                                color: Theme.hi; font.family: Theme.font; font.pixelSize: Theme.size; clip: true
                                Keys.onEscapePressed: sw.picking = false
                                Txt { visible: !appQuery.text; text: "cari aplikasi…"; color: Theme.dim; anchors.verticalCenter: parent.verticalCenter }
                            }
                        }
                        Repeater {
                            model: {
                                const q = appQuery.text.toLowerCase();
                                const have = sw.auto.entries.map(e => e.id);
                                return DesktopEntries.applications.values
                                    .filter(a => !a.noDisplay && have.indexOf(a.id + ".desktop") < 0 && (!q || (a.name + " " + a.id).toLowerCase().includes(q)))
                                    .sort((x, y) => x.name.localeCompare(y.name)).slice(0, 8);
                            }
                            delegate: Rectangle {
                                id: pr
                                required property var modelData
                                width: pickCol.width; height: 34; radius: Theme.radius
                                color: prMa.containsMouse ? Theme.panel2 : "transparent"
                                Image { x: 8; anchors.verticalCenter: parent.verticalCenter; width: 20; height: 20; sourceSize: Qt.size(40, 40)
                                        source: Quickshell.iconPath(pr.modelData.icon, "application-x-executable") }
                                Txt { x: 38; anchors.verticalCenter: parent.verticalCenter; width: parent.width - 120; text: pr.modelData.name; textFormat: Text.PlainText }
                                Txt { anchors.right: parent.right; anchors.rightMargin: 10; anchors.verticalCenter: parent.verticalCenter; text: prMa.containsMouse ? "tambah" : ""; color: Theme.accent; font.pixelSize: Theme.small }
                                MouseArea { id: prMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                            onClicked: { sw.picking = false; appQuery.text = ""; sw.autoAct(pr.modelData.name, ["add", pr.modelData.id + ".desktop"]); } }
                            }
                        }
                    }
                }

                Head { visible: sw.page === "startup"; text: "AUTOSTART"; Layout.topMargin: 10 }
                Repeater {
                    model: sw.page === "startup" ? sw.auto.entries : []
                    delegate: Item {
                        id: ar
                        required property var modelData
                        Layout.fillWidth: true
                        implicitHeight: 48
                        opacity: modelData.applies ? 1 : 0.5
                        Image {
                            x: 0; anchors.verticalCenter: parent.verticalCenter; width: 22; height: 22; sourceSize: Qt.size(44, 44)
                            source: Quickshell.iconPath(ar.modelData.icon || "application-x-executable", "application-x-executable")
                        }
                        Column {
                            x: 34; anchors.verticalCenter: parent.verticalCenter
                            width: parent.width - 34 - 150
                            spacing: 1
                            Txt { width: parent.width; text: ar.modelData.name; textFormat: Text.PlainText; color: Theme.fg }
                            Txt { width: parent.width; text: ar.modelData.reason || ar.modelData.exec; textFormat: Text.PlainText
                                  color: ar.modelData.reason ? Theme.warn : Theme.dim; font.pixelSize: Theme.small }
                        }
                        Row {
                            anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                            spacing: 10
                            Txt {
                                anchors.verticalCenter: parent.verticalCenter
                                text: ar.modelData.source === "user" ? "kamu" : ar.modelData.source === "override" ? "diubah" : "sistem"
                                color: ar.modelData.source === "system" ? Theme.dim : Theme.net; font.pixelSize: Theme.small
                            }
                            Txt {
                                visible: ar.modelData.source === "user"
                                anchors.verticalCenter: parent.verticalCenter
                                text: "✕"; color: rmMa.containsMouse ? Theme.danger : Theme.dim
                                MouseArea { id: rmMa; anchors.fill: parent; anchors.margins: -6; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                            onClicked: sw.autoAct(ar.modelData.name, ["remove", ar.modelData.id]) }
                            }
                            Toggle {
                                anchors.verticalCenter: parent.verticalCenter
                                on: ar.modelData.enabled
                                busy: sw.busy === ar.modelData.name
                                onToggled: sw.autoAct(ar.modelData.name, ["set", ar.modelData.id, ar.modelData.enabled ? "off" : "on"])
                            }
                        }
                        Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: Theme.line; opacity: 0.5 }
                    }
                }
                Head { visible: sw.page === "startup" && sw.auto.niri.length > 0; text: "NIRI · spawn-at-startup (baca saja)"; Layout.topMargin: 14 }
                Repeater {
                    model: sw.page === "startup" ? sw.auto.niri : []
                    delegate: RowLayout {
                        required property var modelData
                        Layout.fillWidth: true
                        Txt { text: "▸"; color: Theme.accent }
                        Txt { text: modelData.cmd; Layout.fillWidth: true; textFormat: Text.PlainText; color: Theme.fg; font.pixelSize: Theme.small }
                        Txt { text: modelData.file; color: Theme.dim; font.pixelSize: Theme.small }
                    }
                }

                // ===== Tentang =====
                // where this Fieldops checkout lives (the shell folder is a symlink into it)
                Process {
                    running: sw.page === "about" && !sw.repoDir
                    command: ["sh", "-c", 'd=$(readlink -f "$1/../.."); case "$d" in "$HOME"*) d="~${d#"$HOME"}";; esac; printf "%s" "$d"', "sh", Quickshell.shellDir]
                    stdout: StdioCollector { onStreamFinished: sw.repoDir = text.trim() }
                }
                Txt { visible: sw.page === "about"; text: "Tentang"; font.bold: true; font.pixelSize: 18; color: Theme.hi }
                Txt { visible: sw.page === "about"; text: "Fieldops: desktop pentester untuk niri · tema RECON / REDACTED · monitor Jaga."; color: Theme.muted; font.pixelSize: Theme.small; Layout.bottomMargin: 10 }
                Repeater {
                    model: sw.page === "about" ? [
                        ["Tema aktif", Theme.name], ["Compositor", "niri"], ["Shell", "Quickshell · qs -c recon"],
                        ["Host", Sysmon.host], ["Uptime", Sysmon.dur(Sysmon.uptime)],
                        ["Engagement", (Ops.op || "-") + (Ops.target ? " · tgt " + Ops.target : "")],
                        ["Folder", sw.repoDir || "…"],
                        ["Shortcut", "Mod+F1 daftar · Mod+V clipboard · Super+X daya · Alt+Tab pindah"]
                    ] : []
                    delegate: SettingRow {
                        required property var modelData
                        label: modelData[0]
                        Txt { text: modelData[1]; color: Theme.hi; font.pixelSize: Theme.small }
                    }
                }
            }
        }
    }
}
