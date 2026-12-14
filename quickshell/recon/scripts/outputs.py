#!/usr/bin/env python3
"""Display (niri output) helper for the RECON settings window. Prints one JSON object.

  outputs.py list                 all outputs: modes, current mode, scale, rotation, position, VRR
  outputs.py apply NAME JSON      apply a desired state live, changing only what differs, e.g.
                                  {"enabled":true,"mode":"1920x1080@100.000","scale":1.25,
                                   "transform":"normal","x":0,"y":0,"vrr":false}
  outputs.py save                 persist the *current* live state to ~/.config/niri/recon-outputs.kdl
                                  (included after dms/outputs.kdl, so it wins); validated, rolled back on error

Live changes alone are temporary (niri forgets them on config reload); `save` makes them stick.
"""
import json, os, subprocess, sys
from pathlib import Path

CFG = Path(os.environ.get("XDG_CONFIG_HOME", Path.home() / ".config")) / "niri"
SAVE = CFG / "recon-outputs.kdl"
# IPC transform names → CLI/KDL names
TRANSFORM = {"Normal": "normal", "_90": "90", "_180": "180", "_270": "270", "Flipped": "flipped",
             "Flipped90": "flipped-90", "Flipped180": "flipped-180", "Flipped270": "flipped-270"}


def niri(*a, check=True):
    r = subprocess.run(["niri", "msg"] + list(a), capture_output=True, text=True, timeout=10)
    if check and r.returncode != 0:
        raise RuntimeError((r.stderr or r.stdout).strip() or "niri msg gagal")
    return r.stdout


def mode_str(m):
    return f'{m["width"]}x{m["height"]}@{m["refresh_rate"] / 1000:.3f}'


def outputs():
    raw = json.loads(niri("-j", "outputs"))
    out = []
    for name, o in sorted(raw.items()):
        modes = o.get("modes", [])
        cur = o.get("current_mode")
        lg = o.get("logical") or {}
        seen, uniq = set(), []
        for m in modes:
            k = mode_str(m)
            if k in seen: continue
            seen.add(k)
            uniq.append({"id": k, "w": m["width"], "h": m["height"], "hz": round(m["refresh_rate"] / 1000, 2),
                         "preferred": bool(m.get("is_preferred"))})
        out.append({
            "name": name,
            "label": " ".join(x for x in (o.get("make"), o.get("model")) if x and x != "Unknown") or name,
            "enabled": cur is not None and bool(lg),
            "mode": mode_str(modes[cur]) if cur is not None and cur < len(modes) else "",
            "modes": uniq,
            "scale": lg.get("scale", 1.0), "transform": TRANSFORM.get(lg.get("transform", "Normal"), "normal"),
            "x": lg.get("x", 0), "y": lg.get("y", 0), "lw": lg.get("width", 0), "lh": lg.get("height", 0),
            "vrr_supported": bool(o.get("vrr_supported")), "vrr": bool(o.get("vrr_enabled")),
            "physical": o.get("physical_size"),
        })
    return out


def apply(name, want):
    cur = next((o for o in outputs() if o["name"] == name), None)
    if not cur: raise RuntimeError(f"output {name} tidak ada")
    if want.get("enabled") is False:
        others = [o for o in outputs() if o["enabled"] and o["name"] != name]
        if not others: raise RuntimeError("tidak bisa mematikan layar terakhir yang menyala")
        if cur["enabled"]: niri("output", name, "off")
        return
    if not cur["enabled"]:
        niri("output", name, "on")
    if want.get("mode") and want["mode"] != cur["mode"]:
        niri("output", name, "mode", want["mode"])
    if "scale" in want and abs(float(want["scale"]) - float(cur["scale"])) > 1e-3:
        niri("output", name, "scale", str(want["scale"]))
    if want.get("transform") and want["transform"] != cur["transform"]:
        niri("output", name, "transform", want["transform"])
    if "x" in want and "y" in want and (int(want["x"]) != cur["x"] or int(want["y"]) != cur["y"]):
        niri("output", name, "position", "set", str(int(want["x"])), str(int(want["y"])))
    if "vrr" in want and cur["vrr_supported"] and bool(want["vrr"]) != cur["vrr"]:
        niri("output", name, "vrr", "on" if want["vrr"] else "off")


def save():
    lines = ["// Managed by the RECON settings window (Setelan → Layar). Overrides dms/outputs.kdl.", ""]
    for o in outputs():
        lines.append(f'output "{o["name"]}" {{')
        if not o["enabled"]:
            lines.append("    off")
        else:
            if o["mode"]: lines.append(f'    mode "{o["mode"]}"')
            lines.append(f'    scale {o["scale"]:g}')
            lines.append(f'    transform "{o["transform"]}"')
            lines.append(f'    position x={o["x"]} y={o["y"]}')
            if o["vrr_supported"] and o["vrr"]: lines.append("    variable-refresh-rate")
        lines += ["}", ""]
    old = SAVE.read_text() if SAVE.exists() else None
    SAVE.write_text("\n".join(lines))
    r = subprocess.run(["niri", "validate"], capture_output=True, text=True, timeout=20)
    if r.returncode != 0:
        if old is None: SAVE.unlink()
        else: SAVE.write_text(old)
        raise RuntimeError("niri validate gagal; file dikembalikan")


def main():
    a = sys.argv[1:]
    try:
        if not a or a[0] == "list": print(json.dumps({"ok": True, "outputs": outputs()})); return
        if a[0] == "apply" and len(a) == 3: apply(a[1], json.loads(a[2]))
        elif a[0] == "save": save()
        else: raise RuntimeError("perintah tidak dikenal")
        print(json.dumps({"ok": True}))
    except Exception as e:
        print(json.dumps({"ok": False, "error": str(e)}))


if __name__ == "__main__":
    main()
