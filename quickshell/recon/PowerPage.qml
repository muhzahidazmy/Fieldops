import Quickshell
import QtQuick
import QtQuick.Layouts

// Settings → Daya: battery status, power mode, charge limit.
ColumnLayout {
    id: pp
    spacing: 6
    onVisibleChanged: if (visible) Power.loadLimit()

    component Head: Txt { color: Theme.muted; font.pixelSize: Theme.small; font.letterSpacing: 1.5 }
    component Stat: Column {
        property string k: ""
        property string v: ""
        property color vc: Theme.hi
        spacing: 2
        Txt { text: parent.k; color: Theme.dim; font.pixelSize: Theme.small }
        Txt { text: parent.v; color: parent.vc; font.bold: true }
    }

    Txt { text: "Daya"; font.bold: true; font.pixelSize: 18; color: Theme.hi }
    Txt { text: "Baterai, mode daya dan batas pengisian."; color: Theme.muted; font.pixelSize: Theme.small; Layout.bottomMargin: 10 }

    // ---- battery ----
    Txt { visible: !Power.present; text: "Tidak ada baterai terdeteksi."; color: Theme.dim }
    RowLayout {
        visible: Power.present
        Layout.fillWidth: true
        spacing: 22
        // big battery
        Item {
            Layout.preferredWidth: 132; Layout.preferredHeight: 60
            readonly property color tone: Power.charging ? Theme.accent : Power.critical ? Theme.danger : Power.low ? Theme.warn : Theme.fg
            Rectangle {
                id: big
                width: 122; height: 60
                radius: Theme.redacted ? 0 : 6
                color: "transparent"; border.width: 2; border.color: parent.tone
                Rectangle {
                    x: 5; y: 5; height: parent.height - 10
                    width: (parent.width - 10) * Power.pct / 100
                    radius: Theme.redacted ? 0 : 3
                    color: Theme.a(parent.parent.tone, 0.85)
                    Behavior on width { NumberAnimation { duration: Theme.slow; easing.type: Theme.ease } }
                }
                // charge-limit marker
                Rectangle {
                    visible: Power.limitOn && Power.limitEnd > 0 && Power.limitEnd < 100
                    x: 5 + (parent.width - 10) * Power.limitEnd / 100; y: 2
                    width: 2; height: parent.height - 4; color: Theme.net
                }
                Txt { anchors.centerIn: parent; text: Power.pct + "%"; font.pixelSize: 22; font.bold: true
                      color: Power.pct > 55 ? Theme.bg : Theme.hi }
            }
            Rectangle { x: 123; y: 20; width: 6; height: 20; radius: Theme.redacted ? 0 : 2; color: parent.tone }
        }
        Column {
            Layout.fillWidth: true
            spacing: 4
            Txt { text: Power.stateText() + (Power.timeText() ? "  ·  " + Power.timeText() : ""); color: Theme.hi; font.bold: true }
            Txt { visible: Power.rate > 0.1; text: (Power.charging ? "masuk " : "pemakaian ") + Power.rate.toFixed(1) + " W"
                  color: Power.rate > 30 && !Power.charging ? Theme.warn : Theme.muted; font.pixelSize: Theme.small }
            Txt { visible: Power.dev && Power.dev.model !== ""; text: Power.dev ? Power.dev.model : ""; color: Theme.dim; font.pixelSize: Theme.small }
        }
    }
    RowLayout {
        visible: Power.present
        Layout.fillWidth: true; Layout.topMargin: 10
        spacing: 28
        Stat { k: "energi"; v: Power.energy.toFixed(1) + " / " + Power.energyFull.toFixed(1) + " Wh" }
        Stat { visible: Power.health > 0; k: "kesehatan"; v: Math.round(Power.health) + "%"
               vc: Power.health < 60 ? Theme.danger : Power.health < 80 ? Theme.warn : Theme.ok }
        Stat { k: "sumber"; v: Power.onBattery ? "baterai" : "charger"; vc: Power.onBattery ? Theme.hi : Theme.accent }
        Item { Layout.fillWidth: true }
    }

    // ---- power mode ----
    Head { text: "MODE DAYA"; Layout.topMargin: 18 }
    RowLayout {
        Layout.fillWidth: true
        spacing: 10
        Repeater {
            model: [["saver", "Hemat daya", "CPU ditahan, layar & kipas lebih tenang, baterai lebih awet"],
                    ["balanced", "Seimbang", "default; kinerja naik saat dibutuhkan"],
                    ["performance", "Performa", "CPU penuh untuk build, hashcat, VM; boros baterai & panas"]]
            delegate: Rectangle {
                id: mc
                required property var modelData
                readonly property bool on: Power.profileKey === modelData[0]
                readonly property bool avail: modelData[0] !== "performance" || Power.hasPerformance
                Layout.fillWidth: true; Layout.preferredHeight: 96
                radius: Theme.radius
                color: on ? (Theme.redacted ? Theme.fg : Theme.a(Theme.accent, 0.08)) : mcMa.containsMouse ? Theme.panel2 : Theme.bg
                border.width: on ? 2 : 1
                border.color: on ? Theme.accent : mcMa.containsMouse ? Theme.muted : Theme.line
                opacity: avail ? 1 : 0.4
                scale: mcMa.pressed ? Theme.press : 1
                Behavior on color { ColorAnimation { duration: Theme.fast } }
                Behavior on scale { NumberAnimation { duration: Theme.fast } }
                // level bars: 1 / 2 / 3
                Row {
                    x: 12; y: 14; spacing: 3
                    Repeater {
                        model: 3
                        Rectangle {
                            required property int index
                            width: 5; height: 6 + index * 4; anchors.bottom: parent.bottom
                            radius: Theme.redacted ? 0 : 1
                            readonly property int lvl: mc.modelData[0] === "saver" ? 1 : mc.modelData[0] === "balanced" ? 2 : 3
                            color: index < lvl ? (mc.on ? (Theme.redacted ? Theme.bg : Theme.accent) : Theme.muted) : Theme.line
                        }
                    }
                }
                Txt { x: 12; y: 34; text: mc.modelData[1]; font.bold: true
                      color: mc.on ? (Theme.redacted ? Theme.bg : Theme.hi) : Theme.fg }
                Txt { x: 12; y: 54; width: parent.width - 24; text: mc.modelData[2]; wrapMode: Text.Wrap; maximumLineCount: 2; elide: Text.ElideRight
                      font.pixelSize: Theme.small; color: mc.on ? (Theme.redacted ? Theme.panel2 : Theme.muted) : Theme.dim }
                Txt { anchors.right: parent.right; anchors.rightMargin: 12; y: 12; visible: mc.on; text: "aktif"
                      font.pixelSize: Theme.small; font.bold: true; color: Theme.redacted ? Theme.bg : Theme.accent }
                MouseArea { id: mcMa; anchors.fill: parent; enabled: mc.avail; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                            onClicked: Power.setProfile(mc.modelData[0]) }
            }
        }
    }
    Txt { visible: Power.degraded !== ""; text: "Performa dikurangi: " + Power.degraded; color: Theme.warn; font.pixelSize: Theme.small }

    // ---- charge limit ----
    Head { visible: Power.present && Power.limitSupported; text: "UMUR BATERAI"; Layout.topMargin: 18 }
    Item {
        visible: Power.present && Power.limitSupported
        Layout.fillWidth: true
        implicitHeight: Math.max(44, lc.implicitHeight + 16)
        Column {
            id: lc
            anchors { left: parent.left; right: lt.left; rightMargin: 12; verticalCenter: parent.verticalCenter }
            spacing: 2
            Txt { width: parent.width; text: "Batasi pengisian " + Power.limitStart + "–" + Power.limitEnd + "%"; color: Theme.fg }
            Txt { width: parent.width; wrapMode: Text.Wrap; color: Theme.muted; font.pixelSize: Theme.small
                  text: "Berhenti mengisi di " + Power.limitEnd + "%, mulai lagi di bawah " + Power.limitStart + "%. Cocok kalau laptop lebih sering dicolok."
                        + (Power.health > 0 ? " Kesehatan baterai sekarang " + Math.round(Power.health) + "%." : "") }
        }
        Toggle { id: lt; anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter
                 on: Power.limitOn; busy: Power.limitBusy; onToggled: Power.setLimit(!Power.limitOn) }
        Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: Theme.line; opacity: 0.6 }
    }
    Item { Layout.preferredHeight: 8 }
}
