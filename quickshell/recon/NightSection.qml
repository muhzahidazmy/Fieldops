import Quickshell
import QtQuick
import QtQuick.Layouts

// Settings → Layar → Mode malam: off / scheduled / always, colour temperature, schedule.
ColumnLayout {
    id: ns
    spacing: 8

    RowLayout {
        Layout.fillWidth: true
        Txt { text: "MODE MALAM"; color: Theme.muted; font.pixelSize: Theme.small; font.letterSpacing: 1.5 }
        Item { Layout.fillWidth: true }
        Txt { text: Night.active ? "aktif · " + Night.temp + "K" : Night.mode === "auto" ? "menunggu " + Night.sunset : "mati"
              font.pixelSize: Theme.small; font.bold: Night.active; color: Night.active ? Theme.warn : Theme.dim }
    }

    Rectangle {
        visible: Night.conflict && Night.mode !== "off"
        Layout.fillWidth: true
        implicitHeight: cw.implicitHeight + 16
        radius: Theme.radius
        color: Theme.a(Theme.warn, 0.12); border.width: 1; border.color: Theme.warn
        Txt { id: cw; x: 10; y: 8; width: parent.width - 20; wrapMode: Text.Wrap; font.pixelSize: Theme.small; color: Theme.warn
              text: "Night light lama masih memegang layar, jadi setelan di sini belum berlaku. Cari service-nya: systemctl --user list-units | grep -i night, lalu disable --now." }
    }

    // ---- mode: segmented ----
    Row {
        Layout.fillWidth: true
        spacing: 0
        Repeater {
            model: [["off", "Mati"], ["auto", "Terjadwal"], ["on", "Selalu nyala"]]
            delegate: Rectangle {
                id: sg
                required property var modelData
                required property int index
                readonly property bool on: Night.mode === modelData[0]
                width: (ns.width) / 3; height: 34
                radius: Theme.radius
                color: on ? (Theme.redacted ? Theme.fg : Theme.a(Theme.accent, 0.12)) : sgMa.containsMouse ? Theme.panel2 : "transparent"
                border.width: 1; border.color: on ? Theme.accent : Theme.line
                z: on ? 1 : 0
                scale: sgMa.pressed ? Theme.press : 1
                Behavior on color { ColorAnimation { duration: Theme.fast } }
                Behavior on scale { NumberAnimation { duration: Theme.fast } }
                Txt { anchors.centerIn: parent; text: sg.modelData[1]; font.bold: sg.on
                      color: sg.on ? (Theme.redacted ? Theme.bg : Theme.hi) : Theme.fg }
                MouseArea { id: sgMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: Night.setMode(sg.modelData[0]) }
            }
        }
    }

    // ---- temperature ----
    RowLayout {
        Layout.fillWidth: true; Layout.topMargin: 6
        Txt { text: "Kehangatan"; color: Theme.fg }
        Item { Layout.fillWidth: true }
        Txt { text: (slider.dragging ? slider.live : Night.temp) + "K"; color: Theme.hi; font.bold: true }
    }
    Item {
        id: slider
        Layout.fillWidth: true
        implicitHeight: 24
        readonly property int lo: 2000
        readonly property int hi: 6000
        property bool dragging: false
        property int live: Night.temp
        // warm (left) → neutral (right); the knob sits at the current temperature
        function kAt(x) { return Math.round((lo + (hi - lo) * Math.max(0, Math.min(1, x / width))) / 100) * 100; }
        readonly property real frac: ((dragging ? live : Night.temp) - lo) / (hi - lo)
        Rectangle {
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width; height: 8
            radius: Theme.redacted ? 0 : 4
            border.width: 1; border.color: Theme.line
            gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop { position: 0.0; color: "#ff8a1f" }
                GradientStop { position: 0.45; color: "#ffbf6e" }
                GradientStop { position: 1.0; color: "#fff4e6" }
            }
            opacity: Night.mode === "off" ? 0.35 : 1
        }
        Rectangle {
            x: slider.frac * (slider.width - width); anchors.verticalCenter: parent.verticalCenter
            width: 14; height: 20
            radius: Theme.redacted ? 0 : 3
            color: Theme.bg; border.width: 2; border.color: Theme.hi
            Behavior on x { enabled: !slider.dragging; NumberAnimation { duration: Theme.fast; easing.type: Theme.ease } }
        }
        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onPressed: m => { slider.dragging = true; slider.live = slider.kAt(m.x); }
            onPositionChanged: m => { if (pressed) slider.live = slider.kAt(m.x); }
            onReleased: { Night.setTemp(slider.live); slider.dragging = false; }
            onWheel: w => Night.setTemp(Night.temp + (w.angleDelta.y > 0 ? 100 : -100))
        }
    }
    Flow {
        Layout.fillWidth: true
        spacing: 6
        Repeater {
            model: [[4500, "Lembut"], [3800, "Hangat"], [3200, "Malam"], [2500, "Lilin"]]
            delegate: Rectangle {
                id: pc
                required property var modelData
                readonly property bool on: Night.temp === modelData[0]
                width: pcT.implicitWidth + 20; height: 26
                radius: Theme.radius
                color: on ? Theme.a(Theme.warn, 0.15) : pcMa.containsMouse ? Theme.panel2 : "transparent"
                border.width: 1; border.color: on ? Theme.warn : pcMa.containsMouse ? Theme.muted : Theme.line
                Txt { id: pcT; anchors.centerIn: parent; text: pc.modelData[1] + "  " + pc.modelData[0] + "K"; font.pixelSize: Theme.small
                      color: pc.on ? Theme.warn : Theme.fg }
                MouseArea { id: pcMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: Night.setTemp(pc.modelData[0]) }
            }
        }
    }

    // ---- schedule ----
    RowLayout {
        visible: Night.mode === "auto"
        Layout.fillWidth: true; Layout.topMargin: 4
        spacing: 12
        Field { Layout.preferredWidth: 120; label: "Mulai (JJ:MM)"; value: Night.sunset; placeholder: "18:00"; onCommitted: v => Night.setTimes(v.trim(), "") }
        Field { Layout.preferredWidth: 120; label: "Selesai (JJ:MM)"; value: Night.sunrise; placeholder: "06:00"; onCommitted: v => Night.setTimes("", v.trim()) }
        Txt { Layout.fillWidth: true; Layout.alignment: Qt.AlignBottom; Layout.bottomMargin: 6; wrapMode: Text.Wrap
              text: "Layar menghangat pelan-pelan selama 30 menit di sekitar jam mulai dan selesai."
              color: Theme.dim; font.pixelSize: Theme.small }
    }
    Rectangle { Layout.fillWidth: true; Layout.topMargin: 6; height: 1; color: Theme.line; opacity: 0.6 }
}
