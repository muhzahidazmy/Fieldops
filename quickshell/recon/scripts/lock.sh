#!/bin/sh
# Lock the session with the RECON lock screen (one instance at a time).
# Emergency fallback if it ever misbehaves: Mod+Ctrl+Alt+L (MacLock / loginctl).
if pgrep -f "qs -c recon-lock" >/dev/null 2>&1; then exit 0; fi
exec setsid qs -c recon-lock >/dev/null 2>&1
