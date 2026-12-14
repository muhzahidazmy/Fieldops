import QtQuick

// label · bar · value row.
Item {
    id: m
    property string label: ""
    property real value: 0          // 0..1
    property string text: ""
    property color fill: value >= 0.9 ? Theme.danger : value >= 0.75 ? Theme.warn : Theme.accent
    implicitHeight: 18

    Txt { id: l; width: 44; anchors.verticalCenter: parent.verticalCenter; text: m.label; color: Theme.muted; font.pixelSize: Theme.small }
    Rectangle {
        anchors { left: l.right; right: v.left; rightMargin: 10; verticalCenter: parent.verticalCenter }
        height: 8; radius: Theme.redacted ? 0 : 2
        color: Theme.panel2
        Rectangle {
            width: parent.width * Math.max(0, Math.min(1, m.value)); height: parent.height; radius: parent.radius
            color: m.fill
            Behavior on width { NumberAnimation { duration: 400; easing.type: Easing.OutCubic } }
            Behavior on color { ColorAnimation { duration: Theme.med } }
        }
    }
    Txt {
        id: v
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        width: 92
        horizontalAlignment: Text.AlignRight
        text: m.text
        font.pixelSize: Theme.small
    }
}
