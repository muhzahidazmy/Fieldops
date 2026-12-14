import Quickshell
import Quickshell.Wayland
import QtQuick

// Themed tray menu (replaces the app's native Qt/GTK menu, which ignores the rice).
// Opened by right-clicking a tray icon. Supports separators, checkboxes/radios,
// disabled rows and submenus (drill-in with a back row). Esc or click outside closes.
PanelWindow {
    id: tm
    anchors { top: true; bottom: true; left: true; right: true }
    exclusiveZone: 0
    color: "transparent"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "recon-traymenu"
    WlrLayershell.keyboardFocus: Ops.trayItem ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None
    BackgroundEffect.blurRegion: Region { item: box; radius: Theme.radius }

    property real t: Ops.trayItem ? 1 : 0
    Behavior on t { NumberAnimation { duration: Theme.med; easing.type: Theme.ease } }
    visible: Ops.trayItem !== null || t > 0.001

    // Submenu stack of QsMenuHandles; empty = the item's root menu.
    property var stack: []
    readonly property var current: stack.length ? stack[stack.length - 1] : (Ops.trayItem ? Ops.trayItem.menu : null)
    Connections { target: Ops; function onTrayItemChanged() { tm.stack = []; if (Ops.trayItem) box.forceActiveFocus(); } }

    function close() { Ops.trayItem = null; }

    QsMenuOpener { id: opener; menu: tm.current }

    MouseArea { anchors.fill: parent; onClicked: tm.close() }

    Rectangle {
        id: box
        focus: true
        Keys.onEscapePressed: tm.stack.length ? tm.stack = tm.stack.slice(0, -1) : tm.close()
        width: 248
        height: list.height + 12
        x: Math.max(Theme.gap, Math.min(tm.width - width - Theme.gap, Ops.trayX - width / 2))
        y: Theme.barBottom ? tm.height - height - Theme.gap : Theme.gap
        color: Theme.glassPanel
        radius: Theme.radius
        border.width: 1
        border.color: Theme.line
        opacity: tm.t
        transform: Translate { y: (1 - tm.t) * (Theme.barBottom ? 10 : -10) }
        MouseArea { anchors.fill: parent }   // swallow clicks inside

        // Accent corner, matches the cards.
        Rectangle { width: 14; height: Theme.ring + 1; color: Theme.accent }
        Rectangle { width: Theme.ring + 1; height: 14; color: Theme.accent }

        Column {
            id: list
            x: 6; y: 6
            width: parent.width - 12

            // Back row inside submenus.
            Row {
                id: back
                visible: tm.stack.length > 0
                height: visible ? 30 : 0
                spacing: 8
                leftPadding: 10
                Txt { text: "‹"; color: Theme.accent; font.bold: true; anchors.verticalCenter: parent.verticalCenter }
                Txt { text: "kembali"; color: Theme.muted; font.pixelSize: Theme.small; anchors.verticalCenter: parent.verticalCenter }
                TapHandler { onTapped: tm.stack = tm.stack.slice(0, -1) }
            }

            Repeater {
                model: opener.children
                delegate: Item {
                    id: row
                    required property var modelData
                    required property int index
                    width: list.width
                    height: modelData.isSeparator ? 9 : 30
                    readonly property bool hot: ma.containsMouse && modelData.enabled && !modelData.isSeparator

                    // Staggered entrance each time the menu (or a submenu) opens.
                    opacity: 0
                    property real dy: 4
                    transform: Translate { y: row.dy }
                    Component.onCompleted: enter.start()
                    SequentialAnimation {
                        id: enter
                        PauseAnimation { duration: Theme.motion ? row.index * 18 : 0 }
                        ParallelAnimation {
                            NumberAnimation { target: row; property: "opacity"; to: 1; duration: Theme.med; easing.type: Theme.ease }
                            NumberAnimation { target: row; property: "dy"; to: 0; duration: Theme.med; easing.type: Theme.ease }
                        }
                    }

                    Rectangle {
                        visible: row.modelData.isSeparator
                        anchors.centerIn: parent
                        width: parent.width - 16; height: 1
                        color: Theme.line
                    }

                    Rectangle {
                        visible: !row.modelData.isSeparator
                        anchors.fill: parent
                        radius: Theme.redacted ? 0 : 3
                        color: ma.pressed && row.hot ? Theme.a(Theme.accent, 0.28) : row.hot ? Theme.panel2 : "transparent"
                        Behavior on color { ColorAnimation { duration: Theme.fast } }
                        // Hover tick
                        Rectangle {
                            anchors.verticalCenter: parent.verticalCenter
                            x: 0; width: 2
                            height: row.hot ? parent.height - 10 : 0
                            color: Theme.accent
                            Behavior on height { NumberAnimation { duration: Theme.fast; easing.type: Theme.ease } }
                        }
                    }

                    // Check / radio mark
                    Txt {
                        visible: !row.modelData.isSeparator && row.modelData.buttonType !== QsMenuButtonType.None
                        x: 10; anchors.verticalCenter: parent.verticalCenter
                        text: row.modelData.checkState === Qt.Checked ? (row.modelData.buttonType === QsMenuButtonType.RadioButton ? "●" : "✓") : (row.modelData.buttonType === QsMenuButtonType.RadioButton ? "○" : "·")
                        color: row.modelData.checkState === Qt.Checked ? Theme.accent : Theme.dim
                    }
                    Txt {
                        visible: !row.modelData.isSeparator
                        x: row.modelData.buttonType !== QsMenuButtonType.None ? 28 : 12
                        width: parent.width - x - 26
                        anchors.verticalCenter: parent.verticalCenter
                        text: row.modelData.text.replace(/_(?=\w)/g, "")   // strip mnemonic underscores
                        color: !row.modelData.enabled ? Theme.dim : row.hot ? Theme.hi : Theme.fg
                        transform: Translate { x: row.hot && Theme.motion ? 3 : 0; Behavior on x { NumberAnimation { duration: Theme.fast; easing.type: Theme.ease } } }
                    }
                    Txt {
                        visible: row.modelData.hasChildren
                        anchors { right: parent.right; rightMargin: 10; verticalCenter: parent.verticalCenter }
                        text: "›"; color: row.hot ? Theme.accent : Theme.muted; font.bold: true
                    }

                    MouseArea {
                        id: ma
                        anchors.fill: parent
                        hoverEnabled: true
                        enabled: !row.modelData.isSeparator
                        cursorShape: row.modelData.enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                        onClicked: {
                            const e = row.modelData;
                            if (!e.enabled) return;
                            if (e.hasChildren) { tm.stack = tm.stack.concat([e]); return; }
                            e.triggered();
                            tm.close();
                        }
                    }
                }
            }
        }
    }
}
