//@ pragma UseQApplication
import Quickshell
import Quickshell.Wayland
import Quickshell.Services.Pam
import QtQuick

// RECON / REDACTED lock screen. One process per lock: locks on start, quits after unlocking.
// Same core as veil-lock (ext-session-lock + PAM "swaylock"); only the view differs.
//   Preview (no real lock, quits after 12 s):   RECON_LOCK_PREVIEW=1 qs -c recon-lock
//   + prove PAM answers (wrong password once):  RECON_LOCK_PREVIEW=1 RECON_LOCK_PAMTEST=1 qs -c recon-lock
//   + simulate typing (flicker check):          RECON_LOCK_PREVIEW=1 RECON_LOCK_TYPETEST=1 qs -c recon-lock
// If this process dies while locked, niri keeps the session locked (protocol guarantee);
// recover from a TTY or with the Mod+Ctrl+Alt+L fallback locker.
ShellRoot {
    id: root
    readonly property bool preview: Quickshell.env("RECON_LOCK_PREVIEW") === "1"
    readonly property bool pamTest: Quickshell.env("RECON_LOCK_PAMTEST") === "1"
    Timer { running: root.preview && root.pamTest; interval: 1500; onTriggered: { lockState.pass = "recon-wrong-test"; lockState.tryUnlock(); } }

    QtObject {
        id: lockState
        property string user: Quickshell.env("USER")
        property string pass: ""
        property string err: ""
        property bool busy: false
        property bool granted: false
        property int fails: 0
        signal rejected()
        function tryUnlock() {
            if (busy || granted || pass === "") return;
            if (root.preview && !root.pamTest) { err = "Mode pratinjau: tidak ada password yang diperiksa"; pass = ""; rejected(); return; }
            busy = true; err = "";
            pam.start();
        }
    }

    PamContext {
        id: pam
        configDirectory: "/etc/pam.d"
        config: "swaylock"
        onPamMessage: { if (this.responseRequired) this.respond(lockState.pass); }
        onCompleted: result => {
            lockState.busy = false;
            console.log("RECON-LOCK pam result", result === PamResult.Success ? "success" : "fail");
            if (result === PamResult.Success) {
                lockState.pass = "";
                lockState.granted = true;
                unlockTimer.start();
            } else {
                lockState.fails++;
                lockState.err = result === PamResult.MaxTries ? "Terlalu banyak percobaan, tunggu sebentar" : "Akses ditolak";
                lockState.pass = "";
                lockState.rejected();
            }
        }
        onError: err => { console.log("RECON-LOCK pam error", err); lockState.busy = false; lockState.err = "Autentikasi gagal"; lockState.pass = ""; lockState.rejected(); }
    }

    Timer { id: quitTimer; interval: 150; onTriggered: Qt.quit() }
    // Let "ACCESS GRANTED" + the decrypt play, then release the session lock.
    Timer { id: unlockTimer; interval: 650; onTriggered: { lock.locked = false; quitTimer.start(); } }

    WlSessionLock {
        id: lock
        locked: !root.preview
        property bool wasSecure: false
        onSecureChanged: {
            if (secure) { wasSecure = true; return; }
            if (wasSecure && locked) quitTimer.start();
        }
        WlSessionLockSurface {
            id: surf
            color: LockTheme.bg
            LockView {
                anchors.fill: parent
                st: lockState
                primary: surf.screen === null || surf.screen === Quickshell.screens[0]
            }
        }
    }

    Variants {
        model: root.preview ? Quickshell.screens : []
        PanelWindow {
            required property var modelData
            screen: modelData
            anchors { top: true; bottom: true; left: true; right: true }
            exclusionMode: ExclusionMode.Ignore
            color: LockTheme.bg
            WlrLayershell.layer: WlrLayer.Overlay
            WlrLayershell.namespace: "recon-lock-preview"
            WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive
            LockView { anchors.fill: parent; st: lockState; primary: modelData === Quickshell.screens[0] }
        }
    }
    Timer { running: root.preview; interval: 12000; onTriggered: Qt.quit() }
}
