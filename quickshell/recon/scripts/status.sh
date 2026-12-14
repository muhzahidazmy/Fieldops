#!/bin/sh
# Prints one JSON line of engagement + system state for the RECON shell.
d="${XDG_CACHE_HOME:-$HOME/.cache}/recon"
rd() { [ -s "$d/$1" ] && head -n1 "$d/$1" | tr -d '"\\' || printf '%s' "$2"; }
vpn=$(sh "$(dirname "$0")/vpn.sh")
set -- $(awk '/^cpu /{print $2+$3+$4+$6+$7+$8, $5+$6}' /proc/stat)
mem=$(awk '/MemTotal/{t=$2} /MemAvailable/{a=$2} END{printf "%.1f", (t-a)/1048576}' /proc/meminfo)
wifi=$(nmcli -t -e no -f ACTIVE,SIGNAL,SSID device wifi list --rescan no 2>/dev/null | awk -F: '$1=="yes"{sig=$2; ssid=$3; for(i=4;i<=NF;i++) ssid=ssid":"$i; print sig"\t"ssid; exit}' | tr -d '"\\')
wsig=$(printf '%s' "$wifi" | cut -f1); wssid=$(printf '%s' "$wifi" | cut -f2-)
fl=false; grep -qs 'open-floating true' "${XDG_CONFIG_HOME:-$HOME/.config}/niri/recon-window-mode.kdl" && fl=true
printf '{"wifiSsid":"%s","wifiSignal":%s,"floating":%s,"motion":"%s","theme":"%s","op":"%s","target":"%s","vpnIf":"%s","vpnIp":"%s","cpuBusy":%s,"cpuIdle":%s,"mem":%s}\n' \
  "$wssid" "${wsig:-0}" "$fl" "$(rd motion on)" "$(rd theme recon)" "$(rd engagement '')" "$(rd target '')" \
  "${vpn%% *}" "${vpn#* }" "${1:-0}" "${2:-0}" "$mem"
