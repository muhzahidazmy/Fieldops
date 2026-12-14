# Fieldops login screen: activate / roll back

The login screen is a re-skinned copy of the DankMaterialShell greeter UI (see README.dms-copy.md),
run by `dms-greeter` under greetd. Needs: `greetd` and `dms-greeter`
(Fedora: COPR `avengemedia/danklinux`; Arch: AUR `greetd-dms-greeter-git`).

## Install (recommended)

    ./install.sh --greeter

This copies the UI to `/var/lib/recon-login` (readable by the `greeter` user, no access to your home
needed), backs up `/etc/greetd/config.toml` to `config.toml.pre-recon`, and points its `--shell-dir`
at the copy. It takes effect at the next greeter start (log out or reboot); do NOT restart greetd from
inside your session. The theme follows the shell: switching recon/redacted rewrites
`/var/lib/recon-login/theme` (owned by you).

## Preview without logging out

    python3 -I ~/.config/quickshell/recon-login/tools/preview.py [--theme redacted]

## Roll back

    sudo cp /etc/greetd/config.toml.pre-recon /etc/greetd/config.toml

(`./uninstall.sh` does this too.) If the login screen ever fails to appear: press Ctrl+Alt+F2, log in
on the text console, run the roll-back command above, then `sudo systemctl restart greetd`.
