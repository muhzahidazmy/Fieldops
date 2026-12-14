import Quickshell
import Quickshell.Wayland
import QtQuick
import QtQuick.Layouts

// Desktop widgets on the wallpaper. Mod+Shift+M ("peek") lifts them above windows, blurred.
PanelWindow {
    id: w
    required property var modelData
    screen: modelData
    anchors { left: true; top: true }
    margins { left: 24; top: Theme.barBottom ? 24 : 18 }
    implicitWidth: grid.width
    implicitHeight: grid.height
    exclusiveZone: 0
    color: "transparent"
    // Bottom (not Background): always above the wallpaper whatever order screens were (re)created in,
    // still below every window.
    WlrLayershell.layer: Ops.monOpen ? WlrLayer.Overlay : WlrLayer.Bottom
    WlrLayershell.namespace: Ops.monOpen ? "recon-monitor" : "recon-widgets"
    BackgroundEffect.blurRegion: Region {
        regions: Ops.monOpen ? Array.from(colA.children).concat(Array.from(colB.children)).filter(c => c.cardBlur).map(c => c.cardBlur) : []
    }

    // Staggered entrance on load and every time the widgets are peeked to the front.
    function enterAll() { Array.from(colA.children).concat(Array.from(colB.children)).forEach(c => { if (c.enter) c.enter(); }); }
    Component.onCompleted: Qt.callLater(enterAll)
    Connections { target: Ops; function onMonOpenChanged() { w.enterAll(); } }
    Connections { target: Theme; function onRedactedChanged() { w.enterAll(); } }

    readonly property int cw: 318
    readonly property int gap: 12

    component Big: Txt { font.bold: true; color: Theme.hi }
    component Small: Txt { color: Theme.muted; font.pixelSize: Theme.small }

    Item {
        id: grid
        width: w.cw * 2 + w.gap
        height: Math.max(colA.height, colB.height)

        Column {
            id: colA
            width: w.cw
            spacing: w.gap

            // 01 · clock
            Card {
                width: parent.width
                tag: "01"; order: 0; title: "WAKTU"
                meta: "utc " + Ops.now.toISOString().substr(11, 5)
                Column {
                    width: parent.width
                    spacing: 2
                    Big { text: Qt.formatDateTime(Ops.now, "HH:mm"); font.pixelSize: 64; font.letterSpacing: -2; lineHeight: 0.9 }
                    Txt {
                        text: Qt.locale("id_ID").toString(Ops.now, "dddd, d MMMM yyyy")
                        color: Theme.fg
                    }
                    Small { text: "up " + Sysmon.dur(Sysmon.uptime) + " · load " + Sysmon.load.map(l => Number(l).toFixed(2)).join(" ") }
                }
            }

            // 03 · cpu
            Card {
                width: parent.width
                tag: "03"; order: 2; title: "CPU"
                meta: Sysmon.temp > 0 ? Sysmon.temp + "°C" : ""
                metaColor: Sysmon.temp >= 85 ? Theme.danger : Sysmon.temp >= 70 ? Theme.warn : Theme.muted
                Column {
                    width: parent.width
                    spacing: 10
                    Row {
                        spacing: 8
                        Big { text: Sysmon.cpu; font.pixelSize: 40; color: Sysmon.cpu >= 90 ? Theme.danger : Sysmon.cpu >= 75 ? Theme.warn : Theme.hi }
                        Small { text: "%  " + Sysmon.cores.length + " core"; anchors.baseline: parent.children[0].baseline }
                    }
                    Spark { width: parent.width; implicitHeight: 48; values: Sysmon.cpuHist; max: 100 }
                    Grid {
                        width: parent.width
                        columns: 8; spacing: 3
                        Repeater {
                            model: Sysmon.cores
                            delegate: Rectangle {
                                required property var modelData
                                width: (parent.width - 3 * 7) / 8; height: 16
                                radius: Theme.redacted ? 0 : 2
                                color: Theme.panel2
                                Rectangle {
                                    anchors.bottom: parent.bottom
                                    width: parent.width; radius: parent.radius
                                    height: parent.height * parent.modelData / 100
                                    color: parent.modelData >= 90 ? Theme.danger : parent.modelData >= 75 ? Theme.warn : Theme.a(Theme.accent, 0.8)
                                    Behavior on height { NumberAnimation { duration: 400; easing.type: Easing.OutCubic } }
                                    Behavior on color { ColorAnimation { duration: Theme.med } }
                                }
                            }
                        }
                    }
                }
            }

            // 06 · processes
            Card {
                width: parent.width
                tag: "06"; order: 5; title: "PROSES"
                meta: "cpu   mem"
                Column {
                    width: parent.width
                    spacing: 4
                    Repeater {
                        model: Sysmon.procs.slice(0, 6)
                        delegate: Row {
                            required property var modelData
                            required property int index
                            width: parent.width
                            Txt { width: parent.width - 120; text: modelData.name; color: index === 0 ? Theme.hi : Theme.fg; font.pixelSize: Theme.small }
                            Txt { width: 64; horizontalAlignment: Text.AlignRight; text: modelData.cpu.toFixed(1) + "%"; font.pixelSize: Theme.small
                                  color: modelData.cpu >= 90 ? Theme.danger : modelData.cpu >= 40 ? Theme.warn : Theme.fg }
                            Txt { width: 56; horizontalAlignment: Text.AlignRight; text: modelData.mem.toFixed(1) + "%"; color: Theme.muted; font.pixelSize: Theme.small }
                        }
                    }
                }
            }
        }

        Column {
            id: colB
            x: w.cw + w.gap
            width: w.cw
            spacing: w.gap

            // 02 · engagement
            Card {
                width: parent.width
                tag: "02"; order: 1; title: "ENGAGEMENT"
                meta: Ops.vpn ? "● " + Ops.vpnIf : "● vpn down"
                metaColor: Ops.vpn ? Theme.ok : Theme.danger
                Column {
                    width: parent.width
                    spacing: 6
                    Txt {
                        text: Ops.op ? (Theme.redacted ? "OP/" + Ops.op : Ops.op.toUpperCase()) : "tidak ada operasi"
                        font.pixelSize: 20; font.bold: Ops.op !== ""
                        color: Ops.op ? Theme.hi : Theme.dim
                    }
                    Row {
                        spacing: 10
                        Small { text: "target"; anchors.verticalCenter: parent.verticalCenter }
                        Rectangle {
                            width: tg.implicitWidth + (Theme.redacted && Ops.target ? 12 : 0); height: 26
                            color: Theme.redacted && Ops.target ? Theme.fg : "transparent"
                            Txt { id: tg; anchors.centerIn: parent; text: Ops.target || "-"; font.pixelSize: 18; font.bold: true
                                  color: !Ops.target ? Theme.dim : Theme.redacted ? Theme.bg : Theme.danger }
                        }
                    }
                    Row {
                        spacing: 10
                        Small { text: "lhost " }
                        Txt { text: Ops.vpn ? Ops.vpnIp : "-"; color: Ops.vpn ? Theme.net : Theme.dim; font.pixelSize: Theme.small }
                    }
                }
            }

            // 04 · memory
            Card {
                width: parent.width
                tag: "04"; order: 3; title: "MEMORI"
                meta: Math.round(100 * Sysmon.memUsed / Sysmon.memTotal) + "%"
                Column {
                    width: parent.width
                    spacing: 8
                    Meter { width: parent.width; label: "ram"; value: Sysmon.memUsed / Sysmon.memTotal; text: Sysmon.bytes(Sysmon.memUsed) + " / " + Sysmon.bytes(Sysmon.memTotal) }
                    Meter { width: parent.width; visible: Sysmon.swapTotal > 0; label: "swap"; value: Sysmon.swapUsed / Math.max(1, Sysmon.swapTotal); text: Sysmon.bytes(Sysmon.swapUsed) + " / " + Sysmon.bytes(Sysmon.swapTotal) }
                    Row {
                        visible: Sysmon.memdOn
                        width: parent.width
                        spacing: 8
                        Rectangle { width: 6; height: 6; radius: Theme.redacted ? 0 : 3; anchors.verticalCenter: parent.verticalCenter
                                    color: Sysmon.memdState === "ok" ? Theme.ok : Theme.warn }
                        Txt { text: "memd hemat " + Sysmon.bytes(Sysmon.memdSaved); color: Theme.fg; font.pixelSize: Theme.small }
                        Txt { text: "· zram " + Sysmon.bytes(Sysmon.memdSwapped) + (Sysmon.memdState !== "ok" ? " · " + Sysmon.memdState : "")
                              color: Theme.muted; font.pixelSize: Theme.small }
                    }
                    Meter { width: parent.width; label: "disk"; value: Sysmon.diskUsed / Sysmon.diskTotal; text: Sysmon.bytes(Sysmon.diskUsed) + " / " + Sysmon.bytes(Sysmon.diskTotal) }
                }
            }

            // 05 · network
            Card {
                width: parent.width
                tag: "05"; order: 4; title: "JARINGAN"
                meta: Sysmon.primaryIf
                Column {
                    width: parent.width
                    spacing: 8
                    Row {
                        spacing: 18
                        Column {
                            Small { text: "↓ turun" }
                            Big { text: Sysmon.rate(Sysmon.rxHist.length ? Sysmon.rxHist[Sysmon.rxHist.length - 1] : 0); font.pixelSize: 20; color: Theme.net }
                        }
                        Column {
                            Small { text: "↑ naik" }
                            Big { text: Sysmon.rate(Sysmon.txHist.length ? Sysmon.txHist[Sysmon.txHist.length - 1] : 0); font.pixelSize: 20; color: Theme.warn }
                        }
                    }
                    Spark { width: parent.width; implicitHeight: 42; values: Sysmon.rxHist; values2: Sysmon.txHist; stroke: Theme.net; stroke2: Theme.warn }
                    Repeater {
                        model: Sysmon.ifaces.slice(0, 3)
                        delegate: Row {
                            required property var modelData
                            width: parent.width
                            spacing: 8
                            Rectangle { width: 6; height: 6; radius: 3; anchors.verticalCenter: parent.verticalCenter; color: modelData.vpn ? Theme.ok : modelData.primary ? Theme.net : Theme.dim }
                            Txt { width: parent.width - 200; text: modelData.name; color: modelData.primary ? Theme.hi : Theme.muted; font.pixelSize: Theme.small }
                            Txt { width: 84; horizontalAlignment: Text.AlignRight; text: "↓" + Sysmon.rate(modelData.rxRate); color: Theme.muted; font.pixelSize: Theme.small }
                            Txt { width: 84; horizontalAlignment: Text.AlignRight; text: "↑" + Sysmon.rate(modelData.txRate); color: Theme.muted; font.pixelSize: Theme.small }
                        }
                    }
                }
            }
        }
    }
}
