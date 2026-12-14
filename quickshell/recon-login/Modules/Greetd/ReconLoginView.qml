import QtQuick
import Quickshell
import Quickshell.Services.UPower
import qs.Services

// RECON / REDACTED login view. Presentation only: GreeterContent (the DMS greeter host) still owns
// authentication, user selection, external auth, session discovery and launch, unchanged.
// The password field is DMS's GreeterAuthWidget (restyled colours only); the session switcher
// below calls the same state + host.selectSessionIndex the stock dropdown uses.
Rectangle {
    id: view
    required property var host
    readonly property bool compact: width < 1000
    readonly property bool red: ReconPalette.red
    readonly property string displayUser: GreeterState.username || host.pickerThemeUsername || ""
    readonly property var days: ["Minggu", "Senin", "Selasa", "Rabu", "Kamis", "Jumat", "Sabtu"]
    readonly property var months: ["Januari", "Februari", "Maret", "April", "Mei", "Juni", "Juli", "Agustus", "September", "Oktober", "November", "Desember"]
    readonly property real side: Math.max(40, width * 0.07)

    property bool ready: false
    property real scan: 0
    color: ReconPalette.bg
    clip: true

    SystemClock { id: clock; precision: SystemClock.Seconds }
    Timer { running: true; interval: 40; onTriggered: { view.ready = true; scanAnim.start(); } }
    NumberAnimation { id: scanAnim; target: view; property: "scan"; from: 0; to: 1; duration: 1100; easing.type: Easing.InOutCubic }

    component Label: Text {
        textFormat: Text.PlainText
        font.family: ReconPalette.font
        font.pixelSize: 13
        color: ReconPalette.muted
    }

    // Grid fading toward the centre, like the RECON wallpaper and lock screen.
    Canvas {
        anchors.fill: parent
        property color line: ReconPalette.line
        onLineChanged: requestPaint()
        onWidthChanged: requestPaint()
        onPaint: {
            const ctx = getContext("2d"), w = width, h = height, s = 48;
            ctx.reset();
            const cx = w * 0.62, cy = h * 0.55, r = Math.max(w, h) * 0.62;
            for (let x = 0; x <= w; x += s) for (let y = 0; y <= h; y += s) {
                const a = Math.max(0, 0.5 - Math.hypot(x - cx, y - cy) / r * 0.55);
                if (a <= 0.02) continue;
                ctx.fillStyle = Qt.rgba(line.r, line.g, line.b, a);
                ctx.fillRect(x, y, 1, s); ctx.fillRect(x, y, s, 1);
            }
        }
    }

    // One-time scan sweep on load.
    Rectangle {
        visible: view.scan > 0 && view.scan < 1
        width: view.width; height: 2
        y: view.scan * view.height
        color: ReconPalette.accent
        opacity: 0.8
    }
    Rectangle {
        visible: view.scan > 0 && view.scan < 1
        width: view.width; height: 120
        y: view.scan * view.height - height
        gradient: Gradient {
            GradientStop { position: 0; color: "transparent" }
            GradientStop { position: 1; color: ReconPalette.a(ReconPalette.accent, 0.10) }
        }
    }

    // Watermark
    Text {
        anchors { right: parent.right; bottom: parent.bottom; rightMargin: view.width * 0.04; bottomMargin: view.height * 0.06 }
        text: view.red ? "REDACTED" : "RECON"
        font.family: ReconPalette.font; font.bold: true
        font.pixelSize: Math.min(view.width * 0.1, 170); font.letterSpacing: view.red ? 6 : -4
        color: ReconPalette.panel2
    }

    // ---------- left: status, clock, host ----------
    Column {
        visible: !view.compact
        anchors { left: parent.left; leftMargin: view.side; verticalCenter: parent.verticalCenter }
        spacing: 16
        opacity: view.ready ? 1 : 0
        transform: Translate { x: view.ready ? 0 : -40; Behavior on x { NumberAnimation { duration: 460; easing.type: Easing.OutCubic } } }
        Behavior on opacity { NumberAnimation { duration: 300 } }

        Rectangle {
            width: stampTxt.implicitWidth + (view.red ? 28 : 0); height: 30
            color: "transparent"
            border.width: view.red ? 3 : 0; border.color: ReconPalette.accent
            rotation: view.red ? -4 : 0
            Text {
                id: stampTxt
                anchors.centerIn: parent
                text: GreeterState.unlocking ? (view.red ? "DECLASSIFIED" : "ACCESS GRANTED")
                     : (view.red ? "EYES ONLY" : "AUTHENTICATION REQUIRED")
                font.family: ReconPalette.font; font.bold: true; font.pixelSize: 14; font.letterSpacing: 4
                color: GreeterState.unlocking ? (view.red ? ReconPalette.accent : "#B8F35A") : ReconPalette.accent
            }
        }
        Text {
            text: Qt.formatDateTime(clock.date, "HH:mm")
            font.family: ReconPalette.font; font.bold: true
            font.pixelSize: Math.min(view.height * 0.2, 190); font.letterSpacing: -6
            color: ReconPalette.hi
        }
        Label {
            text: (view.days[clock.date.getDay()] + ", " + clock.date.getDate() + " " + view.months[clock.date.getMonth()] + " " + clock.date.getFullYear()).toUpperCase()
            font.pixelSize: 15; font.letterSpacing: 3
        }
        Row {
            spacing: 12
            topPadding: 8
            Rectangle { width: 8; height: 8; radius: view.red ? 0 : 4; color: ReconPalette.accent; anchors.verticalCenter: parent.verticalCenter }
            Label { text: (ReconPalette.host || "localhost") + "  ·  niri"; color: ReconPalette.fg; font.pixelSize: 14 }
        }
    }

    // ---------- right: sign-in panel ----------
    Flickable {
        id: scroll
        visible: view.host.isPrimaryScreen
        width: view.compact ? Math.min(460, view.width - 40) : Math.min(480, view.width * 0.38)
        height: Math.min(panel.height, view.height - 40)
        anchors {
            right: parent.right
            rightMargin: view.compact ? (view.width - width) / 2 : view.side
            verticalCenter: parent.verticalCenter
        }
        contentWidth: width; contentHeight: panel.height
        clip: true; boundsBehavior: Flickable.StopAtBounds
        opacity: view.ready ? 1 : 0
        transform: Translate { x: view.ready ? 0 : 40; Behavior on x { NumberAnimation { duration: 460; easing.type: Easing.OutCubic } } }
        Behavior on opacity { NumberAnimation { duration: 300 } }

        Rectangle {
            id: panel
            width: scroll.width
            height: body.implicitHeight + 52
            color: ReconPalette.a(ReconPalette.panel, 0.94)
            radius: ReconPalette.radius
            border.width: 1; border.color: ReconPalette.line

            Rectangle { width: 18; height: 2; color: ReconPalette.accent }
            Rectangle { width: 2; height: 18; color: ReconPalette.accent }

            Column {
                id: body
                x: 26; y: 26; width: parent.width - 52
                spacing: 18

                Row {
                    width: parent.width
                    Text {
                        text: view.red ? "§ LOGIN" : "LOGIN"
                        font.family: ReconPalette.font; font.bold: true; font.pixelSize: 14; font.letterSpacing: 3
                        color: ReconPalette.hi
                    }
                }

                // User: avatar (AccountsService icon or initial) + name
                Row {
                    width: parent.width; spacing: 16
                    Rectangle {
                        id: avatarBox
                        width: 64; height: 64
                        color: ReconPalette.bg
                        border.width: 1; border.color: ReconPalette.accent
                        radius: ReconPalette.radius
                        clip: true
                        Image {
                            id: avatar
                            anchors.fill: parent; anchors.margins: 2
                            property bool triedBundled: false
                            source: view.displayUser ? "file:///var/lib/AccountsService/icons/" + view.displayUser : ""
                            onSourceChanged: if (String(source).indexOf("AccountsService") >= 0) triedBundled = false
                            onStatusChanged: if (status === Image.Error && !triedBundled) {
                                triedBundled = true;
                                source = Qt.resolvedUrl("../../assets/permen/" + view.displayUser + ".jpg");
                            }
                            fillMode: Image.PreserveAspectCrop
                            verticalAlignment: Image.AlignTop
                            sourceSize.width: 192
                            smooth: true; mipmap: true
                            visible: status === Image.Ready
                        }
                        Text {
                            visible: avatar.status !== Image.Ready
                            anchors.centerIn: parent
                            text: view.displayUser ? view.displayUser.charAt(0).toUpperCase() : "?"
                            font.family: ReconPalette.font; font.bold: true; font.pixelSize: 30
                            color: ReconPalette.accent
                        }
                    }
                    Column {
                        width: parent.width - avatarBox.width - 16
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 4
                        Text {
                            width: parent.width
                            text: view.displayUser || (view.red ? "SUBJEK TIDAK DIKENAL" : "operator")
                            textFormat: Text.PlainText; elide: Text.ElideRight
                            font.family: ReconPalette.font; font.bold: true; font.pixelSize: 24
                            color: ReconPalette.hi
                        }
                        Label {
                            width: parent.width; wrapMode: Text.Wrap
                            text: GreeterState.unlocking ? "memulai sesi…" : "masukkan password untuk masuk"
                            color: GreeterState.unlocking ? ReconPalette.accent : ReconPalette.muted
                        }
                    }
                }

                GreeterAuthWidget {
                    objectName: "loginAuth"
                    width: parent.width; height: implicitHeight
                    lockHost: view.host
                    instanceData: ({config:{style:"pill",profileVisibility:"never",passwordVisibility:"always"}})
                }

                Rectangle { width: parent.width; height: 1; color: ReconPalette.line }

                // Session switcher ◂ name ▸ (same state changes as the stock dropdown).
                Item {
                    id: sess
                    width: parent.width; height: 34
                    readonly property int n: GreeterState.sessionList.length
                    function pick(dir) {
                        if (n < 2) return;
                        const i = (GreeterState.currentSessionIndex + dir + n) % n;
                        GreeterState.sessionManuallySelected = true;
                        view.host.selectSessionIndex(i);
                    }
                    Label { anchors.verticalCenter: parent.verticalCenter; text: view.red ? "SESI" : "sesi"; font.letterSpacing: 2 }
                    Row {
                        anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                        spacing: 6
                        Rectangle {
                            width: 30; height: 30; radius: ReconPalette.radius
                            color: prevMa.containsMouse ? ReconPalette.panel2 : "transparent"
                            border.width: 1; border.color: ReconPalette.line
                            opacity: sess.n > 1 ? 1 : 0.35
                            Text { anchors.centerIn: parent; text: "◂"; color: ReconPalette.accent; font.pixelSize: 14 }
                            MouseArea { id: prevMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: sess.pick(-1) }
                        }
                        Rectangle {
                            width: Math.max(150, sessName.implicitWidth + 24); height: 30
                            radius: ReconPalette.radius
                            color: ReconPalette.bg
                            border.width: 1; border.color: ReconPalette.line
                            Text {
                                id: sessName
                                anchors.centerIn: parent
                                text: view.host.currentSessionName || "-"
                                font.family: ReconPalette.font; font.bold: true; font.pixelSize: 13
                                color: ReconPalette.fg
                            }
                        }
                        Rectangle {
                            width: 30; height: 30; radius: ReconPalette.radius
                            color: nextMa.containsMouse ? ReconPalette.panel2 : "transparent"
                            border.width: 1; border.color: ReconPalette.line
                            opacity: sess.n > 1 ? 1 : 0.35
                            Text { anchors.centerIn: parent; text: "▸"; color: ReconPalette.accent; font.pixelSize: 14 }
                            MouseArea { id: nextMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: sess.pick(1) }
                        }
                    }
                }

                // Power + battery
                Item {
                    width: parent.width; height: 34
                    readonly property var battery: UPower.displayDevice
                    readonly property bool hasBattery: !!battery && battery.isLaptopBattery
                    readonly property int pct: hasBattery ? Math.round(battery.percentage <= 1 ? battery.percentage * 100 : battery.percentage) : 0
                    Row {
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 8
                        Rectangle { width: 7; height: 7; radius: view.red ? 0 : 4; anchors.verticalCenter: parent.verticalCenter
                                    color: parent.parent.hasBattery && parent.parent.pct < 20 ? ReconPalette.warn : ReconPalette.accent }
                        Label { text: parent.parent.hasBattery ? "baterai " + parent.parent.pct + "%" : "daya AC"; color: ReconPalette.fg }
                    }
                    Rectangle {
                        id: power
                        anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                        width: powerTxt.implicitWidth + 24; height: 30
                        radius: ReconPalette.radius
                        color: powerMa.containsMouse || power.activeFocus ? ReconPalette.panel2 : "transparent"
                        border.width: 1; border.color: power.activeFocus ? ReconPalette.accent : ReconPalette.line
                        activeFocusOnTab: true
                        Accessible.role: Accessible.Button; Accessible.name: powerTxt.text
                        Keys.onReturnPressed: view.host.showPowerMenu()
                        Keys.onSpacePressed: view.host.showPowerMenu()
                        Text { id: powerTxt; anchors.centerIn: parent; text: "⏻  daya"; font.family: ReconPalette.font; font.pixelSize: 13; color: ReconPalette.fg }
                        MouseArea { id: powerMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: view.host.showPowerMenu() }
                    }
                }

                Label {
                    text: view.compact ? "enter masuk" : "tab pindah · enter masuk"
                    color: ReconPalette.dim; font.pixelSize: 12
                }
            }
        }
    }
}
