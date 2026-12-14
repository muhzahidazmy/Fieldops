import Quickshell
import QtQuick
import QtQuick.Layouts

// Settings → Jaga: suspicious processes, outbound connections, open ports, persistence files.
ColumnLayout {
    id: gp
    spacing: 6

    component Head: Txt { color: Theme.muted; font.pixelSize: Theme.small; font.letterSpacing: 1.5 }
    component Act: Rectangle {
        id: ab
        property string text: ""
        property bool danger: false
        signal clicked()
        implicitWidth: abT.implicitWidth + 18; implicitHeight: 24
        radius: Theme.radius
        color: abMa.containsMouse ? (danger ? Theme.a(Theme.danger, 0.18) : Theme.panel2) : "transparent"
        border.width: 1; border.color: abMa.containsMouse ? (danger ? Theme.danger : Theme.muted) : Theme.line
        scale: abMa.pressed ? Theme.press : 1
        Behavior on color { ColorAnimation { duration: Theme.fast } }
        Txt { id: abT; anchors.centerIn: parent; text: ab.text; font.pixelSize: Theme.small; color: ab.danger ? Theme.danger : Theme.fg }
        MouseArea { id: abMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: ab.clicked() }
    }
    component SevTag: Rectangle {
        property string sev: ""
        implicitWidth: stT.implicitWidth + 12; implicitHeight: 18
        radius: Theme.redacted ? 0 : 2
        color: sev === "kritis" ? Theme.danger : "transparent"
        border.width: sev === "kritis" ? 0 : 1
        border.color: Guard.sevColor[sev] || Theme.line
        Txt { id: stT; anchors.centerIn: parent; text: parent.sev.toUpperCase(); font.pixelSize: Theme.small; font.bold: true
              color: parent.sev === "kritis" ? Theme.hi : Guard.sevColor[parent.sev] || Theme.muted }
    }
    function ago(t) {
        const s = Math.max(0, Math.round(Guard.ts - t));
        return s < 60 ? s + " dtk" : s < 3600 ? Math.round(s / 60) + " mnt" : Math.round(s / 3600) + " jam";
    }

    Txt { text: "Jaga"; font.bold: true; font.pixelSize: 18; color: Theme.hi }
    Txt { text: "Memantau proses mencurigakan: reverse/bind shell, koneksi keluar dari eksekusi shell, program dari /tmp atau memori, proses menyamar, port baru, dan perubahan file startup, lalu merekam apa yang benar-benar dikirim keluar, termasuk saat komputer ini hanya dipakai sebagai jembatan ke server lain."
          color: Theme.muted; font.pixelSize: Theme.small; Layout.bottomMargin: 8; Layout.fillWidth: true; wrapMode: Text.Wrap }

    // ---- status ----
    Rectangle {
        Layout.fillWidth: true
        implicitHeight: 64
        radius: Theme.radius
        readonly property color tone: !Guard.enabled ? Theme.dim : Guard.count ? (Guard.sevColor[Guard.worst] || Theme.warn) : Theme.ok
        color: Guard.enabled && Guard.count ? Theme.a(tone, 0.08) : "transparent"
        border.width: 1; border.color: Guard.enabled && Guard.count ? tone : Theme.line
        Column {
            x: 14; anchors.verticalCenter: parent.verticalCenter
            spacing: 3
            Txt { text: !Guard.enabled ? "MATI" : Guard.count ? Guard.count + " TEMUAN" : "AMAN"; font.pixelSize: 20; font.bold: true; font.letterSpacing: 2; color: parent.parent.tone }
            Txt { font.pixelSize: Theme.small; color: Theme.dim
                  text: !Guard.enabled ? "pemantauan dimatikan"
                      : Guard.procs ? Guard.procs + " proses · " + Guard.outbound.length + " koneksi keluar · " + Guard.listening.length + " port · scan " + Math.round(Guard.ms) + " ms tiap 3 dtk"
                      : "memulai pemindai…" }
        }
        Toggle { anchors.right: parent.right; anchors.rightMargin: 14; anchors.verticalCenter: parent.verticalCenter
                 on: Guard.enabled; onToggled: Guard.setEnabled(!Guard.enabled) }
    }

    // ---- findings ----
    Head { visible: Guard.enabled && Guard.count > 0; text: "TEMUAN"; Layout.topMargin: 12 }
    Repeater {
        model: Guard.enabled ? Guard.findings : []
        delegate: Rectangle {
            id: fc
            required property var modelData
            readonly property var f: modelData
            readonly property color tone: Guard.sevColor[f.sev] || Theme.warn
            Layout.fillWidth: true
            implicitHeight: fcol.implicitHeight + 22
            radius: Theme.radius
            color: Theme.a(tone, f.sev === "kritis" ? 0.10 : 0.05)
            border.width: 1; border.color: Theme.a(tone, 0.6)
            Rectangle { width: 3; height: parent.height; color: fc.tone }
            Column {
                id: fcol
                x: 14; y: 11; width: parent.width - 28
                spacing: 4
                Row {
                    spacing: 8
                    SevTag { sev: fc.f.sev; anchors.verticalCenter: parent.verticalCenter }
                    Txt { text: fc.f.title; font.bold: true; color: Theme.hi; anchors.verticalCenter: parent.verticalCenter }
                    Txt { text: gp.ago(fc.f.since) + " lalu"; font.pixelSize: Theme.small; color: Theme.dim; anchors.verticalCenter: parent.verticalCenter }
                }
                Txt { width: parent.width; text: fc.f.why; wrapMode: Text.Wrap; color: Theme.fg; font.pixelSize: Theme.small }
                Txt {
                    visible: !!fc.f.pid
                    width: parent.width; elide: Text.ElideRight; font.pixelSize: Theme.small
                    text: (fc.f.comm || "") + " · pid " + fc.f.pid + (fc.f.own ? "" : " · milik user lain")
                          + (fc.f.remote ? "  →  " + fc.f.remote + (fc.f.portNote ? " (" + fc.f.portNote + ")" : "") : "")
                    color: fc.f.remote ? fc.tone : Theme.muted
                }
                Txt { visible: !!fc.f.cmd; width: parent.width; text: "$ " + (fc.f.cmd || ""); elide: Text.ElideRight; maximumLineCount: 2; wrapMode: Text.WrapAnywhere
                      font.pixelSize: Theme.small; color: Theme.muted }
                Txt {   // parent chain, outermost first; [tty] marks processes with a terminal
                    visible: !!fc.f.chain && fc.f.chain.length > 1
                    width: parent.width; elide: Text.ElideLeft; font.pixelSize: Theme.small; color: Theme.dim
                    text: fc.f.chain ? fc.f.chain.slice().reverse().map(c => c.comm + (c.tty ? "[tty]" : "")).join(" › ") : ""
                }
                Txt {   // activity recording attached to this finding
                    readonly property var t: Guard.tapOf(fc.f)
                    visible: !!t
                    width: parent.width; elide: Text.ElideRight; font.pixelSize: Theme.small
                    color: t && t.running ? Theme.net : Theme.muted
                    text: !t ? "" : (t.running ? "● merekam" : "■ rekaman selesai") + " · terkirim " + Guard.human(t.sent) + " · diterima " + Guard.human(t.recv)
                          + " · " + (t.nexec || 0) + " perintah" + ((t.reads || []).filter(r => r.label).length ? " · " + t.reads.filter(r => r.label).length + " file sensitif dibaca" : "")
                          + (t.error ? " · " + t.error : "")
                }
                Repeater {
                    model: fc.f.added || []
                    Txt { required property var modelData; width: fcol.width; text: "+ " + modelData; elide: Text.ElideRight; font.pixelSize: Theme.small; color: Theme.warn }
                }
                Row {
                    spacing: 6; topPadding: 4
                    Act { visible: !!fc.f.pid; text: fc.f.own ? "Hentikan" : "Salin sudo kill"; danger: true; onClicked: Guard.kill(fc.f, false) }
                    Act { visible: !!fc.f.pid && fc.f.own; text: "Paksa (KILL)"; danger: true; onClicked: Guard.kill(fc.f, true) }
                    Act { visible: fc.f.rule === "persist"; text: "Tandai aman"; onClicked: Guard.acceptFile(fc.f.path) }
                    Act { visible: fc.f.rule === "newnet" || fc.f.rule === "binchange"; text: "Izinkan program"; onClicked: Guard.trust(fc.f) }
                    Act { visible: fc.f.rule === "beacon"; text: "Izinkan pola ini"; onClicked: Guard.trustBeacon(fc.f) }
                    Act { visible: !!fc.f.match && ["newnet", "binchange", "beacon", "persist"].indexOf(fc.f.rule) < 0; text: "Abaikan " + (fc.f.comm || ""); onClicked: Guard.ignoreFinding(fc.f) }
                    Act { visible: !!fc.f.pid && fc.f.own && !Guard.tapOf(fc.f); text: "Rekam aktivitas"; onClicked: Guard.tap(fc.f) }
                    Act { visible: !!fc.f.remote && (!fc.f.own || !fc.f.pid) && fc.f.rule !== "listen"; text: "Tangkap paket (root)"; onClicked: Guard.capture(fc.f) }
                    Act { visible: !!Guard.tapOf(fc.f); text: "Buka transkrip"; onClicked: Guard.openPath(Guard.tapOf(fc.f).dir + "/transcript.txt") }
                    Act { text: "Salin bukti"; onClicked: Guard.copyText(Guard.evidence(fc.f)) }
                }
            }
        }
    }

    // ---- detection layers for unknown malware / C2 ----
    Head { visible: Guard.enabled; text: "DETEKSI C2 & MALWARE TAK DIKENAL"; Layout.topMargin: 14 }
    Item {
        visible: Guard.enabled
        Layout.fillWidth: true
        implicitHeight: lrn.implicitHeight + 12
        Column {
            id: lrn
            anchors { left: parent.left; right: lrnBtn.left; rightMargin: 12; verticalCenter: parent.verticalCenter }
            spacing: 2
            Txt { width: parent.width; color: Theme.fg; text: Guard.learnLeft > 0 ? "Mode belajar · " + Guard.learnLeft + " mnt lagi" : "Program dikenal · " + Guard.known }
            Txt { width: parent.width; wrapMode: Text.Wrap; font.pixelSize: Theme.small; color: Guard.learnLeft > 0 ? Theme.warn : Theme.muted
                  text: Guard.learnLeft > 0 ? "Semua program yang online sekarang dicatat sebagai normal. Pastikan sistem bersih selama mode ini."
                      : "Program yang bukan dari paket sistem dan pertama kali online akan ditandai. Program sistem (paket distro/flatpak) dipercaya otomatis." }
        }
        Act { id: lrnBtn; anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter
              text: Guard.learnLeft > 0 ? "Selesai belajar" : "Belajar 10 mnt"; onClicked: Guard.learn(Guard.learnLeft > 0 ? 0 : 10) }
    }
    Item {
        visible: Guard.enabled
        Layout.fillWidth: true
        implicitHeight: itl.implicitHeight + 12
        Column {
            id: itl
            anchors { left: parent.left; right: itlBtn.left; rightMargin: 12; verticalCenter: parent.verticalCenter }
            spacing: 2
            Txt { width: parent.width; color: Theme.fg
                  text: "Daftar IP C2 · " + Guard.intel.count.toLocaleString(Qt.locale("id_ID"), "f", 0) + " IP"
                        + (Guard.intel.updated > 0 ? " · diperbarui " + gp.ago(Guard.intel.updated) + " lalu" : "") }
            Txt { width: parent.width; wrapMode: Text.Wrap; font.pixelSize: Theme.small
                  readonly property var errs: Object.keys(Guard.intel.err || {})
                  color: errs.length ? Theme.warn : Theme.muted
                  text: Guard.intel.busy ? "mengunduh…"
                      : "C2IntelFeeds " + (Guard.intel.feeds.c2intel || 0) + " · Feodo " + (Guard.intel.feeds.feodo || 0) + " · IPsum " + (Guard.intel.feeds.ipsum || 0)
                        + " · IOC sendiri " + Guard.intel.ioc + " (~/.config/recon/ioc.txt)" + (errs.length ? " · gagal: " + errs.join(", ") : "") }
        }
        Act { id: itlBtn; anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter; text: "Perbarui"; onClicked: Guard.refreshIntel() }
    }
    Txt { visible: Guard.enabled; Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Theme.small; color: Theme.dim
          text: "Juga dipantau: pola beacon (koneksi baru ke tujuan yang sama dengan irama tetap, termasuk koneksi singkat yang sudah ditutup) dan program terpercaya yang isinya berubah." }

    // ---- activity recordings ----
    Head { visible: Guard.enabled; text: "REKAMAN AKTIVITAS" + (Guard.taps.length ? " · " + Guard.taps.length : ""); Layout.topMargin: 14 }
    Item {
        visible: Guard.enabled
        Layout.fillWidth: true
        implicitHeight: atc.implicitHeight + 12
        Column {
            id: atc
            anchors { left: parent.left; right: atT.left; rightMargin: 12; verticalCenter: parent.verticalCenter }
            spacing: 2
            Txt { width: parent.width; color: Theme.fg; text: "Rekam otomatis saat ada temuan" }
            Txt { width: parent.width; wrapMode: Text.Wrap; font.pixelSize: Theme.small; color: Theme.muted
                  text: "Menempel ke proses mencurigakan (ptrace, tanpa root) dan mencatat isi data yang dikirim & diterima, perintah yang dijalankan, file yang dibaca/ditulis, "
                        + "termasuk SNI TLS, request HTTP, query DNS, base64, dan isi file sensitif yang keluar. Proses tetap berjalan; lalu lintas TLS hanya terlihat ukuran & tujuannya." }
        }
        Toggle { id: atT; anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter; on: Guard.autoTap; onToggled: Guard.setAutoTap(!Guard.autoTap) }
    }
    Txt { visible: Guard.enabled && !Guard.taps.length; text: "belum ada rekaman · tersimpan di " + Guard.tapDir.replace(Quickshell.env("HOME"), "~"); color: Theme.dim; font.pixelSize: Theme.small }
    Repeater {
        model: Guard.enabled ? Guard.taps : []
        delegate: Rectangle {
            id: tc
            required property var modelData
            readonly property var t: modelData
            readonly property color tone: (t.alerts || []).some(a => a.sev === "kritis") ? Theme.danger : (t.alerts || []).length ? Theme.warn : t.running ? Theme.net : Theme.line
            property bool open: false
            Layout.fillWidth: true
            implicitHeight: tcol.implicitHeight + 20
            radius: Theme.radius
            color: "transparent"
            border.width: 1; border.color: Theme.a(tc.tone, 0.6)
            Column {
                id: tcol
                x: 12; y: 10; width: parent.width - 24
                spacing: 4
                Row {
                    spacing: 8
                    Txt { text: tc.t.running ? "●" : "■"; color: tc.t.running ? Theme.net : Theme.dim; anchors.verticalCenter: parent.verticalCenter }
                    Txt { text: tc.t.mode === "pcap" ? "paket " + tc.t.remote + (tc.t.port ? ":" + tc.t.port : "") : (tc.t.comm || "?") + " · pid " + tc.t.pid
                          font.bold: true; color: Theme.hi; anchors.verticalCenter: parent.verticalCenter }
                    Txt { text: (tc.t.running ? "merekam " : "selesai · ") + gp.ago(tc.t.started) + (tc.t.auto ? " · otomatis" : "")
                          font.pixelSize: Theme.small; color: Theme.dim; anchors.verticalCenter: parent.verticalCenter }
                }
                Txt { width: parent.width; font.pixelSize: Theme.small; color: Theme.fg
                      text: "terkirim " + Guard.human(tc.t.sent) + " · diterima " + Guard.human(tc.t.recv) + " · " + (tc.t.nexec || 0) + " perintah · "
                            + (tc.t.reads || []).filter(r => r.label).length + " file sensitif · " + (tc.t.writes || []).length + " file ditulis" }
                Txt { visible: !!tc.t.error; width: parent.width; wrapMode: Text.Wrap; font.pixelSize: Theme.small; color: Theme.warn; text: tc.t.error || "" }
                Repeater {   // alerts raised from the recording
                    model: tc.t.alerts || []
                    Txt { required property var modelData; width: tcol.width; wrapMode: Text.Wrap; font.pixelSize: Theme.small
                          color: Guard.sevColor[modelData.sev] || Theme.warn; text: "! " + modelData.title + ": " + modelData.why }
                }
                Repeater {   // traffic passed from one connection to another: this process is a bridge
                    model: tc.t.relays || []
                    Txt { required property var modelData; width: tcol.width; elide: Text.ElideRight; font.pixelSize: Theme.small; color: Theme.danger
                          text: "⇄ jembatan " + modelData.from + " → " + modelData.to + "  " + Guard.human(modelData.n) + " · cocok " + modelData.how }
                }
                Repeater {   // where it talked to, and what was recognised in the data
                    model: (tc.t.remotes || []).slice(0, tc.open ? 12 : 3)
                    Txt { required property var modelData; width: tcol.width; elide: Text.ElideRight; font.pixelSize: Theme.small; color: Theme.muted
                          text: "⇄ " + modelData.remote + "  ↑" + Guard.human(modelData.sent) + " ↓" + Guard.human(modelData.recv)
                                + (modelData.notes.length ? "  · " + modelData.notes.join(" · ") : "") }
                }
                Rectangle { visible: tc.open; width: parent.width; height: 1; color: Theme.line }
                Repeater {   // live timeline: ← received, → sent, $ executed, baca/tulis files
                    model: tc.open ? (tc.t.timeline || []).slice(-24) : (tc.t.timeline || []).slice(-4)
                    Txt { required property var modelData; width: tcol.width; elide: Text.ElideRight; font.pixelSize: Theme.small
                          color: modelData.k === "recv" ? Theme.warn : modelData.k === "send" ? Theme.net : modelData.k === "exec" ? Theme.hi
                               : modelData.k === "read" || modelData.k === "relay" ? Theme.danger : modelData.k === "accept" ? Theme.warn : Theme.muted
                          text: new Date(modelData.t * 1000).toLocaleTimeString(Qt.locale(), "HH:mm:ss") + "  " + modelData.s }
                }
                Row {
                    spacing: 6; topPadding: 4
                    Act { text: tc.open ? "Ringkas" : "Detail"; onClicked: tc.open = !tc.open }
                    Act { visible: tc.t.running; text: "Hentikan rekaman"; danger: true; onClicked: Guard.untap(tc.t) }
                    Act { text: "Buka transkrip"; onClicked: Guard.openPath(tc.t.dir + "/transcript.txt") }
                    Act { text: "Folder"; onClicked: Guard.openPath(tc.t.dir) }
                }
            }
        }
    }
    Act { visible: Guard.enabled && Guard.taps.some(t => !t.running); text: "Bersihkan daftar rekaman selesai"; onClicked: Guard.forgetTaps() }

    // ---- outbound ----
    Head { visible: Guard.enabled; text: "KONEKSI KELUAR · " + Guard.outbound.length; Layout.topMargin: 14 }
    Txt { visible: Guard.enabled && !Guard.outbound.length && Guard.procs > 0; text: "tidak ada koneksi keluar"; color: Theme.dim; font.pixelSize: Theme.small }
    Repeater {
        model: Guard.enabled ? Guard.outbound.slice(0, 40) : []
        delegate: Item {
            required property var modelData
            readonly property var r: modelData
            Layout.fillWidth: true
            implicitHeight: 24
            Rectangle { anchors.fill: parent; radius: Theme.radius; color: r.flag ? Theme.a(Theme.warn, 0.10) : "transparent" }
            Txt { x: 8; width: 170; anchors.verticalCenter: parent.verticalCenter; elide: Text.ElideRight; font.pixelSize: Theme.small
                  text: r.comm ? r.comm + " · " + r.pid : "uid " + r.uid; color: r.flag ? Theme.warn : r.comm ? Theme.fg : Theme.dim }
            Txt { x: 186; anchors.verticalCenter: parent.verticalCenter; font.pixelSize: Theme.small
                  text: "→ " + r.remote + ":" + r.rport; color: r.flag ? Theme.warn : Theme.muted }
            Txt { anchors.right: parent.right; anchors.rightMargin: 8; anchors.verticalCenter: parent.verticalCenter; font.pixelSize: Theme.small
                  text: (r.tx || r.rx ? "↑" + Guard.human(r.tx) + " ↓" + Guard.human(r.rx) + " · " : "")
                        + (({ shell: "dari shell · ", port: "port C2 · ", baru: "program baru · ", c2: "IP C2 · ", jembatan: "jembatan · " })[r.flag] || (r.tty ? "terminal · " : ""))
                        + (r.lan ? "LAN" : "internet")
                  color: r.flag === "c2" ? Theme.danger : r.flag ? Theme.warn : Theme.dim }
        }
    }

    // ---- inbound ----
    Head { visible: Guard.enabled; text: "KONEKSI MASUK · " + Guard.inbound.length; Layout.topMargin: 14 }
    Txt { visible: Guard.enabled && !Guard.inbound.length && Guard.procs > 0; text: "tidak ada yang terhubung ke komputer ini dari luar"; color: Theme.dim; font.pixelSize: Theme.small }
    Repeater {
        model: Guard.enabled ? Guard.inbound.slice(0, 30) : []
        delegate: Item {
            required property var modelData
            readonly property var r: modelData
            Layout.fillWidth: true
            implicitHeight: 24
            Rectangle { anchors.fill: parent; radius: Theme.radius; color: r.flag ? Theme.a(r.flag === "asing" ? Theme.warn : Theme.danger, 0.10) : "transparent" }
            Txt { x: 8; width: 170; anchors.verticalCenter: parent.verticalCenter; elide: Text.ElideRight; font.pixelSize: Theme.small
                  text: r.comm ? r.comm + " · " + r.pid : "uid " + r.uid; color: r.flag ? Theme.warn : r.comm ? Theme.fg : Theme.dim }
            Txt { x: 186; anchors.verticalCenter: parent.verticalCenter; font.pixelSize: Theme.small
                  text: "← " + r.remote + "  ke port " + r.lport; color: r.flag ? Theme.warn : Theme.muted }
            Txt { anchors.right: parent.right; anchors.rightMargin: 8; anchors.verticalCenter: parent.verticalCenter; font.pixelSize: Theme.small
                  text: (r.tx || r.rx ? "↑" + Guard.human(r.tx) + " ↓" + Guard.human(r.rx) + " · " : "")
                        + (({ jembatan: "diteruskan keluar · ", asing: "program tak dikenal · ", c2: "IP C2 · " })[r.flag] || "") + (r.lan ? "LAN" : "internet")
                  color: r.flag === "jembatan" || r.flag === "c2" ? Theme.danger : r.flag ? Theme.warn : Theme.dim }
        }
    }

    // ---- listening ----
    Head { visible: Guard.enabled; text: "PORT TERBUKA · " + Guard.listening.filter(l => !l.local).length + " ke jaringan"; Layout.topMargin: 14 }
    Flow {
        visible: Guard.enabled
        Layout.fillWidth: true
        spacing: 6
        Repeater {
            model: Guard.enabled ? Guard.listening.filter(l => l.proto === "tcp") : []
            delegate: Rectangle {
                required property var modelData
                readonly property var l: modelData
                width: lT.implicitWidth + 16; height: 24
                radius: Theme.radius
                color: l.new ? Theme.a(Theme.warn, 0.12) : "transparent"
                border.width: 1; border.color: l.new ? Theme.warn : Theme.line
                opacity: l.local ? 0.55 : 1
                Txt { id: lT; anchors.centerIn: parent; font.pixelSize: Theme.small
                      text: l.port + "  " + (l.comm || "uid " + l.uid) + (l.local ? " · lokal" : "") + (l.new ? " · baru" : "")
                      color: l.new ? Theme.warn : Theme.fg }
            }
        }
    }

    // ---- persistence files ----
    RowLayout {
        visible: Guard.enabled
        Layout.fillWidth: true; Layout.topMargin: 14
        Head { text: "FILE STARTUP DIPANTAU · " + Guard.files.length }
        Item { Layout.fillWidth: true }
        Act { visible: Guard.changedFiles.length > 0; text: "Terima semua perubahan"; onClicked: Guard.acceptAll() }
    }
    Txt {
        visible: Guard.enabled
        Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Theme.small
        text: Guard.changedFiles.length ? Guard.changedFiles.length + " file berubah sejak ditandai aman: " + Guard.changedFiles.map(f => f.name).join(", ")
                                        : "Semua aman: shell rc, authorized_keys, crontab, autostart, unit systemd user, environment.d, .desktop dan ld.so.preload."
        color: Guard.changedFiles.length ? Theme.warn : Theme.dim
    }

    // ---- exceptions ----
    Head { visible: Guard.enabled; text: "PENGECUALIAN"; Layout.topMargin: 14 }
    Txt { visible: Guard.enabled; Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Theme.small; color: Theme.dim
          text: "Shell yang dijalankan program berikut tidak dianggap mencurigakan saat membuka koneksi (agen AI, editor, shell ini sendiri). Klik untuk menghapus." }
    Flow {
        visible: Guard.enabled
        Layout.fillWidth: true
        spacing: 6
        Repeater {
            model: Guard.allowParents
            delegate: Rectangle {
                id: apc
                required property var modelData
                width: apT.implicitWidth + 16; height: 24
                radius: Theme.radius
                color: apMa.containsMouse ? Theme.a(Theme.danger, 0.12) : "transparent"
                border.width: 1; border.color: apMa.containsMouse ? Theme.danger : Theme.line
                Txt { id: apT; anchors.centerIn: parent; text: apc.modelData + (apMa.containsMouse ? "  ×" : ""); font.pixelSize: Theme.small
                      color: apMa.containsMouse ? Theme.danger : Theme.fg }
                MouseArea { id: apMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: Guard.disallowParent(apc.modelData) }
            }
        }
    }
    Field { visible: Guard.enabled; Layout.preferredWidth: 240; label: "Tambah program induk"; placeholder: "mis. vscodium"
            onCommitted: v => { Guard.allowParent(v.trim()); value = ""; } }
    Repeater {
        model: Guard.enabled ? Guard.ignore : []
        delegate: RowLayout {
            required property var modelData
            Layout.fillWidth: true
            Txt { Layout.fillWidth: true; elide: Text.ElideRight; font.pixelSize: Theme.small; color: Theme.muted
                  text: "diabaikan: " + modelData.rule + " · " + modelData.match }
            Act { text: "Pantau lagi"; onClicked: Guard.unignore(modelData) }
        }
    }

    // ---- history ----
    Head { visible: Guard.enabled && Guard.history.length > 0; text: "RIWAYAT"; Layout.topMargin: 14 }
    Repeater {
        model: Guard.enabled ? Guard.history.slice(0, 12) : []
        delegate: RowLayout {
            required property var modelData
            Layout.fillWidth: true
            spacing: 8
            SevTag { sev: modelData.sev }
            Txt { Layout.fillWidth: true; elide: Text.ElideRight; font.pixelSize: Theme.small; color: Theme.fg
                  text: modelData.title + (modelData.comm ? " · " + modelData.comm : "") }
            Txt { font.pixelSize: Theme.small; color: Theme.dim; text: "selesai " + gp.ago(modelData.ended) + " lalu" }
        }
    }
    Item { Layout.preferredHeight: 8 }
}
