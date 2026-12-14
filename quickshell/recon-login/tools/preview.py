#!/usr/bin/env python3
"""No-auth preview of the RECON login screen on the current Wayland session.

  python3 -I tools/preview.py [--theme recon|redacted] [--seconds 8]

Runs a temporary copy with no greetd socket, a temporary HOME/cache and a fake greeter
config, as a click-blocked overlay without keyboard focus. It cannot log anyone in.
"""
import argparse, json, os, shutil, subprocess, tempfile
from pathlib import Path

SRC = Path(__file__).resolve().parents[1]
DIRS = ("Common", "DCommon", "Services", "Widgets", "Modules", "assets", "translations")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--theme", choices=("recon", "redacted"))
    ap.add_argument("--seconds", type=int, default=8)
    a = ap.parse_args()
    if not os.environ.get("WAYLAND_DISPLAY"):
        raise SystemExit("Preview needs a running Wayland session.")

    with tempfile.TemporaryDirectory(prefix="recon-login-preview-") as tmp:
        root = Path(tmp) / "ui"
        root.mkdir()
        for d in DIRS:
            shutil.copytree(SRC / d, root / d, ignore=shutil.ignore_patterns("*.jpg"))
        theme = a.theme or ((SRC / "theme").read_text().strip() if (SRC / "theme").exists() else "recon")
        (root / "theme").write_text(theme + "\n")

        shell = (SRC / "shell.qml").read_text().replace(
            "import QtQuick\n", "import QtQuick\nimport Quickshell.Wayland\n", 1)
        shell = shell.replace("    GreeterSurface {}", '''    PanelWindow {
        screen: Quickshell.screens[0]
        anchors { top:true; bottom:true; left:true; right:true }
        exclusionMode: ExclusionMode.Ignore
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
        WlrLayershell.namespace: "recon-login-preview"
        GreeterContent { anchors.fill:parent; screen:Quickshell.screens[0] }
        // Visual only: no login, power action or dropdown activation.
        MouseArea { anchors.fill:parent }
    }
    Timer { running:true; interval:%d; onTriggered:Qt.quit() }''' % (a.seconds * 1000))
        if "recon-login-preview" not in shell:
            raise SystemExit("shell.qml no longer has a GreeterSurface line to swap; refusing to run.")
        (root / "shell.qml").write_text(shell)

        cache = Path(tmp) / "greeter-cache"
        (cache / ".local/state").mkdir(parents=True)
        (cache / "settings.json").write_text(json.dumps({
            "greeterEnableFprint": False, "greeterEnableU2f": False,
            "greeterRememberLastUser": True, "greeterRememberLastSession": True,
            "greeterWidgetInstances": []}))
        (cache / ".local/state/memory.json").write_text(json.dumps({"lastSuccessfulUser": os.environ.get("USER", "user")}))

        home = Path(tmp) / "home"
        for sub in (".config", ".cache", ".local/state", ".local/share"):
            (home / sub).mkdir(parents=True)
        env = os.environ.copy()
        env.pop("GREETD_SOCK", None)
        env.update({
            "HOME": str(home), "XDG_CONFIG_HOME": str(home / ".config"), "XDG_CACHE_HOME": str(home / ".cache"),
            "XDG_STATE_HOME": str(home / ".local/state"), "XDG_DATA_HOME": str(home / ".local/share"),
            "DMS_GREET_CFG_DIR": str(cache), "DMS_RUN_GREETER": "1",
            "QT_QPA_PLATFORM": "wayland",
            "WAYLAND_DISPLAY": os.path.join(os.environ["XDG_RUNTIME_DIR"], os.environ["WAYLAND_DISPLAY"]),
        })
        return subprocess.run(["qs", "--no-color", "-p", str(root)], env=env,
                              timeout=a.seconds + 6, check=False).returncode


if __name__ == "__main__":
    raise SystemExit(main())
