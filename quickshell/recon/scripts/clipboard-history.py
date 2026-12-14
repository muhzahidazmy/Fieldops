#!/usr/bin/env python3
"""Private, bounded RAM-only clipboard history. No content is written to disk.

watch owns a private runtime socket and wl-paste watcher; ingest is the watch
callback, list [query] returns previews, copy ID restores one item, clear purges.
All responses are JSON; failures deliberately never echo clipboard content.
"""
import collections
import fcntl
import json
import os
from pathlib import Path
import re
import signal
import socket
import stat
import struct
import subprocess
import sys
import time
import uuid

# RECON copy of the Permen/veil engine: own socket dir (recon-clipboard), same privacy rules.
PROFILE = 'recon'

MAX_BYTES = 16384
MAX_ENTRIES = 40
TTL = 3600
MAX_WIRE = 65536
SECRET = re.compile(r"(?i)(-----BEGIN [A-Z ]*PRIVATE KEY|\b(?:password|passwd|secret|api[_-]?key|access[_-]?token|authorization)\s*[:=]|\bBearer\s+\S+|\b(?:gh[pousr]_|github_pat_|sk-)[A-Za-z0-9_-]{16,}|\beyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+)")


def acceptable(text, hint="data"):
    return (hint == "data" and isinstance(text, str) and bool(text.strip())
            and len(text.encode("utf-8")) <= MAX_BYTES and "\x00" not in text
            and not SECRET.search(text)
            and not re.fullmatch(r"\s*\d{4,8}\s*", text)
            and not re.fullmatch(r"[A-Za-z0-9+/=_-]{32,}", text.strip()))


class History:
    def __init__(self, clock=time.monotonic):
        self.entries = collections.deque(maxlen=MAX_ENTRIES)
        self.clock = clock

    def prune(self):
        now = self.clock()
        self.entries = collections.deque((e for e in self.entries if now - e["at"] < TTL), maxlen=MAX_ENTRIES)

    def add(self, text, hint="data"):
        self.prune()
        if not acceptable(text, hint):
            return False
        self.entries = collections.deque((e for e in self.entries if e["text"] != text), maxlen=MAX_ENTRIES)
        self.entries.appendleft({"id": uuid.uuid4().hex, "text": text, "at": self.clock()})
        return True

    def listing(self, query=""):
        self.prune()
        return [{"kind": "clipboard", "title": " ".join(e["text"].split())[:140],
                 "subtitle": "Riwayat sesi privat · Enter untuk menyalin", "icon": "edit-paste", "id": e["id"]}
                for e in self.entries if query.casefold() in e["text"].casefold()][:8]

    def get(self, entry_id):
        self.prune()
        return next((e["text"] for e in self.entries if e["id"] == entry_id), None)


def runtime_path():
    base = os.environ.get("XDG_RUNTIME_DIR")
    if not base:
        raise RuntimeError("Private runtime directory is unavailable.")
    parent = Path(base)
    info = parent.lstat()
    if not stat.S_ISDIR(info.st_mode) or info.st_uid != os.getuid() or stat.S_IMODE(info.st_mode) & 0o077:
        raise RuntimeError("Runtime directory permissions are unsafe.")
    directory = parent / (PROFILE+"-clipboard")
    directory.mkdir(mode=0o700, exist_ok=True)
    info = directory.lstat()
    if not stat.S_ISDIR(info.st_mode) or info.st_uid != os.getuid() or stat.S_IMODE(info.st_mode) != 0o700:
        raise RuntimeError("Clipboard runtime directory permissions are unsafe.")
    return directory / "history.sock"


def receive(connection):
    data = bytearray()
    while b"\n" not in data:
        block = connection.recv(4096)
        if not block:
            break
        data.extend(block)
        if len(data) > MAX_WIRE:
            raise ValueError("Request too large.")
    return json.loads(data.decode("utf-8"))


def request(payload):
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as connection:
        connection.settimeout(2)
        connection.connect(str(runtime_path()))
        connection.sendall(json.dumps(payload).encode() + b"\n")
        return receive(connection)


def serve():
    os.umask(0o077)
    path = runtime_path()
    lock = os.open(path.with_suffix(".lock"), os.O_CREAT | os.O_RDWR | os.O_NOFOLLOW, 0o600)
    try:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        os.close(lock)
        raise RuntimeError("Clipboard watcher is already running.") from None
    history = History()
    watcher = None
    server = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    try:
        path.unlink(missing_ok=True)
        server.bind(str(path))
        os.chmod(path, 0o600)
        server.listen(8)
        server.settimeout(1)
        watcher = subprocess.Popen(["wl-paste", "--type", "text", "--watch", sys.executable,
                                    str(Path(__file__).absolute()), "ingest"],
                                   stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        def stop(_signum, _frame):
            raise KeyboardInterrupt
        signal.signal(signal.SIGTERM, stop)
        while True:
            if watcher.poll() is not None:
                raise RuntimeError("Clipboard watcher stopped; check the Wayland session.")
            history.prune()
            try:
                connection, _ = server.accept()
            except socket.timeout:
                continue
            with connection:
                connection.settimeout(1)
                try:
                    peer = struct.unpack("3i", connection.getsockopt(socket.SOL_SOCKET, socket.SO_PEERCRED, 12))
                    if peer[1] != os.getuid():
                        continue
                    payload = receive(connection)
                    op = payload.get("op")
                    result = {"ok": True}
                    if op == "ingest":
                        history.add(payload.get("text", ""), payload.get("hint", "data"))
                    elif op == "list":
                        result = {"items": history.listing(str(payload.get("query", ""))[:256]),
                                  "message": "RAM saja · 40 entri · 1 jam · petunjuk sensitif dilewati; bukan brankas sandi"}
                    elif op == "copy":
                        text = history.get(payload.get("id"))
                        if text is None:
                            raise ValueError("Entry expired. Search again.")
                        subprocess.run(["wl-copy", "--type", "text/plain;charset=utf-8"], input=text.encode(),
                                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=2, check=True)
                    elif op == "clear":
                        history.entries.clear()
                    else:
                        raise ValueError("Unknown clipboard action.")
                    connection.sendall(json.dumps(result).encode() + b"\n")
                except Exception:
                    try:
                        connection.sendall(b'{"error":"Aksi clipboard gagal atau entri kedaluwarsa. Coba lagi."}\n')
                    except OSError:
                        pass
    finally:
        if watcher is not None:
            watcher.terminate()
            try:
                watcher.wait(timeout=2)
            except subprocess.TimeoutExpired:
                watcher.kill()
                watcher.wait()
        server.close()
        path.unlink(missing_ok=True)
        os.close(lock)


def main():
    action = sys.argv[1] if len(sys.argv) > 1 else ""
    try:
        if action in ("watch", "--watch"):
            serve()
            return
        if action == "ingest":
            hint = os.environ.get("CLIPBOARD_STATE", "data")
            if hint != "data":
                return
            data = sys.stdin.buffer.read(MAX_BYTES + 1)
            if len(data) > MAX_BYTES:
                return
            text = data.decode("utf-8", errors="strict")
            if acceptable(text, hint):
                request({"op": "ingest", "text": text, "hint": hint})
            return
        if action == "list":
            result = request({"op": "list", "query": sys.argv[2] if len(sys.argv) > 2 else ""})
        elif action == "copy" and len(sys.argv) == 3 and re.fullmatch(r"[a-f0-9]{32}", sys.argv[2]):
            result = request({"op": "copy", "id": sys.argv[2]})
        elif action == "clear":
            result = request({"op": "clear"})
        else:
            raise ValueError("Unknown clipboard action.")
        print(json.dumps(result))
        if result.get("error"):
            sys.exit(1)
    except KeyboardInterrupt:
        pass
    except Exception:
        if action == "ingest":
            return
        print(json.dumps({"items": [], "error": "Riwayat clipboard tidak tersedia. Aktifkan pemantau sesi privat."}))
        sys.exit(1)


if __name__ == "__main__":
    main()