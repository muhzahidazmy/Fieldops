#!/usr/bin/env bash
# Fieldops: undo install.sh. Stop the services, remove every link it made and put back the files it
# replaced (the oldest backup of each path = how it was before the first install).
#   ./uninstall.sh            undo
#   ./uninstall.sh --dry-run  show what would happen
# Packages installed by install.sh are left alone. Jaga recordings (~/.local/state/recon) are kept.
set -euo pipefail
data="${XDG_DATA_HOME:-$HOME/.local/share}"
cfg="${XDG_CONFIG_HOME:-$HOME/.config}"
manifest="$data/recon/manifest"
dry=0; [[ "${1:-}" == "--dry-run" ]] && dry=1
run() { printf '  $ %s\n' "$*"; ((dry)) || "$@"; }

[[ -f "$manifest" ]] || { echo "no install manifest at $manifest, nothing to undo"; exit 0; }

echo "==> services"
if command -v systemctl >/dev/null; then
  run systemctl --user disable --now recon-shell.service recon-memd.service 2>/dev/null || true
fi

echo "==> links and files"
declare -A first_backup=() links=() created=() edited=()
greeter_line=""
while IFS=$'\t' read -r kind a b; do
  case "$kind" in
    link) links["$a"]=1 ;;
    backup) [[ -n "${first_backup[$a]:-}" ]] || first_backup["$a"]="$b" ;;
    edited) [[ -n "${edited[$a]:-}" ]] || edited["$a"]="$b" ;;
    created) created["$a"]=1 ;;
    greeter) greeter_line="$a	$b" ;;
  esac
done < "$manifest"

for dest in "${!links[@]}"; do
  [[ -L "$dest" ]] && run rm -f "$dest"
done
for f in "${!created[@]}"; do
  [[ -f "$f" ]] && run rm -f "$f"
done
for f in "${!edited[@]}"; do
  [[ -n "${created[$f]:-}" ]] && continue          # we made it: already removed above
  [[ -f "${edited[$f]}" ]] && run cp -a "${edited[$f]}" "$f"
done
for dest in "${!first_backup[@]}"; do
  src="${first_backup[$dest]}"
  [[ -e "$src" || -L "$src" ]] || continue
  [[ -e "$dest" || -L "$dest" ]] && continue          # something new is there already: don't clobber it
  run mkdir -p "$(dirname "$dest")"
  run mv "$src" "$dest"
done

# the local.kdl template, if the user never wrote anything into it
l="$cfg/niri/local.kdl"
[[ -f "$l" && "$(grep -cv '^//' "$l")" == 0 ]] && run rm -f "$l"

# A niri config.kdl that install.sh kept (it already included Fieldops) would now point at missing
# files: comment those includes out so niri still starts.
c="$cfg/niri/config.kdl"
if [[ -f "$c" && ! -L "$c" ]] && grep -qE '^include (optional=true )?"(rice-active|recon-binds)\.kdl"' "$c"; then
  run cp -a "$c" "$c.pre-uninstall"
  ((dry)) || sed -i -E 's/^(include "(rice-active|recon-binds)\.kdl")/\/\/ \1  (Fieldops uninstalled)/' "$c"
  echo "  commented out the RECON includes in $c (copy: $c.pre-uninstall)"
fi

if [[ -n "$greeter_line" ]]; then
  IFS=$'\t' read -r gt_backup gdir <<<"$greeter_line"
  echo "==> login screen (sudo)"
  [[ -f "$gt_backup" ]] && run sudo cp -a "$gt_backup" /etc/greetd/config.toml
  [[ -d "$gdir" ]] && run sudo rm -rf "$gdir"
fi

((dry)) || mv "$manifest" "$manifest.undone-$(date +%Y%m%d-%H%M%S)"
command -v systemctl >/dev/null && { ((dry)) || systemctl --user daemon-reload; }
echo
echo "Fieldops removed. Start your previous bar/shell again (or log out and back in)."
echo "Kept: packages, ~/.cache/recon (theme/target), ~/.local/state/recon (Jaga recordings), backups in $data/recon/backup."
