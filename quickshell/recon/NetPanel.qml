import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import QtQuick
import QtQuick.Layouts

// Network picker: Wi-Fi (scan, join, password, disconnect, forget), VPN profiles, wired.
// Backed by scripts/net.py (nmcli). Wi-Fi passwords go to NM via stdin → 0600 temp file.
PanelWindow {
    id: np
    anchors { top: true; bottom: true; left: true; right: true }
    exclusiveZone: 0
    color: "transparent"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "recon-network"
    WlrLayershell.keyboardFocus: Ops.netOpen ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None
    BackgroundEffect.blurRegion: Region { item: panel; radius: Theme.radius }

    property real t: Ops.netOpen ? 1 : 0
    Behavior on t { NumberAnimation { duration: Theme.med; easing.type: Theme.ease } }
    visible: Ops.netOpen || t > 0.001

    property var st: ({ radio: true, wifi: [], vpn: [], ethernet: [], devices: [] })
    property string busy: ""          // name of the network/profile being changed
    property string expanded: ""      // SSID whose password row / actions are open
    property bool scanning: false
    readonly property string script: Quickshell.shellDir + "/scripts/net.py"

    onVisibleChanged: if (visible) { refresh(); rescan(); panel.forceActiveFocus(); } else { expanded = ""; }

    function refresh() { if (!lister.running) lister.running = true; }
    function rescan() { scanning = true; scanProc.running = true; }
    function act(label, args, pw) {
        busy = label;
        const p = actComp.createObject(np, { command: ["python3", "-I", script].concat(args), label: label, pw: pw || "" });
        p.running = true;
    }

    Process {
        id: lister
        command: ["python3", "-I", np.script, "list"]
        stdout: StdioCollector { onStreamFinished: { try { const d = JSON.parse(text); if (d.ok) np.st = d; } catch (e) {} } }
    }
    Process {
        id: scanProc
        command: ["python3", "-I", np.script, "rescan"]
        onExited: scanDone.restart()
    }
    Timer { id: scanDone; interval: 2500; onTriggered: { np.scanning = false; np.refresh(); } }
    Timer { interval: 5000; running: np.visible; repeat: true; onTriggered: np.refresh() }

    Component {
        id: actComp
        Process {
            id: ap
            property string label: ""
            property string pw: ""
            stdinEnabled: pw !== ""
            onStarted: if (pw !== "") { write(pw + "\n"); pw = ""; stdinEnabled = false; }
            stdout: StdioCollector {
                onStreamFinished: {
                    let d = { ok: false, error: "tidak ada jawaban" };
                    try { d = JSON.parse(text); } catch (e) {}
                    if (d.ok) Notifs.push("Jaringan", ap.label + " · selesai", false);
                    else Notifs.push("Jaringan gagal", ap.label + " · " + (d.error || "error"), true);
                    np.busy = ""; np.expanded = ""; np.refresh(); ap.destroy();
                }
            }
        }
    }

    MouseArea { anchors.fill: parent; onClicked: Ops.netOpen = false }

    component Head: Txt { color: Theme.muted; font.pixelSize: Theme.small; font.letterSpacing: 1.5 }

    Rectangle {
        id: panel
        width: 380
        anchors {
            right: parent.right; rightMargin: Theme.gap
            top: Theme.barBottom ? undefined : parent.top
            bottom: Theme.barBottom ? parent.bottom : undefined
            topMargin: Theme.gap; bottomMargin: Theme.gap
        }
        height: Math.min(parent.height - 2 * Theme.gap, body.implicitHeight + 28)
        color: Theme.glassPanel
        radius: Theme.radius
        border.width: 1; border.color: Theme.line
        opacity: np.t
        transform: Translate { x: (1 - np.t) * 32 }
        focus: true
        Keys.onEscapePressed: Ops.netOpen = false
        MouseArea { anchors.fill: parent }

        Rectangle { width: 16; height: Theme.ring + 1; color: Theme.accent }
        Rectangle { width: Theme.ring + 1; height: 16; color: Theme.accent }

        // Busy/scan line along the top edge.
        Rectangle {
            visible: np.busy !== "" || np.scanning
            y: 0; height: 2; width: parent.width * 0.3
            color: Theme.accent
            SequentialAnimation on x {
                running: (np.busy !== "" || np.scanning) && Theme.motion; loops: Animation.Infinite
                NumberAnimation { from: -panel.width * 0.3; to: panel.width; duration: 900; easing.type: Easing.InOutCubic }
            }
        }

        Flickable {
            anchors { fill: parent; margins: 14 }
            contentHeight: body.implicitHeight
            clip: true
            boundsBehavior: Flickable.StopAtBounds

            ColumnLayout {
                id: body
                width: parent.width
                spacing: 10

                RowLayout {
                    Layout.fillWidth: true
                    Txt { text: Theme.redacted ? "§ JARINGAN" : "JARINGAN"; font.bold: true; font.letterSpacing: 2; color: Theme.hi }
                    Item { Layout.fillWidth: true }
                    Txt {
                        text: np.st.devices.filter(d => d.state === "connected").map(d => d.connection).join(" · ") || "offline"
                        color: Theme.muted; font.pixelSize: Theme.small
                    }
                }

                // ---- Wi-Fi ----
                RowLayout {
                    Layout.fillWidth: true; Layout.topMargin: 4
                    Head { text: "WI-FI" }
                    Item { Layout.fillWidth: true }
                    Txt {
                        visible: np.st.radio
                        text: np.scanning ? "memindai…" : "pindai"
                        color: scanMa.containsMouse ? Theme.accent : Theme.muted; font.pixelSize: Theme.small
                        MouseArea { id: scanMa; anchors.fill: parent; anchors.margins: -4; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: np.rescan() }
                    }
                    Toggle { on: np.st.radio; busy: np.busy === "wifi-radio"; onToggled: np.act("wifi-radio", ["wifi", np.st.radio ? "off" : "on"]) }
                }
                Txt { visible: !np.st.radio; text: "Wi-Fi mati."; color: Theme.dim }

                Repeater {
                    model: np.st.radio ? np.st.wifi : []
                    delegate: Rectangle {
                        id: row
                        required property var modelData
                        required property int index
                        readonly property bool open: np.expanded === modelData.ssid
                        readonly property bool working: np.busy === modelData.ssid
                        Layout.fillWidth: true
                        implicitHeight: 38 + (open ? extra.implicitHeight + 8 : 0)
                        Behavior on implicitHeight { NumberAnimation { duration: Theme.med; easing.type: Theme.ease } }
                        clip: true
                        radius: Theme.radius
                        color: modelData.active ? Theme.a(Theme.accent, Theme.redacted ? 0.16 : 0.10) : rowMa.containsMouse || open ? Theme.panel2 : "transparent"
                        border.width: modelData.active ? 1 : 0
                        border.color: Theme.a(Theme.accent, 0.5)
                        Behavior on color { ColorAnimation { duration: Theme.fast } }

                        // signal bars
                        Row {
                            x: 10; y: 12; spacing: 2
                            Repeater {
                                model: 4
                                delegate: Rectangle {
                                    required property int index
                                    width: 3; height: 4 + index * 3
                                    anchors.bottom: parent.bottom
                                    color: row.modelData.signal > index * 25 ? (row.modelData.active ? Theme.accent : Theme.fg) : Theme.line
                                }
                            }
                        }
                        Txt {
                            x: 34; y: 0; height: 38
                            width: parent.width - 34 - 92
                            text: row.modelData.ssid
                            textFormat: Text.PlainText
                            font.bold: row.modelData.active
                            color: row.modelData.active ? Theme.hi : Theme.fg
                        }
                        Txt {
                            anchors.right: parent.right; anchors.rightMargin: 10
                            y: 0; height: 38
                            text: row.working ? "…" : row.modelData.active ? "terhubung" : row.modelData.known ? "tersimpan" : row.modelData.secure ? "🔒" : "terbuka"
                            font.pixelSize: Theme.small
                            color: row.modelData.active ? Theme.accent : Theme.muted
                        }
                        MouseArea {
                            id: rowMa
                            width: parent.width; height: 38
                            hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                            enabled: np.busy === ""
                            onClicked: {
                                const n = row.modelData;
                                if (n.active || (n.secure && !n.known)) { np.expanded = row.open ? "" : n.ssid; if (!n.active) Qt.callLater(() => pwField.forceActiveFocus()); }
                                else np.act(n.ssid, ["join", n.ssid]);
                            }
                        }

                        // Expanded: password (new secured network) or actions (connected network).
                        Column {
                            id: extra
                            x: 10; y: 40; width: parent.width - 20
                            spacing: 6
                            Rectangle {
                                visible: !row.modelData.active
                                width: parent.width; height: 30
                                radius: Theme.radius
                                color: Theme.bg
                                border.width: 1; border.color: pwField.activeFocus ? Theme.accent : Theme.line
                                TextInput {
                                    id: pwField
                                    anchors { fill: parent; leftMargin: 10; rightMargin: 34 }
                                    verticalAlignment: TextInput.AlignVCenter
                                    echoMode: showPw.on ? TextInput.Normal : TextInput.Password
                                    color: Theme.hi
                                    font.family: Theme.font; font.pixelSize: Theme.size
                                    inputMethodHints: Qt.ImhSensitiveData | Qt.ImhNoPredictiveText
                                    clip: true
                                    onAccepted: if (text) { const pw = text; text = ""; np.act(row.modelData.ssid, ["join", row.modelData.ssid], pw); }
                                    Keys.onEscapePressed: { text = ""; np.expanded = ""; }
                                    Txt { visible: !pwField.text; text: "password Wi-Fi · enter"; color: Theme.dim; anchors.verticalCenter: parent.verticalCenter }
                                }
                                Txt {
                                    id: showPw
                                    property bool on: false
                                    anchors { right: parent.right; rightMargin: 10; verticalCenter: parent.verticalCenter }
                                    text: on ? "◉" : "○"
                                    color: Theme.muted
                                    MouseArea { anchors.fill: parent; anchors.margins: -6; cursorShape: Qt.PointingHandCursor; onClicked: showPw.on = !showPw.on }
                                }
                            }
                            Row {
                                visible: row.modelData.active || row.modelData.known
                                spacing: 8
                                Btn { width: 110; text: "putuskan"; visible: row.modelData.active; onClicked: np.act(row.modelData.ssid, ["down", row.modelData.ssid]) }
                                Btn { width: 110; text: "lupakan"; visible: row.modelData.known; onClicked: np.act(row.modelData.ssid, ["forget", row.modelData.ssid]) }
                            }
                        }
                    }
                }

                // ---- VPN ----
                Head { text: "VPN"; Layout.topMargin: 6; visible: np.st.vpn.length > 0 }
                Repeater {
                    model: np.st.vpn
                    delegate: RowLayout {
                        required property var modelData
                        Layout.fillWidth: true
                        Rectangle { width: 7; height: 7; radius: Theme.redacted ? 0 : 4; color: modelData.active ? Theme.ok : Theme.dim }
                        Txt { text: modelData.name; Layout.fillWidth: true; textFormat: Text.PlainText; color: modelData.active ? Theme.hi : Theme.fg }
                        Txt { text: modelData.type; color: Theme.dim; font.pixelSize: Theme.small }
                        Toggle {
                            on: modelData.active; busy: np.busy === modelData.name
                            onToggled: np.act(modelData.name, [modelData.active ? "down" : "up", modelData.name])
                        }
                    }
                }
                Txt {
                    Layout.fillWidth: true
                    visible: Ops.vpn && !np.st.vpn.some(v => v.active)
                    text: "aktif di luar NM: " + Ops.vpnIf + " " + Ops.vpnIp
                    color: Theme.net; font.pixelSize: Theme.small
                }

                // ---- Wired ----
                Head { text: "KABEL"; Layout.topMargin: 6 }
                Repeater {
                    model: np.st.devices.filter(d => d.type === "ethernet")
                    delegate: RowLayout {
                        required property var modelData
                        Layout.fillWidth: true
                        Rectangle { width: 7; height: 7; radius: Theme.redacted ? 0 : 4; color: modelData.state === "connected" ? Theme.ok : Theme.dim }
                        Txt { text: modelData.device; color: Theme.fg }
                        Item { Layout.fillWidth: true }
                        Txt {
                            text: modelData.state === "connected" ? modelData.connection : modelData.state === "unavailable" ? "kabel tidak terpasang" : modelData.state
                            color: Theme.muted; font.pixelSize: Theme.small
                        }
                    }
                }
            }
        }
    }
}
