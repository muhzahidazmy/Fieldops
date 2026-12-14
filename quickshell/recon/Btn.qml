import QtQuick

// Control-center button / toggle.
// Hover: border brightens, a short accent tick slides in on the left.
// Press: scales down. Toggle on/off: fill floods in from the left.
Rectangle {
    id: b
    property alias text: t.text
    property string sub: ""
    property bool on: false
    property bool primary: false
    signal clicked()

    readonly property bool lit: on || primary
    implicitHeight: sub ? 50 : 32
    radius: Theme.radius
    clip: true
    color: ma.containsMouse ? Theme.panel2 : Theme.bg
    border.width: 1
    border.color: lit ? Theme.accent : ma.containsMouse ? Theme.muted : Theme.line
    scale: ma.pressed ? Theme.press : 1
    Behavior on color { ColorAnimation { duration: Theme.fast; easing.type: Theme.ease } }
    Behavior on border.color { ColorAnimation { duration: Theme.fast; easing.type: Theme.ease } }
    Behavior on scale { NumberAnimation { duration: Theme.fast; easing.type: Theme.ease } }

    // Accent flood for the "on" state.
    Rectangle {
        anchors { left: parent.left; top: parent.top; bottom: parent.bottom }
        width: b.lit ? parent.width : 0
        color: Theme.accent
        Behavior on width { NumberAnimation { duration: Theme.med; easing.type: Theme.ease } }
    }
    // Hover tick.
    Rectangle {
        visible: !b.lit
        anchors.verticalCenter: parent.verticalCenter
        x: ma.containsMouse ? 0 : -width
        width: 3; height: parent.height - 12
        color: Theme.accent
        Behavior on x { NumberAnimation { duration: Theme.fast; easing.type: Theme.ease } }
    }

    Column {
        anchors { left: parent.left; leftMargin: 12; right: parent.right; rightMargin: 8; verticalCenter: parent.verticalCenter }
        spacing: 1
        Txt { id: t; width: parent.width; font.bold: b.lit; color: b.lit ? Theme.onAccent : Theme.fg }
        Txt { visible: b.sub !== ""; width: parent.width; text: b.sub; font.pixelSize: Theme.small; color: b.lit ? Theme.onAccent : Theme.muted; opacity: b.on ? .85 : 1 }
    }
    MouseArea { id: ma; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: b.clicked() }
}
