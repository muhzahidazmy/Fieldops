import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import QtQuick
import "calc.js" as C

// Calculator + currency converter (Mod+Alt+K, or the keyboard's Calculator key).
// Live result as you type; Enter copies it (plain number) and keeps it as `ans`;
// Shift+Enter copies the formatted text; ↑/↓ walk the history; Esc closes.
// Currency: "100 usd", "100 usd to idr", "rp 50rb ke usd", "$20 in eur". Rates: scripts/rates.py (12 h cache).
PanelWindow {
    id: cw
    anchors { top: true; bottom: true; left: true; right: true }
    exclusionMode: ExclusionMode.Ignore
    exclusiveZone: 0
    color: "transparent"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "recon-calc"
    WlrLayershell.keyboardFocus: open ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    BackgroundEffect.blurRegion: Region { item: panel; radius: Theme.radius }

    property bool open: false
    property real t: open ? 1 : 0
    Behavior on t { NumberAnimation { duration: Theme.med; easing.type: Theme.ease } }
    visible: open || t > 0.001

    property var rates: null
    property string ratesInfo: ""
    property bool ratesBusy: false
    property real ans: 0
    property var history: []           // [{q, text, raw}]
    property int hIdx: -1              // ↑/↓ position in history, -1 = editing
    property string flash: ""

    readonly property var res: C.evaluate(input.text, { rates: rates, ans: ans })
    readonly property string resText: !res.ok ? "" : res.kind === "cur" ? C.money(res.value, res.to) : C.fmt(res.value)
    readonly property string resRaw: !res.ok ? "" : res.kind === "cur" ? (+res.value.toFixed(["IDR", "JPY", "KRW", "VND"].includes(res.to) ? 0 : 4)).toString() : C.raw(res.value)
    readonly property var resBases: res.ok && res.kind === "num" ? C.bases(res.value) : null

    function toggle() { if (open) close(); else show(); }
    function show() {
        input.text = ""; hIdx = -1; flash = ""; open = true; input.forceActiveFocus();
        if (!rates) loadRates(false);
    }
    function close() { open = false; }
    function loadRates(force) { if (ratesBusy) return; ratesBusy = true; ratesProc.command = ["python3", "-I", Quickshell.shellDir + "/scripts/rates.py"].concat(force ? ["--force"] : []); ratesProc.running = true; }
    function copy(text) {
        if (!text) return;
        Quickshell.execDetached(["wl-copy", "--", text]);
        flash = "disalin: " + text; flashT.restart();
    }
    function commit(formatted) {
        if (!res.ok) return;
        copy(formatted ? resText : resRaw);
        ans = res.kind === "cur" ? res.value : res.value;
        const h = [{ q: input.text.trim(), text: resText, raw: resRaw }].concat(history.filter(x => x.q !== input.text.trim()));
        history = h.slice(0, 8);
        hIdx = -1;
    }

    Process {
        id: ratesProc
        stdout: StdioCollector {
            onStreamFinished: {
                cw.ratesBusy = false;
                try {
                    const d = JSON.parse(text);
                    if (!d.ok) { cw.ratesInfo = d.error; return; }
                    cw.rates = d.rates;
                    const dt = new Date(d.updated);
                    const day = isNaN(dt) ? d.updated : Qt.locale("id_ID").toString(dt, "d MMM");
                    cw.ratesInfo = "kurs " + day + " · " + d.source + (d.stale ? " · offline" : "");
                } catch (e) { cw.ratesInfo = "kurs tidak tersedia"; }
            }
        }
    }
    Timer { id: flashT; interval: 1800; onTriggered: cw.flash = "" }

    MouseArea { anchors.fill: parent; onClicked: cw.close() }

    Rectangle {
        id: panel
        width: Math.min(600, cw.width - 64)
        height: body.implicitHeight + 32
        x: (cw.width - width) / 2
        y: cw.height * 0.16
        color: Theme.glassPanel
        radius: Theme.radius
        border.width: 1; border.color: Theme.line
        opacity: cw.t
        transform: Translate { y: (1 - cw.t) * -12 }
        Behavior on height { NumberAnimation { duration: Theme.fast; easing.type: Theme.ease } }
        clip: true
        MouseArea { anchors.fill: parent }

        Rectangle { width: 16; height: Theme.ring + 1; color: Theme.accent }
        Rectangle { width: Theme.ring + 1; height: 16; color: Theme.accent }

        Column {
            id: body
            x: 16; y: 14; width: parent.width - 32
            spacing: 10

            // header
            Item {
                width: parent.width; height: 18
                Txt { text: Theme.redacted ? "§ KALKULATOR" : "KALKULATOR"; font.bold: true; font.letterSpacing: 2; color: Theme.hi }
                Txt {
                    anchors.right: parent.right
                    text: cw.ratesBusy ? "mengambil kurs…" : cw.ratesInfo
                    color: cw.rates ? Theme.muted : Theme.warn; font.pixelSize: Theme.small
                    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: cw.loadRates(true) }
                }
            }

            // input
            Rectangle {
                width: parent.width; height: 40
                radius: Theme.radius
                color: Theme.bg
                border.width: 1
                border.color: input.text && !cw.res.ok && !cw.res.empty ? Theme.a(Theme.danger, 0.6) : input.activeFocus ? Theme.accent : Theme.line
                Behavior on border.color { ColorAnimation { duration: Theme.fast } }
                Txt { x: 12; anchors.verticalCenter: parent.verticalCenter; text: Theme.redacted ? "§" : "="; color: Theme.accent; font.bold: true; font.pixelSize: Theme.size + 2 }
                TextInput {
                    id: input
                    anchors { fill: parent; leftMargin: 34; rightMargin: 12 }
                    verticalAlignment: TextInput.AlignVCenter
                    color: Theme.hi
                    selectionColor: Theme.accent; selectedTextColor: Theme.onAccent
                    font.family: Theme.font; font.pixelSize: Theme.size + 2
                    clip: true
                    Txt { visible: !input.text; anchors.verticalCenter: parent.verticalCenter; color: Theme.dim
                          text: "2+2 · 15% * 200 · 0xff · 100 usd to idr" }
                    Keys.onPressed: e => {
                        if (e.key === Qt.Key_Escape) { cw.close(); e.accepted = true; }
                        else if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter) { cw.commit(e.modifiers & Qt.ShiftModifier); e.accepted = true; }
                        else if (e.key === Qt.Key_Up && cw.history.length) { cw.hIdx = Math.min(cw.hIdx + 1, cw.history.length - 1); input.text = cw.history[cw.hIdx].q; e.accepted = true; }
                        else if (e.key === Qt.Key_Down && cw.hIdx >= 0) { cw.hIdx--; input.text = cw.hIdx >= 0 ? cw.history[cw.hIdx].q : ""; e.accepted = true; }
                    }
                }
            }

            // result
            Item {
                width: parent.width
                height: resultT.visible ? resultT.implicitHeight : errT.implicitHeight
                Txt {
                    id: resultT
                    visible: cw.res.ok
                    width: parent.width
                    text: cw.resText
                    font.pixelSize: 32; font.bold: true; color: Theme.hi
                    elide: Text.ElideRight
                    property real dy: 0
                    transform: Translate { y: resultT.dy }
                    onTextChanged: if (Theme.motion && visible) { dy = 3; bump.restart(); }
                    NumberAnimation { id: bump; target: resultT; property: "dy"; to: 0; duration: Theme.fast; easing.type: Theme.ease }
                }
                Txt {
                    id: errT
                    visible: !cw.res.ok
                    width: parent.width
                    text: cw.res.empty ? "ketik ekspresi atau jumlah uang" : cw.res.error || ""
                    color: cw.res.empty ? Theme.dim : Theme.muted; font.pixelSize: Theme.small
                }
            }
            // detail line: conversion rate, or hex / bin / oct / ascii for integers
            Txt {
                visible: cw.res.ok && cw.res.kind === "cur"
                width: parent.width; elide: Text.ElideRight
                text: cw.res.ok && cw.res.kind === "cur"
                      ? C.fmt(cw.res.amount) + " " + cw.res.from + "   ·   1 " + cw.res.from + " = " + C.fmt(cw.res.rate, cw.res.rate >= 100 ? 2 : 6) + " " + cw.res.to
                      : ""
                color: Theme.net; font.pixelSize: Theme.small
            }
            Row {
                visible: !!cw.resBases
                spacing: 16
                Repeater {
                    model: cw.resBases ? [["hex", cw.resBases.hex], ["bin", cw.resBases.bin], ["oct", cw.resBases.oct], ["chr", cw.resBases.ascii]].filter(x => x[1]) : []
                    delegate: Row {
                        required property var modelData
                        spacing: 5
                        Txt { text: modelData[0]; color: Theme.dim; font.pixelSize: Theme.small }
                        Txt {
                            text: modelData[1]; color: bMa.containsMouse ? Theme.accent : Theme.fg; font.pixelSize: Theme.small
                            MouseArea { id: bMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                        onClicked: cw.copy(parent.text.replace(/ /g, "").replace(/^'|'$/g, "")) }
                        }
                    }
                }
            }

            // examples (empty input)
            Flow {
                visible: !input.text
                width: parent.width; spacing: 6
                Repeater {
                    model: ["100 usd to idr", "rp 50rb ke usd", "$20 in eur", "15% * 1,2jt", "0x41 & 0x0f", "sqrt(2)", "7!"]
                    delegate: Rectangle {
                        id: ex
                        required property var modelData
                        implicitWidth: exT.implicitWidth + 18; implicitHeight: 24
                        radius: Theme.radius
                        color: exMa.containsMouse ? Theme.panel2 : Theme.bg
                        border.width: 1; border.color: exMa.containsMouse ? Theme.muted : Theme.line
                        Txt { id: exT; anchors.centerIn: parent; text: ex.modelData; font.pixelSize: Theme.small; color: Theme.muted }
                        MouseArea { id: exMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                    onClicked: { input.text = ex.modelData; input.forceActiveFocus(); } }
                    }
                }
            }

            // history
            Rectangle { visible: cw.history.length > 0; width: parent.width; height: 1; color: Theme.line }
            Column {
                visible: cw.history.length > 0
                width: parent.width; spacing: 2
                Repeater {
                    model: cw.history
                    delegate: Rectangle {
                        id: hr
                        required property var modelData
                        required property int index
                        readonly property bool on: index === cw.hIdx
                        width: parent.width; height: 28
                        radius: Theme.radius
                        color: on ? (Theme.redacted ? Theme.fg : Theme.panel2) : hMa.containsMouse ? Theme.a(Theme.panel2, 0.6) : "transparent"
                        Behavior on color { ColorAnimation { duration: Theme.fast } }
                        Txt { x: 10; width: parent.width * 0.55 - 10; anchors.verticalCenter: parent.verticalCenter; elide: Text.ElideRight
                              text: hr.modelData.q; font.pixelSize: Theme.small; color: hr.on ? (Theme.redacted ? Theme.bg : Theme.fg) : Theme.muted }
                        Txt { anchors.right: parent.right; anchors.rightMargin: 10; width: parent.width * 0.45 - 10; anchors.verticalCenter: parent.verticalCenter
                              horizontalAlignment: Text.AlignRight; elide: Text.ElideLeft
                              text: hr.modelData.text; font.pixelSize: Theme.small; font.bold: true; color: hr.on ? (Theme.redacted ? Theme.bg : Theme.hi) : Theme.fg }
                        MouseArea { id: hMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                    onClicked: { input.text = hr.modelData.q; input.forceActiveFocus(); } }
                    }
                }
            }

            // footer
            Item {
                width: parent.width; height: 16
                Txt { visible: !cw.flash; text: "enter salin · shift+enter terformat · ↑↓ riwayat · ans · esc"; color: Theme.dim; font.pixelSize: Theme.small }
                Txt { text: cw.flash; color: Theme.accent; font.pixelSize: Theme.small; elide: Text.ElideMiddle; width: parent.width }
            }
        }
    }
}
