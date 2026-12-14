# Permen login screen

This is an independent copy of the UI embedded in `dms-greeter 2.1.1` (DankMaterialShell, MIT licence: see `LICENSE.dms`), extracted from `/var/cache/dms-greeter/.cache/dms-greeter-shell/c6f7fbbb488a10ab`. It is selected with the supported `--shell-dir ~/.config/quickshell/recon-login` flag in `/etc/greetd/config.toml`.

## Scope

- Same Bento layout and Bengkel palette as the Permen lock screen: steel background, cream clock poster with an orange date sticker, and sticker tiles for sign-in (profile picture + password), session, power and battery status. The Gabarito font is bundled.
- The profile picture comes from `/var/lib/AccountsService/icons/<user>` (set by the installer, or by GNOME/KDE account settings), then from an optional `assets/permen/<user>.jpg` bundled next to this UI; otherwise the user's initial is shown. The greeter never reads home folders.
- Passwords remain masked and untruncated with clipping/native scrolling. Authentication feedback is plain text and wraps within the card; the card scrolls on short screens.
- Existing DMS user/manual-username, session picker, keyboard, external-auth, power menu and login behavior are retained. The production entrypoint, greeter surface, state, memory and authentication/session backend are unchanged. `GreeterContent.qml` differs only in the component used to draw the UI.
- Notification history and private-session media controls are intentionally absent before login. There is no cross-user session-bus connection, private notification archive or lock-screen IPC integration.
- No display-manager restart or logout was performed during installation. The new command is in `/etc/greetd/config.toml`; a running greetd daemon may retain its previously loaded configuration, so the next normal reboot is the reliable activation point.

## Validation

```sh
python3 -B -m unittest discover -s ~/.config/quickshell/recon-login/tests -v
python3 -B ~/.config/quickshell/recon-login/tests/preview_login.py
```

The preview opens for seven seconds on the active Wayland session, does not grab the keyboard, ignores pointer activation, removes `GREETD_SOCK`, and uses temporary HOME, runtime, configuration, cache, memory and D-Bus paths. It cannot authenticate through the real greetd socket. Tests exercise six viewports, 4096-character passwords, long feedback, local avatar loading and session selection. No real password/login is submitted.

The production configuration and bundled assets must be readable by `greeter`; existing traversal permissions are retained without broadening home-directory access. This UI lives under `~/.config`, so that filesystem must be available before login, as it already is for this installation's synced DMS theme. For an encrypted/unavailable home, relocate the entire UI and adjust `--shell-dir` before enabling that configuration.

Because this is a pinned UI copy, package updates do not overwrite it. Rebase and revalidate it after a major DMS Greeter upgrade rather than copying authentication changes manually. `Gabarito-Black.ttf` is a static weight-900 instance of the existing local variable font, bundled so the greeter does not depend on the logged-in user's font cache.

## Rollback

The previous greetd configuration is saved in `/etc/greetd/config.toml.pre-recon`. Restore its contents to `/etc/greetd/config.toml` to return to the installed embedded UI. Do not restart greetd during an active session. If a future login fails, switch to a TTY, log in there, and restore that configuration.