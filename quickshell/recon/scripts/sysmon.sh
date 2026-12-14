#!/bin/sh
# One JSON snapshot for the RECON system monitor. Rates are computed in QML from deltas.
cores=$(awk '/^cpu[0-9]/ {printf "%s[%d,%d]", (n++?",":""), $2+$3+$4+$7+$8, $5+$6}' /proc/stat)
total=$(awk '/^cpu / {printf "[%d,%d]", $2+$3+$4+$7+$8, $5+$6}' /proc/stat)
mem=$(awk '/MemTotal/{t=$2}/MemAvailable/{a=$2}/SwapTotal/{st=$2}/SwapFree/{sf=$2}/^Cached:/{c=$2}
  END{printf "{\"total\":%d,\"used\":%d,\"cached\":%d,\"swapTotal\":%d,\"swapUsed\":%d}", t*1024,(t-a)*1024,c*1024,st*1024,(st-sf)*1024}' /proc/meminfo)
net=$(awk 'NR>2 {sub(/^ +/,""); split($0,a,/[: ]+/); if (a[1] !~ /^(lo|br-|veth|docker|virbr)/) printf "%s{\"if\":\"%s\",\"rx\":%s,\"tx\":%s}", (n++?",":""), a[1], a[2], a[10]}' /proc/net/dev)
defif=$(ip route show default 2>/dev/null | awk '{print $5; exit}')
vpnif=$(sh "$(dirname "$0")/vpn.sh" | cut -d" " -f1)
disk=$(df -B1 --output=used,size / 2>/dev/null | awk 'NR==2{printf "[%s,%s]", $1, $2}')
temp=0
for h in /sys/class/hwmon/hwmon*; do
  case "$(cat "$h/name" 2>/dev/null)" in coretemp|k10temp|zenpower|cpu_thermal|acpitz)
    [ -r "$h/temp1_input" ] && temp=$(( $(cat "$h/temp1_input") / 1000 )) && break ;;
  esac
done
read -r l1 l5 l15 _ < /proc/loadavg
up=$(cut -d. -f1 /proc/uptime)
procs=$(ps -eo pid=,pcpu=,pmem=,comm= --sort=-pcpu 2>/dev/null | head -n 8 |
  awk '{gsub(/["\\]/,"",$4); printf "%s{\"pid\":%d,\"cpu\":%.1f,\"mem\":%.1f,\"name\":\"%s\"}", (n++?",":""), $1, $2, $3, $4}')
memd=$(cat "${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/recon-memd.json" 2>/dev/null); [ -n "$memd" ] || memd=null
printf '{"memd":%s,"host":"%s","total":%s,"cores":[%s],"mem":%s,"net":[%s],"defIf":"%s","vpnIf":"%s","disk":%s,"temp":%d,"load":[%s,%s,%s],"uptime":%d,"procs":[%s]}\n' \
  "$memd" "$(cat /proc/sys/kernel/hostname)" "$total" "$cores" "$mem" "$net" "$defif" "$vpnif" "${disk:-[0,1]}" "$temp" "$l1" "$l5" "$l15" "$up" "$procs"
