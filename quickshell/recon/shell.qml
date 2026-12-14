//@ pragma UseQApplication
import Quickshell
import Quickshell.Io
import Quickshell.Services.SystemTray
import QtQuick

// RECON / REDACTED pentester shell for niri.
// Run: qs -c recon   (after install.sh links this folder into ~/.config/quickshell/recon)
// Replaces veil/permen: run only one shell at a time (bar + notification server).
ShellRoot {
    Variants { model: Quickshell.screens; Wall {} }
    Variants { model: Quickshell.screens; Bar {} }
    Variants { model: Quickshell.screens; Widgets {} }
    NotifPopups {}
    ControlCenter {}
    TrayMenu {}
    Variants { model: Quickshell.screens; ThemeFx {} }
    Variants { model: Quickshell.screens; FocusFx {} }
    Switcher { id: switcherUi }
    Clipboard { id: clipUi }
    PowerMenu { id: powerUi }
    Osd { id: osdUi }
    NetPanel {}
    SettingsWindow { id: settingsUi }
    Calc { id: calcUi }

    // Private clipboard history watcher (RAM-only). Restarts if it dies.
    Process {
        id: clipWatch
        command: ["python3", "-I", Quickshell.shellDir + "/scripts/clipboard-history.py", "watch"]
        running: true
        onExited: clipRestart.restart()
    }
    Timer { id: clipRestart; interval: 3000; onTriggered: clipWatch.running = true }

    // Touch singletons so polling and the notification server start immediately.
    readonly property var _boot: [Ops.theme, Notifs.unread, Sysmon.temp]

    // VPN state changes → toast. A drop is critical and sticky: stop engagement traffic until it is back.
    Connections {
        target: Ops
        property real dropToast: 0     // sticky "VPN terputus" toast, cleared when the VPN is back
        function onVpnEvent(up, iface, ip) {
            if (up) {
                if (dropToast) { Notifs.drop(dropToast); dropToast = 0; }
                Notifs.push("VPN tersambung", iface + " · " + ip, false);
            } else {
                dropToast = Notifs.push("● VPN terputus", "Trafik keluar lewat jaringan biasa. Hentikan aktivitas engagement sampai VPN tersambung lagi.", true, "", true);
            }
        }
        function onTargetEvent(ip) { if (ip) Notifs.push("Target terkunci", "tgt " + ip + (Ops.op ? " · op " + Ops.op : ""), false); }
    }

    IpcHandler {
        target: "recon"
        function cc(): void { Ops.ccOpen = !Ops.ccOpen; }
        function monitor(): void { Ops.monOpen = !Ops.monOpen; }   // peek: widgets above windows
        function theme(name: string): void { if (name === "recon" || name === "redacted") Ops.requestTheme(name); }
        function toggleTheme(): void { Ops.requestTheme(Theme.redacted ? "recon" : "redacted"); }
        function target(ip: string): void { Ops.setTarget(ip); }
        function op(name: string): void { Ops.setOp(name); }
        function dnd(): void { Ops.dnd = !Ops.dnd; }
        function clipboard(): void { clipUi.toggle(); }
        function power(): void { powerUi.toggle(); }
        function network(): void { Ops.netOpen = !Ops.netOpen; if (Ops.netOpen) Ops.ccOpen = false; }
        function settingsPage(page: string): void { Ops.openSettings(page); }
        function calc(): void { calcUi.toggle(); }
        // guard on | off | status (default) → JSON summary of current findings
        function guard(cmd: string): string {
            if (cmd === "on") Guard.setEnabled(true); else if (cmd === "off") Guard.setEnabled(false);
            return JSON.stringify({ status: Guard.status(), ms: Guard.ms, procs: Guard.procs, outbound: Guard.outbound.length,
                                    findings: Guard.findings.map(f => f.sev + " " + f.rule + " " + (f.comm || f.detail || "") + (f.pid ? "[" + f.pid + "]" : "") + (f.remote ? " -> " + f.remote : "")) });
        }
        // night off | auto | on | toggle | cycle | <kelvin> | status (default) → mode + state
        function night(cmd: string): string {
            if (cmd === "toggle") Night.toggle(); else if (cmd === "cycle") Night.cycle();
            else if (/^\d{4}$/.test(cmd)) Night.setTemp(parseInt(cmd)); else if (cmd) Night.setMode(cmd);
            return Night.mode + " | " + (Night.active ? "aktif " + Night.temp + "K" : "tidak aktif") + " | " + Night.sunset + "-" + Night.sunrise + (Night.conflict ? " | TERHALANG: night light lain memegang layar" : "");
        }
        // bluetooth on | off | toggle | scan | status (default) → status text
        function bluetooth(cmd: string): string {
            if (cmd === "on") Bt.setEnabled(true); else if (cmd === "off") Bt.setEnabled(false);
            else if (cmd === "toggle") Bt.toggle(); else if (cmd === "scan") Bt.scan(!Bt.scanning);
            return Bt.status() + " | " + Bt.devices.map(d => (d.connected ? "*" : d.paired ? "+" : "-") + Bt.label(d) + (Bt.batt(d) >= 0 ? " " + Bt.batt(d) + "%" : "")).join(", ");
        }
        // power mode: saver | balanced | performance | cycle
        function powerMode(mode: string): string { if (mode === "cycle") Power.cycleProfile(); else if (mode) Power.setProfile(mode); return Power.profileKey; }
        function battery(): string {
            if (!Power.present) return "none";
            return Power.pct + "% " + Power.stateText() + (Power.timeText() ? " " + Power.timeText() : "")
                 + " · health " + Math.round(Power.health) + "% · mode " + Power.profileKey
                 + " · limit " + (Power.limitSupported ? (Power.limitOn ? "on " : "off ") + Power.limitStart + "-" + Power.limitEnd : "n/a");
        }
        function settings(): void { Ops.settingsOpen = !Ops.settingsOpen; if (Ops.settingsOpen) Ops.ccOpen = false; }
        function osd(kind: string, value: int, muted: bool): void { osdUi.show(kind, value, muted); }
        // Alt+Tab switcher: "next" | "prev" | "commit" | "cancel".
        function switcher(cmd: string): void {
            if (cmd === "prev") switcherUi.step(-1); else if (cmd === "commit") switcherUi.commit();
            else if (cmd === "cancel") switcherUi.cancel(); else switcherUi.step(1);
        }
        // Preview the VPN connect/drop animation + toast without touching the real connection.
        function testVpn(up: bool): void { Ops.vpnEvent(up, Ops.vpnIf || "proton0", Ops.vpnIp || "10.2.0.2"); }
        function trayMenu(index: int): void { const it = SystemTray.items.values[index]; if (it) Ops.openTrayMenu(it, Quickshell.screens[0].width - 260); }
        function trayList(): string { return JSON.stringify(SystemTray.items.values.map((it, i) => i + ":" + (it.title || it.id))); }
        function floating(on: bool): void { Ops.setFloating(on); }
        function toggleFloating(): void { Ops.setFloating(!Ops.floating); }
        function notify(title: string, body: string): void { Notifs.push(title, body, false); }
        function dismissAll(): void { Notifs.popups.clear(); }
        function status(): string { return JSON.stringify({ theme: Ops.theme, op: Ops.op, target: Ops.target, vpn: Ops.vpnIp, cpu: Ops.cpu, mem: Ops.mem }); }
    }
}
