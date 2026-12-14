import Quickshell
import QtQuick
import QtQuick.Layouts

// Settings → Bluetooth: power, connected / saved / nearby devices, scan, pair, forget.
ColumnLayout {
    id: bp
    spacing: 6
    // stop discovery when the page closes
    onVisibleChanged: if (!visible && Bt.scanning) Bt.scan(false)

    component Head: Txt { color: Theme.muted; font.pixelSize: Theme.small; font.letterSpacing: 1.5 }

    // small text button, used for the row actions
    component Act: Rectangle {
        id: ab
        property string text: ""
        property bool danger: false
        property bool primary: false
        signal clicked()
        implicitWidth: abT.implicitWidth + 20; implicitHeight: 26
        radius: Theme.radius
        color: primary ? (abMa.containsMouse ? Theme.a(Theme.accent, 0.85) : Theme.accent)
                       : abMa.containsMouse ? (danger ? Theme.a(Theme.danger, 0.15) : Theme.panel2) : "transparent"
        border.width: primary ? 0 : 1
        border.color: abMa.containsMouse ? (danger ? Theme.danger : Theme.muted) : Theme.line
        scale: abMa.pressed ? Theme.press : 1
        Behavior on color { ColorAnimation { duration: Theme.fast } }
        Behavior on scale { NumberAnimation { duration: Theme.fast } }
        Txt { id: abT; anchors.centerIn: parent; text: ab.text; font.pixelSize: Theme.small; font.bold: ab.primary
              color: ab.primary ? Theme.onAccent : ab.danger && abMa.containsMouse ? Theme.danger : Theme.fg }
        MouseArea { id: abMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: ab.clicked() }
    }

    component DevRow: Rectangle {
        id: dr
        property var dev: null
        readonly property bool live: !!dev && dev.connected
        readonly property bool working: !!dev && Bt.busyDev(dev)
        readonly property int bat: Bt.batt(dev)
        Layout.fillWidth: true
        implicitHeight: 52
        radius: Theme.radius
        color: live ? (Theme.redacted ? Theme.a(Theme.fg, 0.08) : Theme.a(Theme.accent, 0.07)) : drMa.containsMouse ? Theme.panel2 : "transparent"
        border.width: 1; border.color: live ? Theme.accent : drMa.containsMouse ? Theme.line : "transparent"
        Behavior on color { ColorAnimation { duration: Theme.fast } }
        MouseArea { id: drMa; anchors.fill: parent; hoverEnabled: true }

        // kind tag: [HS] [SPK] [KB] …
        Rectangle {
            id: tag
            x: 12; anchors.verticalCenter: parent.verticalCenter
            width: 40; height: 24
            radius: Theme.redacted ? 0 : 3
            color: dr.live ? (Theme.redacted ? Theme.fg : Theme.accent) : "transparent"
            border.width: 1; border.color: dr.live ? "transparent" : Theme.line
            readonly property var codes: ({ headset: "HS", speaker: "SPK", keyboard: "KB", mouse: "MS", gamepad: "PAD",
                                            phone: "TEL", computer: "PC", watch: "JAM", other: "BT" })
            Txt { anchors.centerIn: parent; text: tag.codes[Bt.kind(dr.dev)]; font.pixelSize: Theme.small; font.bold: true
                  color: dr.live ? (Theme.redacted ? Theme.bg : Theme.onAccent) : Theme.muted }
            // busy: tag outline pulses
            SequentialAnimation on opacity {
                running: dr.working && Ops.motion; loops: Animation.Infinite
                onRunningChanged: if (!running) tag.opacity = 1
                NumberAnimation { to: 0.35; duration: 450 } NumberAnimation { to: 1; duration: 450 }
            }
        }
        Column {
            anchors { left: tag.right; leftMargin: 12; right: acts.left; rightMargin: 10; verticalCenter: parent.verticalCenter }
            spacing: 2
            Txt { width: parent.width; text: Bt.label(dr.dev); color: dr.live ? Theme.hi : Theme.fg; font.bold: dr.live; elide: Text.ElideRight }
            Row {
                spacing: 8
                Txt { text: Bt.stateText(dr.dev); font.pixelSize: Theme.small; color: dr.live ? Theme.accent : dr.working ? Theme.warn : Theme.dim }
                Txt { visible: dr.bat >= 0; text: "· baterai " + dr.bat + "%"; font.pixelSize: Theme.small
                      color: dr.bat <= 15 ? Theme.danger : dr.bat <= 30 ? Theme.warn : Theme.muted }
                Txt { text: "· " + (dr.dev ? dr.dev.address : ""); font.pixelSize: Theme.small; color: Theme.dim }
            }
        }
        Row {
            id: acts
            anchors.right: parent.right; anchors.rightMargin: 10; anchors.verticalCenter: parent.verticalCenter
            spacing: 6
            opacity: dr.working ? 0.4 : 1
            enabled: !dr.working
            Act { visible: !!dr.dev && dr.dev.paired; text: "Lupakan"; danger: true; onClicked: Bt.forget(dr.dev) }
            Act { visible: dr.live; text: "Putuskan"; onClicked: Bt.disconnect(dr.dev) }
            Act { visible: !!dr.dev && dr.dev.paired && !dr.live; text: "Sambungkan"; primary: true; onClicked: Bt.connect(dr.dev) }
            Act { visible: !!dr.dev && !dr.dev.paired; text: "Pasangkan"; primary: true; onClicked: Bt.pair(dr.dev) }
        }
    }

    Txt { text: "Bluetooth"; font.bold: true; font.pixelSize: 18; color: Theme.hi }
    Txt { text: "Headset, speaker, mouse dan perangkat lain. Perangkat tersimpan tersambung sendiri saat menyala."
          color: Theme.muted; font.pixelSize: Theme.small; Layout.bottomMargin: 8; Layout.fillWidth: true; wrapMode: Text.Wrap }

    Txt { visible: !Bt.present; text: "Tidak ada adapter Bluetooth."; color: Theme.dim }

    // ---- power ----
    Item {
        visible: Bt.present
        Layout.fillWidth: true
        implicitHeight: 48
        Column {
            anchors { left: parent.left; right: pwT.left; rightMargin: 12; verticalCenter: parent.verticalCenter }
            spacing: 2
            Txt { text: "Bluetooth " + (Bt.enabled ? "nyala" : "mati"); color: Theme.fg; font.bold: Bt.enabled }
            Txt { width: parent.width; elide: Text.ElideRight; font.pixelSize: Theme.small; color: Bt.blocked ? Theme.danger : Theme.muted
                  text: Bt.blocked ? "diblokir rfkill; buka blokir dengan: rfkill unblock bluetooth"
                                   : (Bt.adapter ? Bt.adapter.name + " · " : "") + Bt.status() }
        }
        Toggle { id: pwT; anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter
                 on: Bt.enabled; busy: Bt.busy || Bt.blocked; onToggled: Bt.toggle() }
        Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: Theme.line; opacity: 0.6 }
    }

    // ---- connected + saved ----
    Head { visible: Bt.enabled && Bt.connected.length > 0; text: "TERSAMBUNG"; Layout.topMargin: 12 }
    Repeater { model: Bt.enabled ? Bt.connected : []; delegate: DevRow { required property var modelData; dev: modelData } }

    Head { visible: Bt.enabled && Bt.saved.length > 0; text: "TERSIMPAN"; Layout.topMargin: 12 }
    Repeater { model: Bt.enabled ? Bt.saved : []; delegate: DevRow { required property var modelData; dev: modelData } }

    // ---- nearby ----
    RowLayout {
        visible: Bt.enabled
        Layout.fillWidth: true; Layout.topMargin: 14
        Head { text: "DI SEKITAR" }
        Txt { visible: Bt.scanning; text: "memindai"; font.pixelSize: Theme.small; color: Theme.accent
              SequentialAnimation on opacity { running: Bt.scanning && Ops.motion; loops: Animation.Infinite
                  NumberAnimation { to: 0.3; duration: 600 } NumberAnimation { to: 1; duration: 600 } } }
        Item { Layout.fillWidth: true }
        Act { text: Bt.scanning ? "Berhenti" : "Cari perangkat"; primary: !Bt.scanning; onClicked: Bt.scan(!Bt.scanning) }
    }
    Txt {
        visible: Bt.enabled && Bt.nearby.length === 0
        Layout.fillWidth: true; wrapMode: Text.Wrap
        text: Bt.scanning ? "Mencari… pastikan perangkat dalam mode pairing (biasanya tahan tombol power/pairing beberapa detik)."
                          : "Tekan Cari perangkat untuk menemukan perangkat baru. Pencarian berhenti sendiri setelah 30 detik."
        color: Theme.dim; font.pixelSize: Theme.small
    }
    Repeater { model: Bt.enabled ? Bt.nearby : []; delegate: DevRow { required property var modelData; dev: modelData } }

    Item { Layout.preferredHeight: 8 }
}
