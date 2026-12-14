import Quickshell
import Quickshell.Wayland
import QtQuick
import QtQuick.Layouts

// Right-edge panel: theme, engagement context, quick actions, notification history.
PanelWindow {
    id: cc
    // t: 0 closed → 1 open. The window stays mapped until the close animation finishes.
    property real t: Ops.ccOpen ? 1 : 0
    Behavior on t { NumberAnimation { duration: Theme.med; easing.type: Theme.ease } }
    visible: Ops.ccOpen || t > 0.001
    anchors { top: true; bottom: true; left: true; right: true }
    exclusiveZone: 0
    color: "transparent"
    WlrLayershell.layer: WlrLayer.Overlay
    BackgroundEffect.blurRegion: Region { item: panel }
    WlrLayershell.namespace: "recon-control"
    WlrLayershell.keyboardFocus: Ops.ccOpen ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None

    onVisibleChanged: if (visible) { Notifs.unread = 0; panel.forceActiveFocus(); }

    // Click outside closes.
    MouseArea { anchors.fill: parent; onClicked: Ops.ccOpen = false }

    Rectangle {
        id: panel
        focus: true
        Keys.onEscapePressed: Ops.ccOpen = false
        width: 340
        anchors {
            right: parent.right; rightMargin: Theme.gap
            top: Theme.barBottom ? undefined : parent.top
            bottom: Theme.barBottom ? parent.bottom : undefined
            topMargin: Theme.gap; bottomMargin: Theme.gap
        }
        height: Math.min(parent.height - 2 * Theme.gap, body.implicitHeight + 28)
        color: Theme.glassPanel
        radius: Theme.radius
        border.width: 1
        border.color: Theme.line
        opacity: cc.t
        transform: Translate { x: (1 - cc.t) * 32 }
        Behavior on color { ColorAnimation { duration: Theme.slow } }
        MouseArea { anchors.fill: parent }

        ColumnLayout {
            id: body
            anchors { fill: parent; margins: 14 }
            spacing: 12

            RowLayout {
                Layout.fillWidth: true
                Txt { text: Theme.name; font.bold: true; font.pixelSize: 15; color: Theme.hi; font.letterSpacing: Theme.redacted ? 1.5 : 0 }
                Item { Layout.fillWidth: true }
                Txt { text: Qt.formatDateTime(Ops.now, "HH:mm:ss"); color: Theme.muted }
            }

            Txt { text: "TEMA"; color: Theme.muted; font.pixelSize: Theme.small; font.letterSpacing: 1.5 }
            RowLayout {
                Layout.fillWidth: true
                spacing: 8
                Btn { Layout.fillWidth: true; text: "RECON"; sub: "lime · atas"; on: !Theme.redacted; onClicked: Ops.requestTheme("recon") }
                Btn { Layout.fillWidth: true; text: "REDACTED"; sub: "merah · bawah"; on: Theme.redacted; onClicked: Ops.requestTheme("redacted") }
            }

            Txt { text: "ENGAGEMENT"; color: Theme.muted; font.pixelSize: Theme.small; font.letterSpacing: 1.5 }
            Field { Layout.fillWidth: true; label: "operasi"; placeholder: "htb-sea"; value: Ops.op; onCommitted: v => Ops.setOp(v) }
            Field { Layout.fillWidth: true; label: "target"; placeholder: "10.10.11.28"; value: Ops.target; onCommitted: v => Ops.setTarget(v) }

            GridLayout {
                Layout.fillWidth: true
                columns: 2; rowSpacing: 8; columnSpacing: 8
                Btn { Layout.fillWidth: true; text: "Jangan ganggu"; sub: Ops.dnd ? "aktif" : "mati"; on: Ops.dnd; onClicked: Ops.dnd = !Ops.dnd }
                Btn { Layout.fillWidth: true; text: "VPN"; sub: Ops.vpn ? Ops.vpnIf + " " + Ops.vpnIp : "tidak tersambung"; on: Ops.vpn; onClicked: Notifs.push("VPN", Ops.vpn ? Ops.vpnIf + " " + Ops.vpnIp : "Sambungkan Proton, WireGuard atau OpenVPN; status dibaca otomatis.", false) }
                Btn { Layout.fillWidth: true; text: "Jaringan"; sub: "Wi-Fi · VPN · kabel"; onClicked: { Ops.ccOpen = false; Ops.netOpen = true; } }
                Btn { Layout.fillWidth: true; text: "Jaga"; sub: Guard.status(); on: Guard.enabled && Guard.count > 0; onClicked: Ops.openSettings("guard") }
                Btn { Layout.fillWidth: true; text: "Mode malam"; sub: Night.summary(); on: Night.active; onClicked: Night.toggle() }
                Btn { Layout.fillWidth: true; text: "Bluetooth"; sub: Bt.status(); on: Bt.connected.length > 0; onClicked: Ops.openSettings("bluetooth") }
                Btn { Layout.fillWidth: true; text: "Suara"; sub: "keluaran · mic · aplikasi"; onClicked: Ops.openSettings("sound") }
                Btn { Layout.fillWidth: true; text: "Mode daya"; sub: Power.profileNames[Power.profileKey] + (Power.present ? " · " + Power.pct + "%" : "")
                      on: Power.profileKey !== "balanced"; onClicked: Power.cycleProfile() }
                Btn { Layout.fillWidth: true; text: "Setelan"; sub: "tema · startup"; onClicked: { Ops.ccOpen = false; Ops.settingsOpen = true; } }
                Btn { Layout.fillWidth: true; text: "Launcher"; onClicked: { Ops.ccOpen = false; Ops.spawn(["fuzzel", "--config", Quickshell.env("HOME") + "/.config/fuzzel/" + Ops.theme + ".ini"]); } }
                Btn { Layout.fillWidth: true; text: "Kalkulator"; sub: "hitung · kurs · hex"; onClicked: { Ops.ccOpen = false; Quickshell.execDetached(["qs", "-c", "recon", "ipc", "call", "recon", "calc"]); } }
                Btn { Layout.fillWidth: true; text: "Screenshot"; onClicked: { Ops.ccOpen = false; Ops.spawn(["niri", "msg", "action", "screenshot"]); } }
                Btn { Layout.fillWidth: true; text: "Widget ke depan"; on: Ops.monOpen; onClicked: { Ops.ccOpen = false; Ops.monOpen = !Ops.monOpen; } }
                Btn { Layout.fillWidth: true; text: "Floating"; sub: Ops.floating ? "semua jendela" : "tiling"; on: Ops.floating; onClicked: Ops.setFloating(!Ops.floating) }
                Btn { Layout.fillWidth: true; text: "Animasi"; sub: Ops.motion ? "aktif" : "dikurangi"; on: Ops.motion; onClicked: Ops.setMotion(!Ops.motion) }
                Btn { Layout.fillWidth: true; text: "Bersihkan konteks"; onClicked: Ops.clearContext() }
                Btn { Layout.fillWidth: true; text: "Kunci"; primary: true; onClicked: { Ops.ccOpen = false; Ops.spawn(["sh", Quickshell.shellDir + "/scripts/lock.sh"]); } }
            }

            RowLayout {
                Layout.fillWidth: true
                Txt { text: "NOTIFIKASI"; color: Theme.muted; font.pixelSize: Theme.small; font.letterSpacing: 1.5 }
                Item { Layout.fillWidth: true }
                Txt {
                    text: "hapus"; color: clr.containsMouse ? Theme.fg : Theme.muted; font.pixelSize: Theme.small
                    MouseArea { id: clr; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: Notifs.clear() }
                }
            }
            ListView {
                Layout.fillWidth: true
                Layout.preferredHeight: Math.min(contentHeight, 260)
                Layout.minimumHeight: 24
                clip: true
                spacing: 6
                model: Notifs.history
                delegate: Rectangle {
                    required property var modelData
                    width: ListView.view.width
                    height: nb.implicitHeight + 16
                    radius: Theme.radius
                    color: Theme.bg
                    border.width: 1
                    border.color: modelData.critical ? Theme.danger : Theme.line
                    Column {
                        id: nb
                        x: 10; y: 8; width: parent.width - 20; spacing: 1
                        Txt { width: parent.width; text: modelData.title; font.bold: true; color: modelData.critical ? Theme.danger : Theme.hi }
                        Txt { width: parent.width; text: modelData.body + "  · " + modelData.time; color: Theme.muted; font.pixelSize: Theme.small; wrapMode: Text.Wrap; maximumLineCount: 2; textFormat: Text.PlainText }
                    }
                }
                Txt { visible: Notifs.history.length === 0; text: "Belum ada notifikasi."; color: Theme.dim }
            }
        }
    }
}
