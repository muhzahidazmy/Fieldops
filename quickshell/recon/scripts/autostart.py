#!/usr/bin/env python3
"""XDG autostart manager for the RECON settings window. Prints one JSON object.

  autostart.py list               entries (user overrides system), plus niri spawn-at-startup (read-only)
  autostart.py set ID on|off      enable/disable; system entries get a user override, /etc is never touched
  autostart.py add DESKTOP_ID     copy an installed application into ~/.config/autostart
  autostart.py remove ID          delete a user-only entry (system entries can only be disabled)

systemd's xdg-autostart-generator turns these into app-<id>@autostart.service at login;
`daemon-reload` after a change refreshes the generated units.
"""
import configparser, json, os, re, shutil, subprocess, sys
from pathlib import Path

HOME = Path.home()
USER_DIR = Path(os.environ.get("XDG_CONFIG_HOME", HOME / ".config")) / "autostart"
SYS_DIRS = [Path(d) / "autostart" for d in os.environ.get("XDG_CONFIG_DIRS", "/etc/xdg").split(":") if d]
DATA_DIRS = [Path(os.environ.get("XDG_DATA_HOME", HOME / ".local/share"))] + \
            [Path(d) for d in os.environ.get("XDG_DATA_DIRS", "/usr/local/share:/usr/share").split(":") if d]
DESKTOP = os.environ.get("XDG_CURRENT_DESKTOP", "niri").lower().split(":")
NIRI_CFG = Path(os.environ.get("XDG_CONFIG_HOME", HOME / ".config")) / "niri"
SAFE_ID = re.compile(r"^[A-Za-z0-9._@+-]+\.desktop$")


def read(path):
    cp = configparser.RawConfigParser(strict=False, interpolation=None)
    cp.optionxform = str
    try:
        cp.read(path, encoding="utf-8")
        return dict(cp["Desktop Entry"]) if cp.has_section("Desktop Entry") else {}
    except Exception:
        return {}


def truthy(v): return str(v).strip().lower() in ("true", "1", "yes")


def applies(e):
    only = [x.lower() for x in e.get("OnlyShowIn", "").split(";") if x]
    nots = [x.lower() for x in e.get("NotShowIn", "").split(";") if x]
    if only and not any(d in only for d in DESKTOP): return False
    if nots and any(d in nots for d in DESKTOP): return False
    return True


def installed(e):
    t = e.get("TryExec", "").strip()
    return not t or bool(shutil.which(t)) or (os.path.isabs(t) and os.access(t, os.X_OK))


def entries():
    found = {}
    for d in reversed(SYS_DIRS):
        for f in sorted(d.glob("*.desktop")) if d.is_dir() else []:
            found[f.name] = {"id": f.name, "system": str(f), "user": None}
    if USER_DIR.is_dir():
        for f in sorted(USER_DIR.glob("*.desktop")):
            found.setdefault(f.name, {"id": f.name, "system": None, "user": None})["user"] = str(f)
    out = []
    for i, info in found.items():
        e = read(info["user"] or info["system"])
        base = read(info["system"]) if info["system"] else {}
        merged = {**base, **e}
        enabled = not truthy(merged.get("Hidden", "false")) and truthy(merged.get("X-GNOME-Autostart-enabled", "true"))
        out.append({
            "id": i, "name": merged.get("Name", i[:-8]), "comment": merged.get("Comment", ""),
            "exec": merged.get("Exec", ""), "icon": merged.get("Icon", ""),
            "enabled": enabled, "applies": applies(merged) and installed(merged),
            "reason": "" if applies(merged) and installed(merged) else ("bukan untuk niri" if not applies(merged) else "program tidak terpasang"),
            "source": "user" if info["user"] and not info["system"] else ("override" if info["user"] else "system"),
        })
    out.sort(key=lambda x: (not x["applies"], x["source"] == "system", x["name"].lower()))
    return out


def niri_spawns():
    spawns = []
    for f in sorted(NIRI_CFG.glob("*.kdl")) if NIRI_CFG.is_dir() else []:
        if ".pre-" in f.name or f.name.startswith("config.kdl.") : continue
        try:
            for line in f.read_text().splitlines():
                s = line.strip()
                if s.startswith("spawn-at-startup") or s.startswith("spawn-sh-at-startup"):
                    args = re.findall(r'"((?:[^"\\]|\\.)*)"', s)
                    spawns.append({"file": f.name, "cmd": " ".join(args)})
        except OSError:
            pass
    return spawns


def write_entry(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    lines = ["[Desktop Entry]"] + [f"{k}={v}" for k, v in data.items()]
    tmp = path.with_suffix(".tmp")
    tmp.write_text("\n".join(lines) + "\n", encoding="utf-8")
    tmp.replace(path)


def set_enabled(i, on):
    ent = {e["id"]: e for e in entries()}.get(i)
    if not ent: raise RuntimeError("entri tidak ditemukan")
    user = USER_DIR / i
    src = user if user.exists() else next((d / i for d in SYS_DIRS if (d / i).exists()), None)
    data = read(src) if src else {}
    data["Hidden"] = "false" if on else "true"
    if "X-GNOME-Autostart-enabled" in data: data["X-GNOME-Autostart-enabled"] = "true" if on else "false"
    write_entry(user, data)


def find_app(desktop_id):
    for d in DATA_DIRS:
        p = d / "applications" / desktop_id
        if p.exists(): return p
    return None


def main():
    a = sys.argv[1:]
    try:
        if not a or a[0] == "list":
            print(json.dumps({"ok": True, "entries": entries(), "niri": niri_spawns()})); return
        if a[0] == "set" and len(a) == 3 and SAFE_ID.match(a[1]) and a[2] in ("on", "off"):
            set_enabled(a[1], a[2] == "on")
        elif a[0] == "add" and len(a) == 2 and SAFE_ID.match(a[1]):
            src = find_app(a[1])
            if not src: raise RuntimeError("aplikasi tidak ditemukan")
            data = read(src)
            if not data.get("Exec"): raise RuntimeError("aplikasi tanpa Exec")
            data.pop("Hidden", None); data["X-RECON-Added"] = "true"
            write_entry(USER_DIR / a[1], data)
        elif a[0] == "remove" and len(a) == 2 and SAFE_ID.match(a[1]):
            if any((d / a[1]).exists() for d in SYS_DIRS): raise RuntimeError("entri sistem hanya bisa dimatikan")
            (USER_DIR / a[1]).unlink(missing_ok=True)
        else:
            raise RuntimeError("perintah tidak dikenal")
        subprocess.run(["systemctl", "--user", "daemon-reload"], capture_output=True, timeout=20)
        print(json.dumps({"ok": True}))
    except Exception as e:
        print(json.dumps({"ok": False, "error": str(e)}))


if __name__ == "__main__":
    main()
