import Quickshell
import Quickshell.Services.SystemTray
import Quickshell.Widgets
import QtQuick

// System tray (StatusNotifierItem): background apps like Proton VPN, Claude, Discord.
// Left click opens the app, right click its menu, middle click its secondary action.
Row {
    id: tray
    required property var window
    spacing: 6

    Repeater {
        model: SystemTray.items.values
        delegate: Item {
            id: slot
            required property var modelData
            width: 22; height: 22
            anchors.verticalCenter: parent.verticalCenter
            scale: ma.pressed ? 0.86 : ma.containsMouse && Theme.motion ? 1.12 : 1
            Behavior on scale { NumberAnimation { duration: Theme.fast; easing.type: Theme.ease } }

            // Dark monochrome icons disappear on the ink bar: detect them and add a light chip.
            property bool dark: false
            Rectangle {
                anchors.fill: parent
                radius: Theme.redacted ? 0 : 3
                color: slot.dark ? Theme.fg : (ma.containsMouse ? Theme.panel2 : "transparent")
                Behavior on color { ColorAnimation { duration: Theme.fast } }
            }
            IconImage {
                anchors.centerIn: parent
                implicitSize: 16
                source: slot.modelData.icon
                asynchronous: true
                mipmap: true
                onSourceChanged: probe.restart()
                Component.onCompleted: probe.restart()
            }
            Rectangle {   // attention dot (e.g. new message), gently blinking
                id: attn
                visible: slot.modelData.status === Status.NeedsAttention
                SequentialAnimation on opacity {
                    running: attn.visible && Theme.motion
                    loops: Animation.Infinite
                    NumberAnimation { to: 0.25; duration: 700 }
                    NumberAnimation { to: 1; duration: 700 }
                }
                width: 6; height: 6; radius: 3
                anchors { right: parent.right; top: parent.top }
                color: Theme.warn
            }

            Timer {
                id: probe
                interval: 400
                onTriggered: {
                    if (sampler.url) sampler.unloadImage(sampler.url);
                    sampler.url = String(slot.modelData.icon || "");
                    if (sampler.url) { sampler.loadImage(sampler.url); if (sampler.isImageLoaded(sampler.url)) sampler.requestPaint(); }
                }
            }
            Canvas {
                id: sampler
                property string url: ""
                width: 16; height: 16; opacity: 0
                onImageLoaded: requestPaint()
                onPaint: {
                    const ctx = getContext("2d");
                    ctx.clearRect(0, 0, width, height);
                    if (!url || !isImageLoaded(url)) return;
                    ctx.drawImage(url, 0, 0, width, height);
                    const d = ctx.getImageData(0, 0, width, height).data;
                    let sum = 0, n = 0;
                    for (let i = 0; i < d.length; i += 4) {
                        if (d[i + 3] < 90) continue;
                        sum += (0.2126 * d[i] + 0.7152 * d[i + 1] + 0.0722 * d[i + 2]) / 255; n++;
                    }
                    slot.dark = n > 6 && sum / n < 0.22;
                    unloadImage(url);
                }
            }

            MouseArea {
                id: ma
                anchors.fill: parent
                hoverEnabled: true
                acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
                cursorShape: Qt.PointingHandCursor
                onClicked: mouse => {
                    const it = slot.modelData;
                    if (mouse.button === Qt.RightButton || (mouse.button === Qt.LeftButton && it.onlyMenu)) {
                        if (it.hasMenu) {
                            // Themed menu instead of the app's native one (it ignores the rice).
                            const p = slot.mapToItem(null, slot.width / 2, 0);
                            Ops.openTrayMenu(it, p.x);
                        }
                    } else if (mouse.button === Qt.MiddleButton) {
                        it.secondaryActivate();
                    } else {
                        it.activate();
                    }
                }
                onWheel: wheel => slot.modelData.scroll(wheel.angleDelta.y / 120, false)
            }
        }
    }
}
