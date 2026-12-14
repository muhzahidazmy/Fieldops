# recon-memd

Keeps RAM free **without stopping anything**. Every app niri launches runs in its own cgroup
scope, and user services run in `app.slice` too; for apps you haven't focused for a while, recon-memd asks the kernel
(`memory.reclaim` with `swappiness=max`) to move a small batch of their *cold anonymous memory*
into zram (compressed swap in RAM, ~3:1 here). Nothing is killed, frozen or restarted; pages
come back automatically, with a small CPU cost, the moment the app touches them.

No root needed: the user's `app.slice` is delegated to the user. The daemon uses ~2 MB.

## What it never touches

- the focused window, the RECON shell, the sleep-lock helper, portals, dbus, dconf, keyring,
  polkit, everything in `session.slice` (niri, pipewire, wireplumber), and anything in `~/.config/recon-memd/exclude` (one name per line,
  matched against the app name)
- system services (MariaDB, Docker, nginx… run as root in `system.slice`)

## When it backs off

| condition | behaviour |
|---|---|
| app used < 2 min ago | wait (`baru dipakai`) |
| app using > 3 % CPU | skip (`sibuk`): it's doing real work |
| app pulls reclaimed memory back in (> 2 MiB refaults per tick) | pause it 10 min (`jeda`) |
| app ≤ 48 MiB anon, or ≥ 85 % already in swap | leave it (`sudah ringan`) |
| memory pressure (PSI some avg10 > 5) | skip the whole tick |
| swap < 25 % free | skip the whole tick |

At most `anon/8` (8–128 MiB) per app per 10 s tick, so it trims gradually.

## Soft caps (stop the 25 GB spikes)

`~/.config/recon-memd/caps` (created with defaults, reloaded on change):

    firefox 8G
    opencode 6G
    cline 6G

Each matching app gets `memory.high` = its cap. Above it the app is **not killed**: the kernel
slows its allocations and moves the excess into zram, so the rest of the desktop keeps its RAM
and systemd-oomd has no reason to kill anything. Remove a line (or write `max`) to lift a cap.
`cap_hits` in the stats counts how often an app hit its ceiling. If that climbs while the app
feels sluggish, raise its cap. Terminal jobs have no default cap on purpose (hashcat, builds…).

Every spike above 70 % RAM is logged with the biggest programs to
`~/.local/state/recon-memd/peaks.jsonl`.

## Use

    recon-memd --once --dry-run --idle 0     # one pass, only print what it would do
    systemctl --user status recon-memd        # the service (installed by ../install.sh)
    journalctl --user -u recon-memd -f        # what it trims
    cat $XDG_RUNTIME_DIR/recon-memd.json      # stats (shown in the RECON Memory widget)

`saved` in the stats = zram uncompressed − zram actually used = RAM really freed.

Build: `cargo build --release --offline` (only dependency: serde_json).
