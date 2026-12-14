<div align="center">

# Fieldops

**A pentester desktop for niri, with a built-in intrusion monitor that shows what actually leaves your machine.**

![niri](https://img.shields.io/badge/compositor-niri-B8F35A?style=flat-square&labelColor=0A0C0B)
![Quickshell](https://img.shields.io/badge/shell-Quickshell-B8F35A?style=flat-square&labelColor=0A0C0B)
![Wayland](https://img.shields.io/badge/Wayland-only-5CE1E6?style=flat-square&labelColor=0A0C0B)
![Fedora | Arch](https://img.shields.io/badge/distro-Fedora%20%7C%20Arch-FFB020?style=flat-square&labelColor=0A0C0B)
![MIT License](https://img.shields.io/badge/license-MIT-D7DED9?style=flat-square&labelColor=0A0C0B)

<a href="docs/demo.mp4"><img src="docs/demo.webp" alt="Fieldops demo: set a target, a reverse shell lands, Jaga catches and records it, theme switch" width="100%"></a>

<sub>▶ <a href="docs/demo.mp4">Watch the full 70-second demo (MP4)</a></sub>

[Highlights](#highlights) ·
[Screenshots](#screenshots) ·
[Installation](#installation) ·
[Usage](#usage) ·
[Features](#features) ·
[Jaga](#jaga-intrusion--c2-monitor) ·
[Troubleshooting](#troubleshooting)

</div>

---

## Highlights

- **Built around the engagement.** The current operation, target and VPN/LHOST appear in the bar, prompt, system card, lock screen and wallpaper. One command sets them: `target 10.10.11.28`.
- **Two complete themes.** *RECON* (tactical, lime on black) and *REDACTED* (classified dossier). One click restyles niri, the shell, terminals, prompt, launcher, GTK apps, Firefox, and the lock and login screens.
- **Jaga, an intrusion & C2 monitor.** It detects reverse shells, unknown malware, C2 beacons and pivots, then **records what the process sends, receives, runs and reads**, and turns it into plain findings.
- **A full shell, not just a bar.** Control center, notifications, clipboard history that never stores secrets, calculator with live exchange rates, window switcher, power menu, network/Bluetooth/sound/power settings.
- **recon-memd.** A small Rust daemon that keeps RAM free without killing or freezing anything.
- **One-command install, one-command undo.** Everything is symlinked, and every replaced file is backed up.

> The interface is in Indonesian.

## Screenshots

**The RECON theme.** The operation, target and VPN appear in the bar and the prompt:

![RECON desktop](docs/desktop-recon.png)

**Jaga catching a reverse shell.** A secret leaves the machine, and a command from the network is executed. The process is recorded while the critical findings appear:

![Jaga findings](docs/jaga.png)

**The recording itself.** Every byte received (`←`) and sent (`→`), every command executed (`$`), and the alerts derived from them:

![Jaga transcript](docs/jaga-transcript.png)

**The REDACTED theme.** The bar moves to the bottom, the target is "stamped", and a classification cell is added:

![REDACTED theme](docs/desktop-redacted.png)

| Control center | Desktop widgets |
|:---:|:---:|
| ![Control center](docs/control-center.png) | ![Widgets](docs/widgets.png) |
| **Power menu** | **Lock screen** |
| ![Power menu](docs/power-menu.png) | ![Lock screen](docs/lock.png) |

<sub>The demo and the screenshots are real captures of the running desktop at 1920×1080. The engagement (`htb-sea`, 10.10.11.28) and the terminal output are demo data, and the reverse shell is a harmless loopback test. The Wi-Fi name, notification history, and user and host names are hidden.</sub>

## Installation

### Supported systems

| Distro | Packages |
|---|---|
| **Fedora** | Official repos, plus the COPRs `avengemedia/danklinux` (quickshell, ghostty) and `atim/starship` |
| **Arch** | Official repos; anything missing comes from the AUR via `paru` or `yay` |
| Others | Install the packages the installer lists, then run `./install.sh --no-deps` |

You need niri 26.04+ and an x86_64 machine (Jaga's recorder is x86_64-only).

### Quick start

```bash
git clone https://github.com/<you>/fieldops.git ~/fieldops
cd ~/fieldops
./install.sh
```

Log out and back in to a niri session. That's it.

### Installer options

| Option | Effect |
|---|---|
| `--theme redacted` | Start with the REDACTED theme (you can switch any time) |
| `--greeter` | Also install the Fieldops login screen (greetd + dms-greeter, needs sudo) |
| `--no-deps` | Skip package installation |
| `--replace-niri` | Use the bundled niri config even if yours already includes Fieldops |
| `--no-start` | Don't enable or start the user services |
| `--dry-run` | Print every action without changing anything |
| `-y` | Don't ask questions |

### What the installer changes

- **Symlinks, not copies.** Configs point into the repo, so `git pull` updates Fieldops in place.
- **Backups.** Every file it replaces is moved to `~/.local/share/recon/backup/<time>/` and recorded in a manifest.
- **niri config.** Your existing `config.kdl` is backed up and replaced with the bundled one. Personal settings (keyboard layout, monitors, extra binds) go in `~/.config/niri/local.kdl`, which is loaded last. The config is checked with `niri validate` before anything else happens.
- **Services.** It enables `recon-shell.service` (bar and notifications) and `recon-memd.service` (RAM trimmer) as user services.

### Uninstall

```bash
./uninstall.sh
```

This stops the services, removes every link, and restores every original file exactly. Installed packages and Jaga recordings are kept.

## Usage

### Keybindings

| Shell | | Windows | |
|---|---|---|---|
| `Mod+Space` | Launcher | `Mod+T` | Terminal (ghostty) |
| `Mod+,` | Control center | `Mod+Q` | Close window |
| `Mod+Alt+S` | Settings | `Mod+F` / `Mod+Shift+F` | Maximize / fullscreen |
| `Mod+V` | Clipboard history | `Mod+Shift+T` | Toggle floating |
| `Mod+Alt+N` | Network panel | `Mod+H J K L` | Move focus |
| `Mod+Alt+K` | Calculator & exchange rates | `Mod+1…9` | Go to workspace |
| `Mod+Alt+M` | Night mode | `Mod+O` | Overview |
| `Mod+Shift+M` | Bring widgets to the front | `Alt+Tab` | Window switcher |
| `Mod+Alt+L` | Lock screen | `Print` | Screenshot (region) |
| `Super+X` | Power menu | `Ctrl+Print` / `Alt+Print` | Screenshot (screen / window) |

Press `Mod+F1` to see every shortcut on screen.

### Engagement context

```bash
target 10.10.11.28                 # set the target
target -e htb-sea 10.10.11.28      # set the operation name and the target
target                             # show the current context
target -c                          # clear it
```

The bar also shows the IP of your VPN or lab tunnel. OpenVPN `tun`/`tap` interfaces take priority over privacy VPNs, because that IP is your LHOST.

### Switching themes

Open the control center (`Mod+,`) and pick **RECON** or **REDACTED**. niri, the shell and GTK apps switch immediately; terminals and Firefox pick up the change in new windows.

## Features

### Desktop shell

| Component | What it does |
|---|---|
| **Bar** | Workspaces, operation, VPN, target, focused window, CPU/RAM, Jaga status, tray, clock |
| **Control center** | Theme, engagement fields, quick toggles (DND, VPN, night mode, floating, animations), notification history |
| **Notifications** | Built-in notification server; Jaga's critical alerts stay on screen until dismissed |
| **Clipboard** | RAM-only history that expires after 1 hour; passwords, tokens, keys and OTPs are never stored |
| **Calculator** | Live results, `ans`, history, and currency conversion (`100 usd`) |
| **Window switcher** | `Alt+Tab` as a target-list HUD; in REDACTED, the other titles are censored |
| **Power menu** | Lock, restart shell, suspend, log out, reboot, power off; the destructive actions need a second press |
| **Widgets** | Clock, engagement, CPU, memory (including recon-memd savings), network, top processes |
| **Wallpaper** | Procedural grid and crosshair that "locks on" when a target is set |
| **Focus effect** | Corner brackets snap onto the window that gets focus |

### Settings

| Page | Contents |
|---|---|
| **Tampilan** (appearance) | Theme, animations |
| **Layar** (displays) | Resolution, scale, position (validated with automatic rollback); night mode schedule and temperature |
| **Suara** (sound) | Output and input devices, per-app volume, live level meter, which apps are using the microphone |
| **Bluetooth** | Power, scan, pair, connect, forget, device battery |
| **Daya** (power) | Battery, power profile, charge limit |
| **Jaga** | The intrusion monitor (see below) |
| **Jendela** (windows) | Global floating or tiling mode |
| **Startup** | Autostart apps (user overrides only; `/etc` is left untouched) |

### Theming

Switching the theme restyles all of the following together: niri, the shell, ghostty, kitty, fish syntax colours, the starship prompt, fuzzel, fastfetch, GTK 3/4, the Firefox UI and start page, and the lock and login screens.

## Jaga: intrusion & C2 monitor

Jaga runs as your user, with no root, and scans every 3 seconds (a scan takes about 60 ms). Open it from **Settings → Jaga**.

### What it detects

| Category | Examples |
|---|---|
| **Remote shells** | A shell whose stdin/stdout is a socket; reverse-shell one-liners (`/dev/tcp`, `nc -e`, socat, `pty.spawn`, `curl \| sh`); a shell spawned by a browser, document viewer or server; an interactive shell without a TTY |
| **Unknown malware** | Programs running from `/tmp`, `/dev/shm` or memory; fake kernel threads; `LD_PRELOAD` injection; programs going online for the first time that no distro package or flatpak owns; trusted binaries that changed |
| **Command & control** | Known C2 and malicious IPs (C2IntelFeeds, abuse.ch Feodo, IPsum, plus your own `~/.config/recon/ioc.txt`); beaconing (regular reconnects, including short-lived ones); typical C2 ports |
| **Bridge / pivot** | An inbound connection forwarded to another host; an internet-connected process reaching many internal hosts; port scans from this machine; tunnel tools (`ssh -R/-D/-L`, chisel, ligolo, frp, socat, proxychains, iodine); IP forwarding switched on |
| **Exfiltration** | Large uploads from suspicious processes, with bytes sent and received shown per connection |
| **Persistence** | Changes to shell rc files, `authorized_keys`, crontab, autostart entries, systemd user units, environment.d, `.desktop` files, `/etc/ld.so.preload`; new listening ports |

### Activity recording

For serious findings, Jaga attaches to the process with its own ptrace-based syscall tracer (strace isn't needed). It follows the process and its children, and records:

- **Network data:** every byte sent and received, so you see the C2's commands and the replies. For a bridge, it records what is forwarded to the real target (SQL, Redis, HTTP, SMB/RDP/SSH logins, SOCKS targets).
- **Commands:** every program executed.
- **Files:** every file read or written.

The recording is decoded into findings such as:

- a command received from the network was executed
- the contents of `~/.aws/credentials` were found in outgoing data, including when base64-encoded
- a secret, archive or browser database was sent out
- DNS tunnelling, an HTTP C2 request and its User-Agent, or a TLS server name (SNI)
- a payload was downloaded, persistence was written, or traces were wiped (`history -c`)

For processes owned by root, a finding offers **Capture packets (root)** instead, which runs `pkexec tcpdump` on that single connection.

Each finding has actions: stop or kill the process, record it, open its transcript, copy the evidence (ready to paste into a report), ignore it, or allow it. A 10-minute **learning mode** records what is normal on your machine.

### Recordings and privacy

Recordings are saved to `~/.local/state/recon/jaga/<time>-<program>-<pid>/` (mode 0700):

| File | Contents |
|---|---|
| `transcript.txt` | Human-readable timeline |
| `events.jsonl` | Full captured data |
| `summary.json` | Summary shown in the UI |

Secrets are masked on screen and in notifications, but **not** in the recording, which is kept as evidence. Treat recordings as sensitive and never commit them; `.gitignore` already excludes them.

### Limitations

- TLS content can't be read; you see the destination, server name, sizes and timing.
- Attaching needs `kernel.yama.ptrace_scope = 0`, which is the default on Fedora and Arch, and works only on your own processes.
- Tracing slows the traced program down, and malware that checks for a debugger can notice it.
- The recorder is x86_64 only, and the heuristics can produce false positives.

## Other components

<details>
<summary><b>recon-memd</b>: RAM trimmer (Rust)</summary>

recon-memd moves the cold memory of apps you haven't used for a while into zram (compressed swap in RAM). It never kills, freezes or restarts anything; pages come back automatically when the app touches them.

- It never touches the focused window, the shell, audio or the session services.
- It backs off when an app is busy, when the system is under memory pressure, or when swap is low.
- Optional per-app soft caps (for example `firefox 8G`) slow an app down above its cap instead of killing it.

See [`recon-memd/README.md`](recon-memd/README.md) for details.
</details>

<details>
<summary><b>Lock screen & login screen</b></summary>

- **Lock screen** (`Mod+Alt+L`) uses ext-session-lock with PAM (`/etc/pam.d/swaylock`). It shows "SESSION SEALED", the clock, and the operation, target and user. The emergency fallback is `Mod+Ctrl+Alt+L`.
- **Login screen** (optional, `./install.sh --greeter`) is a re-skinned DankMaterialShell greeter running under greetd, and its theme follows the shell. See [`quickshell/recon-login/ACTIVATE.md`](quickshell/recon-login/ACTIVATE.md).
</details>

<details>
<summary><b>Mockups</b></summary>

`preview/` contains static HTML mockups of the desktop. `preview/desktop.html` is interactive and includes a fake terminal.
</details>

## Project structure

```
.
├── install.sh / uninstall.sh   installer and exact undo
├── niri/                       base config, keybinds, theme layers (recon.kdl, redacted.kdl)
├── quickshell/
│   ├── recon/                  the shell: bar, panels, settings, widgets
│   │   └── scripts/
│   │       ├── guard.py        Jaga scanner
│   │       └── guard_tap.py    Jaga recorder & protocol decoders
│   ├── recon-lock/             lock screen
│   └── recon-login/            login screen (optional)
├── recon-memd/                 RAM trimmer daemon (Rust)
├── systemd/                    user services
├── bin/target                  engagement helper
├── ghostty/ kitty/ fish/ starship/ fuzzel/ fastfetch/ gtk/ firefox/
│                               per-theme app configs
├── docs/                       screenshots
└── preview/                    HTML mockups
```

## Troubleshooting

| Problem | Fix |
|---|---|
| No bar after login | `systemctl --user status recon-shell` and `journalctl --user -u recon-shell -e`. Only one bar/notification shell can run; Fieldops stops DMS and similar shells when it starts. |
| niri reports a config error | Run `niri validate`. Your own lines belong in `~/.config/niri/local.kdl`. |
| Lock screen rejects your password | Make sure `/etc/pam.d/swaylock` exists (install `swaylock`). The fallback lock is `Mod+Ctrl+Alt+L`. |
| Jaga can't attach to a process | Another debugger already traces it, it belongs to another user, or `ptrace_scope` > 0. Use **Capture packets (root)** instead. |
| `target: command not found` | Add `~/.local/bin` to your `PATH`. |

## License

Fieldops is released under the [MIT License](LICENSE).

Bundled third-party parts keep their own licenses: the login screen code from DankMaterialShell (MIT, [`quickshell/recon-login/LICENSE.dms`](quickshell/recon-login/LICENSE.dms)) and the fonts in `quickshell/recon-login/` (SIL OFL / Apache 2.0, license files next to each font).

## Credits

The login screen is based on the [DankMaterialShell](https://github.com/AvengeMedia/DankMaterialShell) greeter (MIT, see [`quickshell/recon-login/LICENSE.dms`](quickshell/recon-login/LICENSE.dms)). Threat-intel feeds come from [C2IntelFeeds](https://github.com/drb-ra/C2IntelFeeds), [abuse.ch Feodo Tracker](https://feodotracker.abuse.ch) and [IPsum](https://github.com/stamparm/ipsum).
