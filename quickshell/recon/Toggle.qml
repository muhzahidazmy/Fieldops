import QtQuick

// Small on/off switch. Knob slides, track floods with the accent; dims while `busy`.
Rectangle {
    id: t
    property bool on: false
    property bool busy: false
    signal toggled()
    implicitWidth: 36; implicitHeight: 20
    radius: Theme.redacted ? 0 : height / 2
    color: on ? Theme.accent : Theme.panel2
    border.width: 1
    border.color: on ? Theme.accent : ma.containsMouse ? Theme.muted : Theme.line
    opacity: busy ? 0.55 : 1
    Behavior on color { ColorAnimation { duration: Theme.fast } }
    Behavior on border.color { ColorAnimation { duration: Theme.fast } }
    Rectangle {
        width: t.height - 6; height: width
        radius: Theme.redacted ? 0 : width / 2
        y: 3
        x: t.on ? t.width - width - 3 : 3
        color: t.on ? Theme.onAccent : Theme.muted
        Behavior on x { NumberAnimation { duration: Theme.fast; easing.type: Theme.ease } }
    }
    MouseArea { id: ma; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; enabled: !t.busy; onClicked: t.toggled() }
}
