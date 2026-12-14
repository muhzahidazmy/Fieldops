import Quickshell
import Quickshell.Wayland
import Quickshell.Services.SystemTray
import QtQuick
import QtQuick.Layouts

// RECON bar: workspaces · engagement · tun0 · target · window title · cpu/mem · notifs · clock.
// REDACTED moves it to the bottom and adds the classification cell.
PanelWindow {
    id: bar
    required property var modelData
    screen: modelData

    anchors {
        top: !Theme.barBottom
        bottom: Theme.barBottom
        left: true
        right: true
    }
    implicitHeight: Theme.barH
    exclusiveZone: Theme.barH
    color: Theme.glassBg
    BackgroundEffect.blurRegion: Region { item: bar.contentItem }
    WlrLayershell.namespace: "recon-bar"
    WlrLayershell.layer: WlrLayer.Top

    readonly property var workspaces: Niri.workspacesFor(modelData.name)

    // Edge rule toward the windows.
    Rectangle {
        anchors { left: parent.left; right: parent.right }
        y: Theme.barBottom ? 0 : parent.height - height
        height: Theme.barBottom ? Theme.ring : 1
        color: Theme.line
    }

    RowLayout {
        anchors.fill: parent
        anchors.bottomMargin: Theme.barBottom ? 0 : 1
        anchors.topMargin: Theme.barBottom ? Theme.ring : 0
        spacing: 0

        Seg {
            visible: Theme.redacted
            fill: Theme.accent
            Txt { text: "EYES ONLY"; color: Theme.onAccent; font.bold: true; font.letterSpacing: 1.6 }
        }

        // Workspaces: one indicator slides to the active workspace.
        Seg {
            implicitWidth: wsRow.implicitWidth + 16
            Item {
                width: wsRow.implicitWidth; height: 20
                readonly property int activeIdx: bar.workspaces.findIndex(w => w.is_active)
                readonly property Item activeItem: activeIdx >= 0 ? wsRep.itemAt(activeIdx) : null

                // RECON: lime block. REDACTED: red underline.
                Rectangle {
                    id: wsInd
                    visible: parent.activeItem !== null
                    x: parent.activeItem ? parent.activeItem.x + (Theme.redacted ? 6 : 0) : 0
                    width: parent.activeItem ? parent.activeItem.width - (Theme.redacted ? 12 : 0) : 0
                    y: Theme.redacted ? parent.height - 2 : 0
                    height: Theme.redacted ? 2 : parent.height
                    radius: Theme.redacted ? 0 : 2
                    color: Theme.accent
                    Behavior on x { NumberAnimation { duration: Theme.med; easing.type: Theme.ease } }
                    Behavior on width { NumberAnimation { duration: Theme.med; easing.type: Theme.ease } }
                }

                Row {
                    id: wsRow
                    spacing: 4
                    Repeater {
                        id: wsRep
                        model: bar.workspaces
                        delegate: Rectangle {
                            required property var modelData
                            readonly property bool on: modelData.is_active
                            readonly property bool occ: modelData.active_window_id !== null && modelData.active_window_id !== undefined
                            width: Math.max(26, lbl.implicitWidth + 10); height: 20
                            radius: Theme.redacted ? 0 : 2
                            color: !on && wsMa.containsMouse ? Theme.panel2 : "transparent"
                            scale: wsMa.pressed ? 0.9 : 1
                            Behavior on color { ColorAnimation { duration: Theme.fast } }
                            Behavior on scale { NumberAnimation { duration: Theme.fast; easing.type: Theme.ease } }
                            Txt {
                                id: lbl
                                anchors.centerIn: parent
                                text: Theme.wsLabel(modelData.idx)
                                font.bold: parent.on
                                color: parent.on ? (Theme.redacted ? Theme.hi : Theme.onAccent) : wsMa.containsMouse ? Theme.fg : parent.occ ? Theme.muted : Theme.dim
                            }
                            // Occupied dot under non-active workspaces.
                            Rectangle {
                                visible: parent.occ && !parent.on
                                anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 1 }
                                width: wsMa.containsMouse ? 8 : 3; height: 2; radius: 1
                                color: Theme.muted
                                Behavior on width { NumberAnimation { duration: Theme.fast; easing.type: Theme.ease } }
                            }
                            MouseArea { id: wsMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: Niri.focusWorkspace(parent.modelData.idx) }
                        }
                    }
                }
            }
        }

        // Engagement
        Seg {
            clickable: true
            fill: Ops.op && !Theme.redacted ? Theme.accent : "transparent"
            onClicked: Ops.ccOpen = !Ops.ccOpen
            Txt {
                visible: Theme.redacted
                text: "▌"; color: Theme.accent
            }
            Txt {
                text: Ops.op ? (Theme.redacted ? "OP/" + Ops.op : "OP:" + Ops.op.toUpperCase()) : "op:-"
                font.bold: Ops.op !== ""
                color: Ops.op ? (Theme.redacted ? Theme.hi : Theme.onAccent) : Theme.dim
            }
        }

        // VPN: flashes green on connect, red ×3 on disconnect; IP types in.
        Seg {
            id: vpnSeg
            clickable: true
            active: Ops.netOpen
            onClicked: { Ops.netOpen = !Ops.netOpen; if (Ops.netOpen) Ops.ccOpen = false; }
            Connections {
                target: Ops
                function onVpnEvent(up, iface, ip) { vpnSeg.flash(up ? Theme.ok : Theme.danger, up ? 1 : 3); }
            }
            // Wi-Fi: signal bars + SSID
            Row {
                anchors.verticalCenter: parent.verticalCenter
                spacing: 2
                Repeater {
                    model: 4
                    delegate: Rectangle {
                        required property int index
                        anchors.bottom: parent.bottom
                        width: 3; height: 4 + index * 2
                        color: Ops.wifiSsid && Ops.wifiSignal > index * 25 ? Theme.fg : Theme.line
                        Behavior on color { ColorAnimation { duration: Theme.med } }
                    }
                }
            }
            Txt {
                text: Ops.wifiSsid || "offline"
                width: Math.min(implicitWidth, 130)
                color: Ops.wifiSsid ? Theme.fg : Theme.danger
            }
            Rectangle { width: 1; height: 14; color: Theme.line; anchors.verticalCenter: parent.verticalCenter }
            Item {
                width: 7; height: 7; anchors.verticalCenter: parent.verticalCenter
                Rectangle {   // live pulse while connected
                    anchors.centerIn: parent
                    width: 7; height: 7; radius: 4
                    color: Theme.ok
                    visible: Ops.vpn && Theme.motion
                    SequentialAnimation on scale {
                        running: Ops.vpn && Theme.motion; loops: Animation.Infinite
                        NumberAnimation { from: 1; to: 2.4; duration: 1600; easing.type: Easing.OutCubic }
                        PauseAnimation { duration: 900 }
                    }
                    SequentialAnimation on opacity {
                        running: Ops.vpn && Theme.motion; loops: Animation.Infinite
                        NumberAnimation { from: 0.5; to: 0; duration: 1600; easing.type: Easing.OutCubic }
                        PauseAnimation { duration: 900 }
                    }
                }
                Rectangle {
                    anchors.fill: parent; radius: 4
                    color: Ops.vpn ? Theme.ok : Theme.danger
                    Behavior on color { ColorAnimation { duration: Theme.slow } }
                }
            }
            Txt { text: Ops.vpn ? Ops.vpnIf : "vpn"; color: Theme.muted }
            TypeText { full: Ops.vpn ? Ops.vpnIp : "down"; color: Ops.vpn ? Theme.net : Theme.danger }
        }

        // Target: red wash when a target is locked; IP types in.
        Seg {
            id: tgtSeg
            clickable: true
            Connections { target: Ops; function onTargetEvent(ip) { if (ip) tgtSeg.flash(Theme.danger, 1); } }
            onClicked: Ops.ccOpen = !Ops.ccOpen
            Txt { text: "tgt"; color: Theme.muted }
            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: tgt.implicitWidth + (Theme.redacted ? 10 : 0); height: 18
                color: Theme.redacted && Ops.target ? Theme.fg : "transparent"
                TypeText {
                    id: tgt
                    anchors.centerIn: parent
                    full: Ops.target || "-"
                    font.bold: Ops.target !== ""
                    color: !Ops.target ? Theme.dim : Theme.redacted ? Theme.bg : Theme.danger
                }
            }
        }

        // Jaga: intrusion monitor. "aman" in green, or the number of findings in the worst severity's colour;
        // a kritis finding makes the cell pulse. Click → Setelan › Jaga.
        Seg {
            id: guardSeg
            visible: Guard.enabled
            clickable: true
            active: Ops.settingsOpen && Ops.settingsPageName === "guard"
            onClicked: Ops.openSettings("guard")
            readonly property color tone: Guard.count ? (Guard.sevColor[Guard.worst] || Theme.warn) : Theme.ok
            fill: Guard.worst === "kritis" ? Theme.a(Theme.danger, 0.22) : "transparent"
            property int _last: 0
            Connections { target: Guard; function onCountChanged() { if (Guard.count > guardSeg._last) guardSeg.flash(guardSeg.tone, 2); guardSeg._last = Guard.count; } }
            Timer { running: Guard.worst === "kritis"; interval: 2500; repeat: true; onTriggered: guardSeg.flash(Theme.danger, 1) }
            Txt { text: "jaga"; color: Theme.muted }
            Txt { text: Guard.count ? Guard.count + " " + Guard.worst : Guard.running ? "aman" : "…"
                  color: guardSeg.tone; font.bold: Guard.count > 0 }
        }

        // Focused window
        Item {
            Layout.fillWidth: true
            Layout.fillHeight: true
            Txt {
                anchors { fill: parent; leftMargin: 12; rightMargin: 12 }
                text: Niri.focusedTitle ? (Niri.focusedApp ? Niri.focusedApp + " · " : "") + Niri.focusedTitle : ""
                color: Theme.muted
            }
        }

        // Background apps (Proton VPN, Claude, …)
        Seg {
            dividerLeft: true
            visible: SystemTray.items.values.length > 0
            implicitWidth: trayRow.implicitWidth + 16
            Tray { id: trayRow; window: bar }
        }

        // Night mode: shown only while the screen is warmed. Click → Setelan › Layar.
        Seg {
            dividerLeft: true
            visible: Night.active
            clickable: true
            active: Ops.settingsOpen && Ops.settingsPageName === "display"
            onClicked: Ops.openSettings("display")
            Txt { text: "malam"; color: Theme.muted }
            Txt { text: Night.temp + "K"; color: Theme.warn }
        }

        // Bluetooth: shown while the radio is on; connected device + its battery. Click → Setelan › Bluetooth.
        Seg {
            dividerLeft: true
            visible: Bt.enabled
            clickable: true
            active: Ops.settingsOpen && Ops.settingsPageName === "bluetooth"
            onClicked: Ops.openSettings("bluetooth")
            Txt { text: "bt"; color: Bt.first ? Theme.muted : Theme.dim }
            Txt {
                visible: !!Bt.first
                text: { const n = Bt.label(Bt.first); return n.length > 14 ? n.slice(0, 13) + "…" : n; }
                color: Theme.accent
            }
            Txt { visible: Bt.connected.length > 1; text: "+" + (Bt.connected.length - 1); color: Theme.muted }
            Txt {
                readonly property int b: Bt.batt(Bt.first)
                visible: b >= 0
                text: b + "%"
                color: b <= 15 ? Theme.danger : b <= 30 ? Theme.warn : Theme.muted
            }
            Txt { visible: Bt.scanning; text: "scan"; color: Theme.warn }
        }

        // Battery + power mode. Click → Setelan › Daya.
        Seg {
            id: batSeg
            dividerLeft: true
            visible: Power.present
            clickable: true
            active: Ops.settingsOpen && Ops.settingsPageName === "power"
            onClicked: Ops.openSettings("power")
            readonly property color tone: Power.charging ? Theme.accent : Power.critical ? Theme.danger : Power.low ? Theme.warn : Theme.fg
            // drawn battery: body + nub, fill tracks the charge
            Item {
                anchors.verticalCenter: parent.verticalCenter
                width: 22; height: 11
                Rectangle {
                    id: batBody
                    width: 19; height: 11
                    radius: Theme.redacted ? 0 : 2
                    color: "transparent"
                    border.width: 1; border.color: batSeg.tone
                    Rectangle {
                        id: batFill
                        x: 2; y: 2; height: parent.height - 4
                        width: Math.max(1, (parent.width - 4) * Power.pct / 100)
                        radius: Theme.redacted ? 0 : 1
                        color: batSeg.tone
                        Behavior on width { NumberAnimation { duration: Theme.med; easing.type: Theme.ease } }
                        // charging: fill breathes
                        SequentialAnimation on opacity {
                            running: Power.charging && Ops.motion; loops: Animation.Infinite
                            onRunningChanged: if (!running) batFill.opacity = 1
                            NumberAnimation { to: 0.45; duration: 900; easing.type: Easing.InOutSine }
                            NumberAnimation { to: 1; duration: 900; easing.type: Easing.InOutSine }
                        }
                        // critical: blink
                        SequentialAnimation on visible {
                            running: Power.critical && !Power.charging; loops: Animation.Infinite
                            onRunningChanged: if (!running) batFill.visible = true
                            PropertyAction { value: false } PauseAnimation { duration: 500 }
                            PropertyAction { value: true } PauseAnimation { duration: 500 }
                        }
                    }
                }
                Rectangle { x: 19; y: 3; width: 2; height: 5; color: batSeg.tone }
            }
            Txt { text: Power.pct + "%"; color: batSeg.tone; font.bold: Power.low || Power.charging }
            Txt { visible: Power.charging; text: "+"; color: Theme.accent; font.bold: true }
            Txt { visible: Power.pending; text: "≡"; color: Theme.muted }
            Txt {
                visible: Power.profileKey !== "balanced"
                text: Power.profileKey === "performance" ? "perf" : "hemat"
                color: Power.profileKey === "performance" ? Theme.warn : Theme.ok
            }
        }

        Seg {
            dividerLeft: true
            clickable: true
            active: Ops.monOpen
            onClicked: Ops.monOpen = !Ops.monOpen
            Txt { text: "cpu"; color: Theme.muted }
            Txt { text: Ops.cpu + "%"; color: Ops.cpu > 85 ? Theme.warn : Theme.fg }
            Txt { text: "mem"; color: Theme.muted }
            Txt { text: Ops.mem.toFixed(1) + "G" }
            Txt { visible: Sysmon.temp > 0; text: Sysmon.temp + "°"; color: Sysmon.temp >= 85 ? Theme.danger : Sysmon.temp >= 70 ? Theme.warn : Theme.muted }
        }

        Seg {
            dividerLeft: true
            clickable: true
            active: Ops.ccOpen
            onClicked: Ops.ccOpen = !Ops.ccOpen
            Txt { text: Ops.dnd ? "dnd" : "≡"; color: Ops.dnd ? Theme.warn : Theme.fg }
            Rectangle {
                visible: Notifs.unread > 0
                anchors.verticalCenter: parent.verticalCenter
                width: Math.max(16, nc.implicitWidth + 8); height: 16; radius: 2
                color: Theme.accent
                Txt { id: nc; anchors.centerIn: parent; text: Notifs.unread; color: Theme.onAccent; font.bold: true; font.pixelSize: Theme.small }
            }
        }

        Seg {
            dividerLeft: true
            Txt {
                visible: !Theme.redacted
                text: "utc " + Ops.now.toISOString().substr(11, 5)
                color: Theme.muted
            }
            Txt {
                text: Theme.redacted
                    ? Qt.formatDateTime(Ops.now, "d") + " " + ["JAN","FEB","MAR","APR","MEI","JUN","JUL","AGU","SEP","OKT","NOV","DES"][Ops.now.getMonth()] + " · " + Qt.formatDateTime(Ops.now, "HH:mm")
                    : Qt.formatDateTime(Ops.now, "HH:mm")
                color: Theme.hi
            }
        }
    }
}
