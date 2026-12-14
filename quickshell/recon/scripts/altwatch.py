#!/usr/bin/env python3
"""Tell the RECON switcher when Alt is released.

Runs only while the Alt+Tab switcher is open. Reads keyboard state from /dev/input (the user is
in the `input` group), looks *only* at the two Alt keys, ignores every other key without keeping
it, and exits on the first Alt release or after 10 s. Prints:
  armed     Alt is currently held; wait for release
  released  Alt is up (immediately, if it was already up = quick tap)
  error     no readable keyboard (the switcher falls back to its countdown)
"""
import fcntl, os, re, select, struct, sys, time

ALT = (56, 100)                       # KEY_LEFTALT, KEY_RIGHTALT
EV_KEY = 1
EVIOCGKEY = (2 << 30) | (96 << 16) | (ord("E") << 8) | 0x18   # _IOR('E', 0x18, 96 bytes)
EVENT = struct.Struct("llHHi")        # struct input_event on 64-bit


def keyboards():
    try:
        text = open("/proc/bus/input/devices").read()
    except OSError:
        return []
    out = []
    for block in text.split("\n\n"):
        if re.search(r"^H: Handlers=.*\bkbd\b", block, re.M) and re.search(r"^B: EV=1[0-9a-f]*3$", block, re.M):
            m = re.search(r"\b(event\d+)\b", block)
            if m: out.append("/dev/input/" + m.group(1))
    return out


def held(fds):
    for fd in fds:
        buf = bytearray(96)
        try:
            fcntl.ioctl(fd, EVIOCGKEY, buf)
        except OSError:
            continue
        if any(buf[c // 8] >> (c % 8) & 1 for c in ALT):
            return True
    return False


def say(word):
    print(word, flush=True)


def main():
    fds = []
    for path in keyboards():
        try: fds.append(os.open(path, os.O_RDONLY | os.O_NONBLOCK))
        except OSError: pass
    if not fds:
        say("error"); return
    if not held(fds):
        say("released"); return
    say("armed")
    deadline = time.monotonic() + 10
    while time.monotonic() < deadline:
        r, _, _ = select.select(fds, [], [], 0.25)
        for fd in r:
            try: data = os.read(fd, EVENT.size * 64)
            except OSError: continue
            for i in range(0, len(data) - EVENT.size + 1, EVENT.size):
                _, _, typ, code, value = EVENT.unpack_from(data, i)
                if typ == EV_KEY and code in ALT and value == 0 and not held(fds):
                    say("released"); return
        if not held(fds):                # missed event safety
            say("released"); return
    say("released")


if __name__ == "__main__":
    try: main()
    except Exception:
        say("error")
