#!/usr/bin/env bash
# Fieldops installer (a pentester desktop for niri).
#
#   ./install.sh                 install everything (asks for sudo only to install packages)
#   ./install.sh --greeter       also install the RECON login screen (greetd + dms-greeter, sudo)
#   ./install.sh --theme redacted
#   ./install.sh --no-deps       don't install packages, only link/build/enable
#   ./install.sh --replace-niri  replace an existing niri config.kdl that already includes Fieldops
#   ./install.sh --no-start      don't enable/start the user services
#   ./install.sh --dry-run       print what would happen, change nothing
#   ./install.sh -y              don't ask questions
#
# Everything is symlinked from this folder, so `git pull` updates Fieldops in place.
# Every file it replaces is moved to ~/.local/share/recon/backup/<time>/ and listed in a manifest;
# ./uninstall.sh puts it all back.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
cfg="${XDG_CONFIG_HOME:-$HOME/.config}"
data="${XDG_DATA_HOME:-$HOME/.local/share}"
cache="${XDG_CACHE_HOME:-$HOME/.cache}/recon"
state="${XDG_STATE_HOME:-$HOME/.local/state}/recon"
stamp="$(date +%Y%m%d-%H%M%S)"
backup="$data/recon/backup/$stamp"
manifest="$data/recon/manifest"

dry=0 deps=1 greeter=0 replace_niri=0 start=1 yes=0 theme=""
while (($#)); do
  case "$1" in
    --dry-run) dry=1 ;;
    --no-deps) deps=0 ;;
    --greeter) greeter=1 ;;
    --replace-niri) replace_niri=1 ;;
    --no-start) start=0 ;;
    -y|--yes) yes=1 ;;
    --theme) theme="${2:?recon|redacted}"; shift ;;
    -h|--help) sed -n '2,16p' "$0"; exit 0 ;;
    *) echo "unknown option: $1 (see --help)"; exit 2 ;;
  esac
  shift
done

# ---------------------------------------------------------------- output helpers
if [[ -t 1 ]]; then B=$'\e[1m' G=$'\e[32m' Y=$'\e[33m' R=$'\e[31m' D=$'\e[2m' N=$'\e[0m'; else B= G= Y= R= D= N=; fi
step() { printf '\n%s==> %s%s\n' "$B" "$*" "$N"; }
ok()   { printf '  %s✓%s %s\n' "$G" "$N" "$*"; }
warn() { printf '  %s!%s %s\n' "$Y" "$N" "$*"; WARNINGS+=("$*"); }
die()  { printf '%s✗ %s%s\n' "$R" "$*" "$N" >&2; exit 1; }
run()  { printf '  %s$ %s%s\n' "$D" "$*" "$N"; ((dry)) || "$@"; }
ask()  { ((yes)) && return 0; local a; read -r -p "  $1 [Y/n] " a </dev/tty || return 1; [[ -z "$a" || "$a" =~ ^[yYjJ] ]]; }
have() { command -v "$1" >/dev/null 2>&1; }
WARNINGS=()
declare -A MADE=()     # files this run created (appending to them again needs no backup)

[[ $EUID -ne 0 ]] || die "run as your normal user, not root (sudo is asked for when needed)"
[[ -f "$here/quickshell/recon/shell.qml" ]] || die "run from the Fieldops folder (quickshell/recon missing)"

if [[ -z "$theme" ]]; then theme="$(cat "$cache/theme" 2>/dev/null || echo recon)"; fi
[[ "$theme" == recon || "$theme" == redacted ]] || die "--theme must be recon or redacted"

# ---------------------------------------------------------------- backups + manifest
# place SRC DEST: symlink DEST -> SRC; whatever was at DEST before goes to the backup folder.
record() { ((dry)) || { mkdir -p "$(dirname "$manifest")"; printf '%s\n' "$*" >> "$manifest"; }; }
stash() {   # move DEST into the backup tree (keeps its path relative to $HOME)
  local dest="$1" rel
  [[ -e "$dest" || -L "$dest" ]] || return 0
  rel="${dest#"$HOME"/}"; [[ "$rel" == "$dest" ]] && rel="_root${dest}"
  run mkdir -p "$backup/$(dirname "$rel")"
  run mv "$dest" "$backup/$rel"
  record "backup	$dest	$backup/$rel"
}
place() {
  local src="$1" dest="$2"
  if [[ -L "$dest" && "$(readlink "$dest")" == "$src" ]]; then return 0; fi
  run mkdir -p "$(dirname "$dest")"
  # an old link into this rice is just replaced; anything else is backed up first
  if [[ -L "$dest" && "$(readlink -f "$dest" 2>/dev/null)" == "$here"/* ]]; then run rm -f "$dest"; else stash "$dest"; fi
  run ln -sfn "$src" "$dest"
  record "link	$dest"
}
relink() {  # a theme-switch link (rice-active.*): relative target, flipped by the shell later
  local target="$1" dest="$2"
  [[ -L "$dest" ]] || stash "$dest"
  run ln -sfn "$target" "$dest"
  record "link	$dest"
}
append_once() {   # append LINE to FILE (created if missing) unless PATTERN is already there
  local file="$1" pattern="$2" line="$3"
  grep -qsE "$pattern" "$file" && return 0
  if [[ -e "$file" && -z "${MADE[$file]:-}" ]]; then
    local rel="${file#"$HOME"/}"
    run mkdir -p "$backup/$(dirname "$rel")"; run cp -a "$file" "$backup/$rel"
    record "edited	$file	$backup/$rel"
  elif [[ ! -e "$file" ]]; then
    record "created	$file"; MADE[$file]=1
  fi
  run mkdir -p "$(dirname "$file")"
  ((dry)) || printf '\n%s\n' "$line" >> "$file"
  printf '  %s+ %s >> %s%s\n' "$D" "$line" "$file" "$N"
}

# ---------------------------------------------------------------- 1. packages
distro="$(. /etc/os-release 2>/dev/null; echo "${ID:-unknown} ${ID_LIKE:-}")"
# command -> feature, for the report; packages per distro below
declare -A NEED=(
  [niri]="compositor" [qs]="shell (quickshell)" [ghostty]="terminal" [fuzzel]="launcher" [fish]="shell prompt/colours"
  [python3]="scripts & Jaga" [wl-copy]="clipboard" [wpctl]="volume" [nmcli]="network panel"
)
declare -A WANT=(
  [kitty]="second terminal" [starship]="prompt" [fastfetch]="system card" [wlsunset]="night mode" [playerctl]="media keys"
  [bluetoothctl]="bluetooth panel" [pactl]="sound page" [tcpdump]="Jaga packet capture" [pkexec]="Jaga packet capture"
  [cargo]="RAM trimmer build" [ss]="Jaga byte counters" [curl]="threat-intel/rates" [gsettings]="GTK dark mode"
  [gnome-keyring-daemon]="keyring" [xwayland-satellite]="X11 apps" [xdg-open]="open files/links"
)
fedora_pkgs=(niri quickshell ghostty kitty fuzzel fish fastfetch starship wlsunset wl-clipboard playerctl swaylock
             NetworkManager wireplumber pulseaudio-utils bluez tcpdump polkit python3 cargo jetbrains-mono-fonts-all
             gnome-keyring xdg-utils iproute curl xwayland-satellite glib2)
arch_pkgs=(niri quickshell ghostty kitty fuzzel fish fastfetch starship wlsunset wl-clipboard playerctl swaylock
           networkmanager wireplumber libpulse bluez-utils tcpdump polkit python rust ttf-jetbrains-mono
           gnome-keyring xdg-utils iproute2 curl xwayland-satellite glib2)

missing_cmds() { local c; for c in "$@"; do have "$c" || printf '%s ' "$c"; done; }
font_ok() { fc-list 2>/dev/null | grep -qi "JetBrains Mono"; }

step "Packages ($distro)"
miss="$(missing_cmds "${!NEED[@]}" "${!WANT[@]}")"
font_ok || miss+="(JetBrains Mono font) "
[[ -f /etc/pam.d/swaylock ]] || miss+="(/etc/pam.d/swaylock for the lock screen) "
if [[ -z "$miss" ]]; then
  ok "all dependencies present"
elif ((deps == 0)); then
  warn "missing, not installing (--no-deps): $miss"
else
  echo "  missing: $miss"
  case "$distro" in
    *fedora*)
      if ask "install packages with dnf (sudo)?"; then
        # quickshell, ghostty (and dms-greeter) live in the avengemedia/danklinux COPR; starship in atim/starship
        if ! have qs || ! have ghostty; then run sudo dnf -y copr enable avengemedia/danklinux; fi
        if ! have starship; then run sudo dnf -y copr enable atim/starship || warn "starship COPR unavailable; the prompt falls back to fish's default"; fi
        run sudo dnf -y install --skip-unavailable "${fedora_pkgs[@]}" || warn "dnf reported errors (see above)"
      fi ;;
    *arch*)
      if ask "install packages with pacman (sudo)?"; then
        repo=() aur=()
        for p in "${arch_pkgs[@]}"; do if pacman -Si "$p" >/dev/null 2>&1; then repo+=("$p"); else aur+=("$p"); fi; done
        run sudo pacman -S --needed --noconfirm "${repo[@]}"
        if ((${#aur[@]})); then
          if have paru; then run paru -S --needed --noconfirm "${aur[@]}"
          elif have yay; then run yay -S --needed --noconfirm "${aur[@]}"
          else warn "not in the official repos, install from the AUR: ${aur[*]}"; fi
        fi
      fi ;;
    *)
      warn "unsupported distro for automatic install. Install these yourself, then re-run with --no-deps:"
      echo "    niri quickshell ghostty kitty fuzzel fish fastfetch starship wlsunset wl-clipboard playerctl swaylock"
      echo "    NetworkManager wireplumber pactl bluez tcpdump polkit python3 cargo JetBrains-Mono gnome-keyring" ;;
  esac
fi
for c in "${!NEED[@]}"; do have "$c" || ((dry)) || die "required command '$c' (${NEED[$c]}) is still missing"; done
for c in "${!WANT[@]}"; do have "$c" || warn "optional '$c' missing: ${WANT[$c]} won't work"; done
font_ok || warn "JetBrains Mono not installed; the UI falls back to another monospace font"
[[ -f /etc/pam.d/swaylock ]] || warn "/etc/pam.d/swaylock missing. Install swaylock, otherwise the RECON lock screen cannot check your password"

# ---------------------------------------------------------------- 2. build the RAM trimmer
step "recon-memd (RAM trimmer daemon)"
memd="$here/recon-memd/target/release/recon-memd"
if have cargo; then
  if [[ ! -x "$memd" || "$here/recon-memd/src/main.rs" -nt "$memd" ]]; then
    ( cd "$here/recon-memd" && run cargo build --release --locked --offline 2>/dev/null || run cargo build --release --locked ) \
      || warn "recon-memd build failed; the Memory widget works, but automatic trimming doesn't"
  fi
  if [[ -x "$memd" ]]; then ok "built"; fi
else
  warn "cargo missing, skipping recon-memd"
fi

# ---------------------------------------------------------------- 3. niri
step "niri"
run mkdir -p "$cfg/niri"
place "$here/niri/recon.kdl" "$cfg/niri/recon.kdl"
place "$here/niri/redacted.kdl" "$cfg/niri/redacted.kdl"
place "$here/niri/binds.kdl" "$cfg/niri/recon-binds.kdl"
relink "$theme.kdl" "$cfg/niri/rice-active.kdl"
if [[ -f "$cfg/niri/config.kdl" && ! -L "$cfg/niri/config.kdl" ]] && grep -q 'include "rice-active.kdl"' "$cfg/niri/config.kdl" && ((replace_niri == 0)); then
  ok "your config.kdl already includes Fieldops, kept as is (use --replace-niri to switch to the bundled one)"
else
  place "$here/niri/config.kdl" "$cfg/niri/config.kdl"
  [[ -e "$cfg/niri/local.kdl" ]] || { ((dry)) || printf '// Your own niri settings (keyboard layout, monitors, extra binds). Loaded last.\n' > "$cfg/niri/local.kdl"; }
  ok "bundled config.kdl linked; personal tweaks go in ~/.config/niri/local.kdl"
fi
if ((! dry)) && have niri; then
  if niri validate -c "$cfg/niri/config.kdl" >/dev/null 2>&1; then ok "niri validate: config is valid"
  else
    niri validate -c "$cfg/niri/config.kdl" 2>&1 | tail -5
    die "niri rejected the config. Nothing else changed in niri; run ./uninstall.sh to roll back"
  fi
fi

# ---------------------------------------------------------------- 4. terminals, prompt, launcher, fetch
step "Terminals, prompt, launcher, system card"
for t in recon redacted; do
  place "$here/ghostty/$t" "$cfg/ghostty/themes/$t"
  place "$here/ghostty/$t.ghostty" "$cfg/ghostty/$t.ghostty"
  place "$here/kitty/$t.conf" "$cfg/kitty/$t.conf"
  place "$here/starship/$t.toml" "$cfg/starship-$t.toml"
  place "$here/fuzzel/$t.ini" "$cfg/fuzzel/$t.ini"
  place "$here/fastfetch/$t.jsonc" "$cfg/fastfetch/$t.jsonc"
done
relink "$theme.ghostty" "$cfg/ghostty/rice-active.ghostty"
relink "$theme.conf" "$cfg/kitty/rice-active.conf"
gconf="$cfg/ghostty/config"; [[ -f "$cfg/ghostty/config.ghostty" ]] && gconf="$cfg/ghostty/config.ghostty"
append_once "$gconf" '^config-file = .?rice-active.ghostty' 'config-file = rice-active.ghostty'
append_once "$cfg/kitty/kitty.conf" '^include rice-active.conf' 'include rice-active.conf'
place "$here/fish/recon.fish" "$cfg/fish/conf.d/recon.fish"
place "$here/fish/zz-recon-colors.fish" "$cfg/fish/recon-colors.fish"
ok "ghostty, kitty, starship, fuzzel, fastfetch, fish"

# ---------------------------------------------------------------- 5. GTK + Firefox
step "GTK apps & Firefox"
for v in 3 4; do
  d="$cfg/gtk-$v.0"
  for t in recon redacted; do place "$here/gtk/$t-gtk$v.css" "$d/$t-gtk$v.css"; done
  relink "$theme-gtk$v.css" "$d/gtk.css"
done
if have gsettings; then
  run gsettings set org.gnome.desktop.interface color-scheme prefer-dark || true
  run gsettings set org.gnome.desktop.interface gtk-theme Adwaita-dark || true
fi
place "$here/firefox/start/index.html" "$data/recon-start/index.html"
nprof=0
for prof in "$cfg"/mozilla/firefox/*/ "$HOME"/.mozilla/firefox/*/; do
  [[ -f "$prof/prefs.js" ]] || continue
  for f in userChrome userContent; do place "$here/firefox/$theme-$f.css" "${prof}chrome/$f.css"; done
  append_once "${prof}user.js" 'legacyUserProfileCustomizations' 'user_pref("toolkit.legacyUserProfileCustomizations.stylesheets", true);'
  append_once "${prof}user.js" 'recon-start' "user_pref(\"browser.startup.homepage\", \"file://$data/recon-start/index.html\");"
  nprof=$((nprof + 1))
done
((nprof)) && ok "Firefox: $nprof profile(s) themed (takes effect on next start)" || ok "no Firefox profile yet; re-run after starting Firefox once"

# ---------------------------------------------------------------- 6. shell, helpers, services
step "Fieldops shell & services"
place "$here/quickshell/recon" "$cfg/quickshell/recon"
place "$here/quickshell/recon-lock" "$cfg/quickshell/recon-lock"
place "$here/quickshell/recon-login" "$cfg/quickshell/recon-login"
place "$here/bin/target" "$HOME/.local/bin/target"
[[ -x "$memd" ]] && place "$memd" "$HOME/.local/bin/recon-memd"
place "$here/systemd/recon-shell.service" "$cfg/systemd/user/recon-shell.service"
place "$here/systemd/recon-memd.service" "$cfg/systemd/user/recon-memd.service"
run mkdir -p "$cache" "$state" "$HOME/Pictures/Screenshots"
((dry)) || printf '%s\n' "$theme" > "$cache/theme"
case ":$PATH:" in *":$HOME/.local/bin:"*) ;; *) warn "~/.local/bin is not in PATH, so the 'target' command won't be found";; esac
run chmod +x "$here"/bin/* "$here"/quickshell/recon/scripts/*.sh "$here"/quickshell/recon/scripts/*.py
if ((start)) && have systemctl; then
  run systemctl --user daemon-reload
  run systemctl --user enable recon-shell.service
  [[ -x "$memd" ]] && run systemctl --user enable recon-memd.service
  if [[ -n "${NIRI_SOCKET:-}" ]]; then
    # Conflicts= in the unit stops other bars/notification daemons (DMS, waybar-like shells)
    if ask "start the RECON shell now (replaces the bar/notification shell you are running)?"; then
      run systemctl --user restart recon-shell.service
      [[ -x "$memd" ]] && run systemctl --user restart recon-memd.service
    fi
  else
    ok "services enabled; they start with your next niri session"
  fi
fi

# ---------------------------------------------------------------- 7. login screen (optional)
if ((greeter)); then
  step "Login screen (greetd + dms-greeter)"
  if ! have dms-greeter || [[ ! -d /etc/greetd ]]; then
    warn "needs greetd and dms-greeter (Fedora: COPR avengemedia/danklinux; Arch: AUR greetd-dms-greeter-git), skipped"
  elif ask "install the login screen to /var/lib/recon-login and point greetd at it (sudo)?"; then
    gdir=/var/lib/recon-login
    run sudo mkdir -p "$gdir"
    run sudo cp -a --no-preserve=ownership "$here/quickshell/recon-login/." "$gdir/"
    run sudo chmod -R a+rX "$gdir"
    ((dry)) || printf '%s\n' "$theme" | sudo tee "$gdir/theme" >/dev/null
    run sudo chown "$USER" "$gdir/theme"          # the shell rewrites it when you switch theme
    gt=/etc/greetd/config.toml
    run sudo sh -c "[ -e '$gt.pre-recon' ] || cp -a '$gt' '$gt.pre-recon'"
    if grep -q -- '--shell-dir' "$gt"; then
      run sudo sed -i -E "s|--shell-dir [^ \"]+|--shell-dir $gdir|" "$gt"
    else
      run sudo sed -i -E "s|^command *=.*|command = \"$(command -v dms-greeter) --command niri --shell-dir $gdir\"|" "$gt"
    fi
    record "greeter	$gt.pre-recon	$gdir"
    ok "active from the next login. If it ever fails: Ctrl+Alt+F2, log in, sudo cp $gt.pre-recon $gt"
  fi
fi

# ---------------------------------------------------------------- report
step "Fieldops installed (theme: $theme)"
cat <<EOF
  Log in to niri (or press Mod+Shift+E and log back in). Then:
    Mod+Space     launcher            Mod+,        control center
    Mod+Alt+S     settings (Jaga is   Mod+V        clipboard
                  under Setelan → Jaga)
    Mod+Alt+L     lock                Mod+F1       every shortcut
    target 10.10.11.28                set the engagement target shown in bar/prompt
  Your old files: $([[ -d "$backup" ]] && echo "$backup" || echo "nothing was replaced")
  Undo everything:  ./uninstall.sh
EOF
if ((${#WARNINGS[@]})); then
  printf '\n%sWarnings:%s\n' "$Y" "$N"; printf '  - %s\n' "${WARNINGS[@]}"
fi
