#!/bin/sh
# Print "<iface> <ipv4>" of the active VPN, or nothing.
# Lab tunnels (OpenVPN tun/tap) win over privacy VPNs, since that IP is your LHOST.
ip -4 -o addr show 2>/dev/null | awk '
  { split($4, a, "/"); i = $2; ip = a[1] }
  i ~ /^(tun|tap)[0-9]*$/                                        && !lab  { lab = i " " ip }
  i ~ /^(wg|proton|pvpn|nordlynx|mullvad|ppp|ipsec|vpn)/         && !priv { priv = i " " ip }
  END { if (lab) print lab; else if (priv) print priv }'
