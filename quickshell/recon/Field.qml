import QtQuick

// Single-line input that commits on Enter or focus loss.
// Focus: border fades to accent and an accent underline sweeps left→right.
// Commit: a brief accent flash confirms the value was saved.
Rectangle {
    id: f
    property string label: ""
    property string value: ""
    property string placeholder: ""
    signal committed(string v)
    implicitHeight: 52
    color: "transparent"

    Txt { id: lab; text: f.label; color: input.activeFocus ? Theme.accent : Theme.muted; font.pixelSize: Theme.small }
    Rectangle {
        id: box
        anchors { top: lab.bottom; topMargin: 4; left: parent.left; right: parent.right }
        height: 30
        radius: Theme.radius
        clip: true
        color: hov.containsMouse && !input.activeFocus ? Theme.panel2 : Theme.bg
        border.width: 1
        border.color: input.activeFocus ? Theme.accent : hov.containsMouse ? Theme.muted : Theme.line
        Behavior on color { ColorAnimation { duration: Theme.fast } }
        Behavior on border.color { ColorAnimation { duration: Theme.fast } }

        Rectangle {   // commit flash
            id: flash
            anchors.fill: parent
            color: Theme.accent
            opacity: 0
        }
        Rectangle {   // focus sweep
            anchors.bottom: parent.bottom
            height: 2
            width: input.activeFocus ? parent.width : 0
            color: Theme.accent
            Behavior on width { NumberAnimation { duration: Theme.med; easing.type: Theme.ease } }
        }
        MouseArea { id: hov; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.IBeamCursor; onPressed: mouse => { input.forceActiveFocus(); mouse.accepted = false; } }

        TextInput {
            id: input
            anchors { fill: parent; leftMargin: 10; rightMargin: 10 }
            verticalAlignment: TextInput.AlignVCenter
            text: f.value
            color: Theme.hi
            selectionColor: Theme.accent
            selectedTextColor: Theme.onAccent
            font.family: Theme.font
            font.pixelSize: Theme.size
            clip: true
            function commit() { f.committed(text.trim()); flashAnim.restart(); }
            onAccepted: { commit(); focus = false; }
            onActiveFocusChanged: if (!activeFocus && text.trim() !== f.value) commit()
            Txt { visible: !input.text && !input.activeFocus; text: f.placeholder; color: Theme.dim; anchors.verticalCenter: parent.verticalCenter }
        }
    }
    SequentialAnimation {
        id: flashAnim
        NumberAnimation { target: flash; property: "opacity"; to: 0.35; duration: Theme.fast / 2 }
        NumberAnimation { target: flash; property: "opacity"; to: 0; duration: Theme.slow; easing.type: Theme.ease }
    }
}
