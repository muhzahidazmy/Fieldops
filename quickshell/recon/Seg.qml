import QtQuick
import QtQuick.Layouts

// One bar cell: padded row, hairline divider, optional click.
// Clickable cells: bg fades in on hover, an accent rule grows from the centre
// along the edge facing the windows, and the content dips while pressed.
Rectangle {
    id: seg
    default property alias content: row.data
    property bool clickable: false
    property bool dividerLeft: false
    property bool active: false          // e.g. panel this cell opens is open
    property color fill: "transparent"
    signal clicked()

    readonly property bool hot: clickable && ma.containsMouse

    Layout.fillHeight: true
    implicitWidth: row.implicitWidth + 24
    color: hot && fill.a === 0 ? Theme.panel : active && fill.a === 0 ? Theme.panel2 : fill
    Behavior on color { ColorAnimation { duration: Theme.fast; easing.type: Theme.ease } }

    Row {
        id: row
        anchors.centerIn: parent
        spacing: 9
        scale: ma.pressed ? Theme.press : 1
        opacity: ma.pressed ? 0.75 : 1
        Behavior on scale { NumberAnimation { duration: Theme.fast; easing.type: Theme.ease } }
        Behavior on opacity { NumberAnimation { duration: Theme.fast } }
    }

    // Hover rule, on the edge toward the windows.
    Rectangle {
        anchors.horizontalCenter: parent.horizontalCenter
        y: Theme.barBottom ? 0 : parent.height - height
        height: 2
        width: seg.hot || seg.active ? parent.width - 12 : 0
        color: Theme.accent
        opacity: seg.hot || seg.active ? 1 : 0
        Behavior on width { NumberAnimation { duration: Theme.med; easing.type: Theme.ease } }
        Behavior on opacity { NumberAnimation { duration: Theme.fast } }
    }

    // Event flash: a colour wash sweeps across the cell, `times` pulses.
    function flash(c, times) { flashRect.color = c; flashAnim.loops = times || 1; flashAnim.restart(); }
    Rectangle {
        id: flashRect
        z: -1
        anchors { top: parent.top; bottom: parent.bottom; left: parent.left }
        width: 0; opacity: 0
    }
    SequentialAnimation {
        id: flashAnim
        PropertyAction { target: flashRect; property: "width"; value: 0 }
        PropertyAction { target: flashRect; property: "opacity"; value: 0.55 }
        NumberAnimation { target: flashRect; property: "width"; to: seg.width; duration: Theme.motion ? 220 : 0; easing.type: Theme.ease }
        NumberAnimation { target: flashRect; property: "opacity"; to: 0; duration: Theme.motion ? 420 : 0; easing.type: Theme.ease }
    }

    Rectangle {
        width: 1; height: parent.height; color: Theme.line
        anchors.right: seg.dividerLeft ? undefined : parent.right
        anchors.left: seg.dividerLeft ? parent.left : undefined
        Behavior on color { ColorAnimation { duration: Theme.slow } }
    }
    MouseArea {
        id: ma
        anchors.fill: parent
        enabled: seg.clickable
        hoverEnabled: true
        cursorShape: seg.clickable ? Qt.PointingHandCursor : Qt.ArrowCursor
        onClicked: seg.clicked()
    }
}
