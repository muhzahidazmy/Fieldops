#!/usr/bin/env python3
"""NetworkManager helper for the RECON network panel. Always prints one JSON object.

  net.py list            state: wifi radio, wifi networks, vpn/wireguard + ethernet profiles
  net.py rescan          ask NM for a fresh Wi-Fi scan
  net.py wifi on|off     radio
  net.py up NAME         activate a saved connection (wifi, vpn, wireguard, ethernet)
  net.py down NAME       deactivate it
  net.py join SSID       join a Wi-Fi network; for secured networks the password is read from
                         stdin (one line) and handed to NM through a 0600 file in
                         $XDG_RUNTIME_DIR, never on a command line.
  net.py forget NAME     delete a saved connection
"""
import json, os, subprocess, sys, tempfile

NMCLI = ["nmcli", "-t", "-e", "yes"]
VPN_TYPES = {"vpn", "wireguard"}


def split(line):
    """Split an nmcli -t -e yes line on unescaped ':'."""
    out, cur, esc = [], [], False
    for ch in line:
        if esc: cur.append(ch); esc = False
        elif ch == "\\": esc = True
        elif ch == ":": out.append("".join(cur)); cur = []
        else: cur.append(ch)
    out.append("".join(cur))
    return out


def nm(*args, check=True, timeout=30, stdin=None):
    r = subprocess.run(NMCLI + list(args), capture_output=True, text=True, timeout=timeout, input=stdin)
    if check and r.returncode != 0:
        raise RuntimeError((r.stderr or r.stdout).strip().splitlines()[-1] if (r.stderr or r.stdout).strip() else "nmcli gagal")
    return r.stdout


def state():
    radio = nm("radio", "wifi").strip() == "enabled"
    saved = []
    for line in nm("-f", "NAME,TYPE,DEVICE,ACTIVE", "connection", "show").splitlines():
        if not line: continue
        name, typ, dev, active = (split(line) + ["", "", "", ""])[:4]
        typ = typ.replace("802-11-wireless", "wifi").replace("802-3-ethernet", "ethernet")
        if typ in ("bridge", "loopback", "dummy", "tun", "veth"): continue
        saved.append({"name": name, "type": typ, "device": dev, "active": active == "yes"})
    known = {c["name"] for c in saved if c["type"] == "wifi"}

    nets = {}
    if radio:
        for line in nm("-f", "IN-USE,SSID,SIGNAL,SECURITY", "device", "wifi", "list", "--rescan", "no").splitlines():
            if not line: continue
            inuse, ssid, signal, sec = (split(line) + ["", "", "0", ""])[:4]
            if not ssid: continue
            sig = int(signal or 0)
            prev = nets.get(ssid)
            if prev and prev["signal"] >= sig and not inuse.strip(): continue
            nets[ssid] = {"ssid": ssid, "signal": sig, "secure": bool(sec.strip()) and sec.strip() != "--",
                          "security": sec.strip(), "active": bool(inuse.strip()) or (prev or {}).get("active", False),
                          "known": ssid in known}
    wifi = sorted(nets.values(), key=lambda n: (not n["active"], not n["known"], -n["signal"]))

    devs = []
    for line in nm("-f", "DEVICE,TYPE,STATE,CONNECTION", "device").splitlines():
        d, t, s, c = (split(line) + ["", "", "", ""])[:4]
        if t in ("wifi", "ethernet") and s != "unmanaged" and not d.startswith("veth"):
            devs.append({"device": d, "type": t, "state": s, "connection": c})
    return {"ok": True, "radio": radio, "wifi": wifi[:30],
            "vpn": [c for c in saved if c["type"] in VPN_TYPES],
            "ethernet": [c for c in saved if c["type"] == "ethernet"],
            "devices": devs}


def join(ssid):
    nets = {n["ssid"]: n for n in state()["wifi"]}
    net = nets.get(ssid)
    if net and net["known"]:
        nm("connection", "up", "id", ssid, timeout=60); return
    if not net or not net["secure"]:
        nm("device", "wifi", "connect", ssid, timeout=60); return
    pw = sys.stdin.readline().rstrip("\n")
    if not pw:
        raise RuntimeError("Password kosong")
    key_mgmt = "sae" if "WPA3" in net["security"] and "WPA2" not in net["security"] else "wpa-psk"
    nm("connection", "add", "type", "wifi", "con-name", ssid, "ssid", ssid,
       "wifi-sec.key-mgmt", key_mgmt, "connection.autoconnect", "yes")
    fd, path = tempfile.mkstemp(prefix="recon-net-", dir=os.environ.get("XDG_RUNTIME_DIR") or None)
    try:
        os.fchmod(fd, 0o600)
        with os.fdopen(fd, "w") as f:
            f.write("802-11-wireless-security.psk:" + pw + "\n")
        try:
            nm("connection", "up", "id", ssid, "passwd-file", path, timeout=60)
        except Exception:
            nm("connection", "delete", "id", ssid, check=False)   # don't keep a half-made profile
            raise
    finally:
        try: os.unlink(path)
        except FileNotFoundError: pass


def main():
    a = sys.argv[1:]
    try:
        if not a or a[0] == "list": out = state()
        elif a[0] == "rescan": nm("device", "wifi", "rescan", check=False); out = {"ok": True}
        elif a[0] == "wifi" and len(a) == 2 and a[1] in ("on", "off"): nm("radio", "wifi", a[1]); out = {"ok": True}
        elif a[0] in ("up", "down") and len(a) == 2: nm("connection", a[0], "id", a[1], timeout=60); out = {"ok": True}
        elif a[0] == "join" and len(a) == 2: join(a[1]); out = {"ok": True}
        elif a[0] == "forget" and len(a) == 2: nm("connection", "delete", "id", a[1]); out = {"ok": True}
        else: out = {"ok": False, "error": "perintah tidak dikenal"}
    except subprocess.TimeoutExpired:
        out = {"ok": False, "error": "waktu habis"}
    except Exception as e:
        out = {"ok": False, "error": str(e)}
    print(json.dumps(out))


if __name__ == "__main__":
    main()
