import Quickshell
import Quickshell.Wayland
import QtQuick

// Toasts. Slide in from the right, slide out on dismiss, the rest glide into place.
// Hover: border lifts and a ✕ appears. A hairline along the bottom counts down the lifetime.
PanelWindow {
    id: win
    anchors { top: true; right: true }
    margins { top: Theme.gap; right: Theme.gap }
    implicitWidth: 320
    implicitHeight: 460
    exclusiveZone: 0
    color: "transparent"
    visible: Notifs.popups.count > 0 || hold.running
    mask: Region { item: lv.contentItem }
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "recon-notifs"
    BackgroundEffect.blurRegion: Region {
        regions: Array.from(lv.contentItem.children).filter(c => c.cardBlur !== undefined).map(c => c.cardBlur)
    }

    // Keep the surface mapped while the last toast animates out.
    Timer { id: hold; interval: Theme.med + 40 }
    Connections { target: Notifs.popups; function onCountChanged() { if (Notifs.popups.count === 0) hold.restart(); } }

    ListView {
        id: lv
        width: parent.width
        height: parent.height
        interactive: false
        spacing: 8
        model: Notifs.popups

        add: Transition {
            NumberAnimation { property: "x"; from: 48; to: 0; duration: Theme.med; easing.type: Theme.ease }
            NumberAnimation { property: "opacity"; from: 0; to: 1; duration: Theme.med }
        }
        remove: Transition {
            NumberAnimation { property: "x"; to: 64; duration: Theme.med; easing.type: Easing.InCubic }
            NumberAnimation { property: "opacity"; to: 0; duration: Theme.med }
        }
        displaced: Transition {
            NumberAnimation { properties: "y"; duration: Theme.med; easing.type: Theme.ease }
        }

        delegate: Rectangle {
            id: card
            required property var model
            required property int index
            property Region cardBlur: Region { item: card; radius: Theme.radius }
            width: lv.width
            height: body.implicitHeight + 22
            color: Theme.glassPanel
            radius: Theme.radius
            clip: true
            border.width: 1
            border.color: model.critical ? Theme.danger : ma.containsMouse ? Theme.muted : Theme.line
            scale: ma.pressed ? Theme.press : 1
            Behavior on border.color { ColorAnimation { duration: Theme.fast } }
            Behavior on scale { NumberAnimation { duration: Theme.fast; easing.type: Theme.ease } }

            Rectangle {   // left severity rule grows in
                width: 2; x: 0
                anchors.verticalCenter: parent.verticalCenter
                height: ma.containsMouse || card.model.critical ? parent.height : parent.height * 0.4
                color: card.model.critical ? Theme.danger : Theme.accent
                Behavior on height { NumberAnimation { duration: Theme.fast; easing.type: Theme.ease } }
            }
            Column {
                id: body
                x: 14; y: 10
                width: parent.width - 44
                spacing: 2
                Txt { width: parent.width; text: card.model.title; font.bold: true; color: card.model.critical ? Theme.danger : Theme.hi }
                Txt { width: parent.width; text: card.model.body; color: Theme.muted; font.pixelSize: Theme.small; wrapMode: Text.Wrap; maximumLineCount: 3; textFormat: Text.PlainText }
            }
            Txt {
                anchors { right: parent.right; rightMargin: 12; top: parent.top; topMargin: 9 }
                text: "✕"
                color: Theme.muted
                opacity: ma.containsMouse ? 1 : 0
                Behavior on opacity { NumberAnimation { duration: Theme.fast } }
            }
            Rectangle {   // lifetime countdown
                id: life
                anchors.bottom: parent.bottom
                height: 1
                width: parent.width
                color: card.model.critical ? Theme.danger : Theme.accent
                opacity: 0.7
                visible: (card.model.ttl || 0) > 0
                NumberAnimation on width {
                    running: Theme.motion && (card.model.ttl || 0) > 0
                    from: card.width; to: 0
                    duration: card.model.ttl || 5000
                }
            }
            MouseArea { id: ma; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: Notifs.drop(card.model.id) }
        }
    }
}
