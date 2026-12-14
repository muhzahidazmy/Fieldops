import Quickshell
import QtQuick

// Desktop widget card: "01 · TITLE" header, optional right-hand meta, content below.
// Hover: corner tick stretches, border lifts, card rises 2px.
// enter(): staggered fade/slide-in (used on load and when peeking).
Rectangle {
    id: card
    property string tag: "01"
    property string title: ""
    property string meta: ""
    property color metaColor: Theme.muted
    property int order: 0
    default property alias content: body.data
    property real pad: 16
    readonly property Region cardBlur: Region { item: card; radius: Theme.radius }
    readonly property bool hot: hover.hovered

    implicitHeight: head.height + body.childrenRect.height + pad * 2 + 10
    color: Theme.a(Theme.panel, Ops.monOpen ? Theme.glassAlpha + 0.08 : 0.82)
    radius: Theme.radius
    border.width: 1
    border.color: hot ? Theme.muted : Theme.line
    Behavior on color { ColorAnimation { duration: Theme.slow } }
    Behavior on border.color { ColorAnimation { duration: Theme.fast } }

    property real lift: hot && Theme.motion ? -2 : 0
    property real enterY: 0
    Behavior on lift { NumberAnimation { duration: Theme.fast; easing.type: Theme.ease } }
    transform: Translate { y: card.lift + card.enterY }

    function enter() {
        if (!Theme.motion) { opacity = 1; enterY = 0; return; }
        enterAnim.restart();
    }
    SequentialAnimation {
        id: enterAnim
        PropertyAction { target: card; property: "opacity"; value: 0 }
        PropertyAction { target: card; property: "enterY"; value: 10 }
        PauseAnimation { duration: card.order * 45 }
        ParallelAnimation {
            NumberAnimation { target: card; property: "opacity"; to: 1; duration: Theme.slow; easing.type: Theme.ease }
            NumberAnimation { target: card; property: "enterY"; to: 0; duration: Theme.slow; easing.type: Theme.ease }
        }
    }

    HoverHandler { id: hover }

    // Corner tick: the one accent on every card.
    Rectangle {
        x: 0; y: 0; height: Theme.ring + 1; color: Theme.accent
        width: card.hot ? 40 : 14
        Behavior on width { NumberAnimation { duration: Theme.med; easing.type: Theme.ease } }
    }
    Rectangle {
        x: 0; y: 0; width: Theme.ring + 1; color: Theme.accent
        height: card.hot ? 40 : 14
        Behavior on height { NumberAnimation { duration: Theme.med; easing.type: Theme.ease } }
    }

    Item {
        id: head
        x: card.pad; y: card.pad
        width: card.width - card.pad * 2
        height: 16
        Row {
            spacing: 8
            anchors.verticalCenter: parent.verticalCenter
            Txt { text: Theme.redacted ? "§" + card.tag : card.tag; color: Theme.accent; font.pixelSize: Theme.small; font.bold: true }
            Txt { text: card.title; color: card.hot ? Theme.fg : Theme.muted; font.pixelSize: Theme.small; font.letterSpacing: 1.5 }
        }
        Txt { anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter; text: card.meta; color: card.metaColor; font.pixelSize: Theme.small }
    }
    Item {
        id: body
        x: card.pad; y: head.y + head.height + 10
        width: card.width - card.pad * 2
        height: childrenRect.height
    }
}
