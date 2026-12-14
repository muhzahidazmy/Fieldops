#!/bin/sh
# float.sh on|off: global window mode for niri.
#   on : new windows open floating, and existing tiled windows are floated now.
#   off: new windows tile, and existing floating windows are tiled again.
f="${XDG_CONFIG_HOME:-$HOME/.config}/niri/recon-window-mode.kdl"
case "$1" in
  on)  printf '// Managed by the RECON shell (control center → Floating). Global window mode.\nwindow-rule {\n    open-floating true\n}\n' > "$f"; want=false ;;
  off) printf '// Managed by the RECON shell (control center → Floating). Global window mode: tiling.\n' > "$f"; want=true ;;
  *) echo "usage: float.sh on|off" >&2; exit 2 ;;
esac
# Flip existing windows whose state differs from the new mode.
niri msg -j windows | python3 -c '
import json, sys
want_floating = sys.argv[1] == "false"
for w in json.load(sys.stdin):
    if w.get("is_floating") != want_floating:
        print(w["id"])' "$want" | while read -r id; do
  niri msg action toggle-window-floating --id "$id"
done
