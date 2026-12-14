#!/bin/sh
# media.sh vol up|down|mute · mic mute · bri up|down; change it, then show the RECON OSD.
# Brightness goes through logind (no root), like the old veil script.
set -u
osd() { qs -c recon ipc call recon osd "$1" "$2" "$3" >/dev/null 2>&1 || true; }
case "${1:-} ${2:-}" in
  "vol up")   wpctl set-volume -l 1.0 @DEFAULT_AUDIO_SINK@ 5%+ ;;
  "vol down") wpctl set-volume @DEFAULT_AUDIO_SINK@ 5%- ;;
  "vol mute") wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle ;;
  "mic mute") wpctl set-mute @DEFAULT_AUDIO_SOURCE@ toggle ;;
  "bri up"|"bri down")
    dev=$(ls /sys/class/backlight | head -n1); [ -n "$dev" ] || exit 0
    max=$(cat "/sys/class/backlight/$dev/max_brightness"); cur=$(cat "/sys/class/backlight/$dev/brightness")
    pct=$(( cur * 100 / max )); [ "$2" = up ] && pct=$(( pct + 5 )) || pct=$(( pct - 5 ))
    [ "$pct" -lt 1 ] && pct=1; [ "$pct" -gt 100 ] && pct=100
    busctl call org.freedesktop.login1 /org/freedesktop/login1/session/auto \
      org.freedesktop.login1.Session SetBrightness ssu backlight "$dev" $(( max * pct / 100 ))
    osd brightness "$pct" false; exit 0 ;;
  *) echo "usage: media.sh vol up|down|mute | mic mute | bri up|down" >&2; exit 2 ;;
esac
dev=@DEFAULT_AUDIO_SINK@; kind=volume; [ "$1" = mic ] && { dev=@DEFAULT_AUDIO_SOURCE@; kind=mic; }
out=$(wpctl get-volume "$dev" 2>/dev/null)
pct=$(printf '%s' "$out" | awk '{printf "%d", $2*100+0.5}')
case "$out" in *MUTED*) muted=true ;; *) muted=false ;; esac
osd "$kind" "${pct:-0}" "$muted"
