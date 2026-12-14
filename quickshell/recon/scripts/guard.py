#!/usr/bin/env python3
"""RECON Jaga: suspicious-process & outbound-connection monitor.

Runs as the desktop user (no root). Every few seconds it reads /proc and /proc/net, applies a set of
host-intrusion heuristics, and prints one JSON line with the current findings, outbound connections,
listening ports and watched persistence files. Commands arrive as JSON lines on stdin.

Visibility: /proc/net/* lists every socket, and stat/cmdline are readable for every process, but fds,
exe and environ only for our own processes. So connection→process mapping and the socket-based rules
cover the user's processes; root-owned sockets are still listed, without an owner.

Depth: `ss` adds bytes sent/received per connection (all sockets, no root). Suspicious own processes are
recorded by scripts/guard_tap.py (ptrace): the bytes they send and receive, the commands they run, the
files they read/write, decoded (TLS SNI, HTTP, DNS/tunnels, base64, secrets, file contents leaving).
For root-owned processes a finding offers a pkexec tcpdump capture of that one remote instead.
Recordings: ~/.local/state/recon/jaga/<time>-<prog>-<pid>/{transcript.txt,events.jsonl,summary.json}.
"""
import glob, hashlib, json, os, re, select, signal, socket, statistics, struct, subprocess, sys, threading, time, urllib.request

INTERVAL = 3.0
UID = os.getuid()
HOME = os.path.expanduser("~")
CFG_DIR = os.path.join(os.environ.get("XDG_CONFIG_HOME") or HOME + "/.config", "recon")
CACHE_DIR = os.path.join(os.environ.get("XDG_CACHE_HOME") or HOME + "/.cache", "recon")
CFG = os.path.join(CFG_DIR, "guard.json")
BASE = os.path.join(CACHE_DIR, "guard-baseline.json")
SELF = os.getpid()

SHELLS = {"sh", "bash", "zsh", "fish", "dash", "ksh", "mksh", "tcsh", "csh", "ash", "busybox"}
INTERP = re.compile(r"^(python[\d.]*|perl[\d.]*|ruby[\d.]*|php[\d.]*|node|lua[\d.]*|nc|ncat|netcat|socat|telnet|openssl|gawk|awk|mawk)$")
NETTOOLS = re.compile(r"^(nc|ncat|netcat|socat|telnet|openssl|cryptcat|pwncat)$")
# processes that should never be spawning a shell
RISKY_PARENTS = re.compile(r"^(firefox|firefox-bin|Web Content|Isolated Web Co|RDD Process|chrome|chromium|brave|evince|okular|zathura|"
                           r"libreoffice|soffice\.bin|thunderbird|vlc|mpv|java|php-fpm|httpd|nginx|apache2|mysqld|postgres|"
                           r"tomcat|gimp|inkscape|eog|loupe|papers|transmission|qbittorrent)$")
SUS_PORTS = {4444: "metasploit", 4445: "metasploit", 1337: "leet", 31337: "elite", 6666: "irc/c2", 6667: "irc/c2",
             9001: "tor", 9050: "tor", 5555: "adb/c2", 7777: "c2", 8888: "c2?", 1234: "c2?", 12345: "netbus", 2222: "alt-ssh"}
CMD_RULES = [
    (re.compile(r"/dev/(tcp|udp)/"), "redirect ke /dev/tcp (reverse shell bash)"),
    (re.compile(r"\b(nc|ncat|netcat)\b.*\s(-e|-c|--exec|--sh-exec)\s"), "netcat dengan -e (eksekusi shell)"),
    (re.compile(r"\bsocat\b.*\b(exec|system):", re.I), "socat exec/system"),
    (re.compile(r"pty\.spawn"), "python pty.spawn (upgrade shell)"),
    (re.compile(r"socket\.socket.*(subprocess|os\.dup2|pty)|os\.dup2.*socket", re.S), "python socket + dup2"),
    (re.compile(r"fsockopen|IO::Socket::INET|TCPSocket\.(new|open)"), "socket one-liner (php/perl/ruby)"),
    (re.compile(r"(curl|wget)\b[^|;]*\|\s*(sudo\s+)?(ba|z|da)?sh\b"), "unduh lalu jalankan (curl | sh)"),
    (re.compile(r"base64\s+(-d|--decode)[^|;]*\|\s*(ba|z|da)?sh\b"), "payload base64 dijalankan"),
    (re.compile(r"\bmkfifo\b.*\b(nc|ncat|sh|bash)\b"), "mkfifo + nc (reverse shell pipe)"),
]
# tools that turn this machine into a bridge: port forwards, reverse SOCKS, tunnels
TUNNEL_RULES = [
    (re.compile(r"^(\S*/)?(auto)?ssh\s(.*\s)?-[a-zA-Z]*R\s*\S"), "ssh remote forward (-R): server luar bisa masuk lewat komputer ini"),
    (re.compile(r"^(\S*/)?(auto)?ssh\s(.*\s)?-[a-zA-Z]*D\s*\S"), "ssh SOCKS proxy (-D)"),
    (re.compile(r"^(\S*/)?(auto)?ssh\s(.*\s)?-[a-zA-Z]*L\s*\S"), "ssh local forward (-L)"),
    (re.compile(r"\bchisel\b.*\b(client|server)\b|\bR:(socks|\d)"), "chisel (tunnel/pivot)"),
    (re.compile(r"\b(ligolo|ligolo-ng)\b|(^|/)agent\b.*-connect\b"), "ligolo agent (pivot)"),
    (re.compile(r"(^|/)(frpc|frps|gost|revsocks|rpivot|reGeorg|neo-regeorg|iox|stowaway|ngrok|bore|sshuttle|iodine|dnscat2?|ptunnel)\b"), "alat tunnel/pivot"),
    (re.compile(r"\bsocat\b.*TCP[46]?-LISTEN.*\bTCP[46]?:", re.I), "socat port forward (relay)"),
    (re.compile(r"\b(nc|ncat)\b.*\s-l.*\|\s*(nc|ncat)\b|\bncat\b.*--(proxy|broker)"), "netcat relay"),
    (re.compile(r"\bproxychains\d?\b"), "proxychains"),
]
_tun_cache = {}
# LD_PRELOAD from these places is normal (firefox sandbox, AppImage hooks, steam overlay, mangohud…)
SAFE_LIB = ("/usr/", "/lib", "/opt/", "/nix/", "/snap/", "/app/", "/tmp/.mount_", "/var/lib/flatpak/")
DEFAULT_ALLOW_PARENTS = ["claude", "quickshell", "qs", "code", "codium", "cursor"]
SECRETISH = re.compile(r"((?:key|token|secret|pass(?:word)?|pwd|auth|bearer)[\w-]*\s*[=:]\s*)(\S+)", re.I)


def rd(path, mode="r"):
    try:
        with open(path, mode) as f:
            return f.read()
    except OSError:
        return None


def jload(path, default):
    try:
        with open(path) as f:
            return json.load(f)
    except (OSError, ValueError):
        return default


def jsave(path, obj):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    tmp = path + ".tmp"
    with open(tmp, "w") as f:
        json.dump(obj, f)
    os.chmod(tmp, 0o600)
    os.replace(tmp, path)


# ---------------------------------------------------------------- sockets
TCP_STATES = {"01": "ESTABLISHED", "02": "SYN_SENT", "03": "SYN_RECV", "04": "FIN_WAIT1", "05": "FIN_WAIT2",
              "06": "TIME_WAIT", "07": "CLOSE", "08": "CLOSE_WAIT", "09": "LAST_ACK", "0A": "LISTEN", "0B": "CLOSING"}


def addr(hexaddr, v6):
    ip, port = hexaddr.split(":")
    raw = bytes.fromhex(ip)
    if v6:
        raw = b"".join(struct.pack("<I", struct.unpack(">I", raw[i:i + 4])[0]) for i in range(0, 16, 4))
        a = socket.inet_ntop(socket.AF_INET6, raw)
        if a.startswith("::ffff:") and "." in a:
            a = a[7:]
    else:
        a = socket.inet_ntop(socket.AF_INET, raw[::-1])
    return a, int(port, 16)


def is_loop(a):
    return a.startswith("127.") or a == "::1" or a in ("0.0.0.0", "::")


def is_lan(a):
    return bool(re.match(r"^(10\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.|169\.254\.|fe80:|fd|fc)", a))


def sockets():
    out = {}
    closed = sockets.closed = []
    for proto in ("tcp", "tcp6", "udp", "udp6"):
        txt = rd("/proc/net/" + proto) or ""
        for line in txt.splitlines()[1:]:
            p = line.split()
            if len(p) < 10:
                continue
            try:
                la, lp = addr(p[1], proto.endswith("6"))
                ra, rp = addr(p[2], proto.endswith("6"))
            except (ValueError, OSError):
                continue
            st = TCP_STATES.get(p[3], p[3]) if proto.startswith("tcp") else ("LISTEN" if p[3] == "07" and rp == 0 else "UDP")
            inode = int(p[9])
            if inode == 0:                             # TIME_WAIT & co: no owner, but proves a connection happened
                if proto.startswith("tcp") and rp:
                    closed.append({"proto": "tcp", "laddr": la, "lport": lp, "raddr": ra, "rport": rp, "state": st, "uid": -1})
                continue
            out[inode] = {"proto": proto.rstrip("6"), "laddr": la, "lport": lp, "raddr": ra, "rport": rp, "state": st, "uid": int(p[7])}
    return out


# ---------------------------------------------------------------- processes
_env_cache = {}
_fd_cache = {}
_argv_cache = {}
_rule_cache = {}     # command line -> matching CMD_RULES label (or "")       # (pid, start) -> (inet inodes, stdio map); long-lived processes are re-read every few scans


def procs(socks, full=True):
    ps = {}
    for d in os.listdir("/proc"):
        if not d.isdigit():
            continue
        pid = int(d)
        st = rd(f"/proc/{pid}/stat")
        if not st:
            continue
        r = st.rfind(")")
        comm = st[st.find("(") + 1:r]
        f = st[r + 2:].split()
        ppid, pgrp, tty, start = int(f[1]), int(f[2]), int(f[4]), f[19]
        if pid == 2 or ppid == 2:
            continue                                   # kernel threads
        ck = (pid, start)
        if full or ck not in _argv_cache:
            raw = rd(f"/proc/{pid}/cmdline", "rb") or b""
            _argv_cache[ck] = [a.decode("utf-8", "replace") for a in raw.split(b"\0") if a]
        argv = _argv_cache[ck]
        try:
            uid = os.stat(f"/proc/{pid}").st_uid
        except OSError:
            continue
        p = {"pid": pid, "ppid": ppid, "pgrp": pgrp, "tty": tty, "comm": comm, "argv": argv, "uid": uid,
             "own": uid == UID, "exe": None, "inet": [], "stdio": {}, "start": start}
        if uid == UID:
            try:
                p["exe"] = os.readlink(f"/proc/{pid}/exe")
            except OSError:
                pass
            key = (pid, start)
            if not full and key in _fd_cache:
                # cheap path: reuse the socket list, but always re-read stdio (reverse shells live there)
                p["inet"] = [i for i in _fd_cache[key][0] if i in socks]
                for fd in ("0", "1", "2"):
                    try:
                        t = os.readlink(f"/proc/{pid}/fd/{fd}")
                    except OSError:
                        continue
                    if t.startswith("socket:[") and int(t[8:-1]) in socks:
                        p["stdio"][fd] = int(t[8:-1])
                        if p["stdio"][fd] not in p["inet"]:
                            p["inet"].append(p["stdio"][fd])
            else:
              try:
                for fd in os.listdir(f"/proc/{pid}/fd"):
                    try:
                        t = os.readlink(f"/proc/{pid}/fd/{fd}")
                    except OSError:
                        continue
                    if t.startswith("socket:["):
                        ino = int(t[8:-1])
                        if ino in socks:
                            p["inet"].append(ino)
                            if fd in ("0", "1", "2"):
                                p["stdio"][fd] = ino
              except OSError:
                pass
              _fd_cache[key] = (p["inet"], p["stdio"])
            if key not in _env_cache:
                env = rd(f"/proc/{pid}/environ", "rb") or b""
                pre = [e[11:].decode("utf-8", "replace") for e in env.split(b"\0") if e.startswith(b"LD_PRELOAD=")]
                _env_cache[key] = pre[0] if pre and pre[0].strip() else ""
            p["preload"] = _env_cache[key]
        ps[pid] = p
    live = {(p["pid"], p["start"]) for p in ps.values()}
    if len(_rule_cache) > 4000:
        _rule_cache.clear()
    for c in (_env_cache, _fd_cache, _argv_cache):
        for k in list(c):
            if k not in live:
                del c[k]
    return ps


def chain(ps, pid, n=8):
    out = []
    while pid in ps and len(out) < n:
        out.append(ps[pid])
        pid = ps[pid]["ppid"]
    return out


def tokens(p):
    """names a process can be allow-listed by: comm, exe basename, path components of argv0"""
    t = {p["comm"]}
    if p["exe"]:
        t.add(os.path.basename(p["exe"].replace(" (deleted)", "")))
    if p["argv"]:
        t.update(x for x in p["argv"][0].split("/") if x)
        if len(p["argv"]) > 1 and "/" in p["argv"][1]:
            t.add(os.path.basename(p["argv"][1]))
    return t


def is_shell(p):
    return p["comm"] in SHELLS


def cmdline(p):
    return " ".join(p["argv"]) or "[" + p["comm"] + "]"


# ---------------------------------------------------------------- persistence
def watch_paths():
    fixed = [".bashrc", ".bash_profile", ".bash_login", ".profile", ".zshrc", ".zprofile", ".zshenv", ".zlogin",
             ".config/fish/config.fish", ".ssh/authorized_keys", ".ssh/authorized_keys2", ".ssh/rc", ".pam_environment",
             ".xprofile", ".xinitrc", ".config/niri/config.kdl"]
    paths = [os.path.join(HOME, x) for x in fixed]
    for g in (".config/fish/conf.d/*", ".config/autostart/*", ".config/systemd/user/*", ".config/systemd/user/*/*",
              ".config/environment.d/*", ".local/share/applications/*.desktop"):
        paths += glob.glob(os.path.join(HOME, g))
    paths.append("/etc/ld.so.preload")
    return sorted({p for p in paths if not os.path.isdir(p) or os.path.islink(p)})


def fingerprint(path):
    if path == "@crontab":
        try:
            r = subprocess.run(["crontab", "-l"], capture_output=True, text=True, timeout=3)
            body = r.stdout if r.returncode == 0 else ""
        except (OSError, subprocess.TimeoutExpired):
            return None
        return {"sig": hashlib.sha256(body.encode()).hexdigest(), "body": body[:65536]}
    try:
        if os.path.islink(path):
            body = "-> " + os.readlink(path)
        else:
            st = os.stat(path)
            if st.st_size > 262144:
                return {"sig": f"{st.st_size}:{st.st_mtime_ns}", "body": None}
            body = rd(path, "rb").decode("utf-8", "replace")
    except (OSError, AttributeError):
        return None
    return {"sig": hashlib.sha256(body.encode()).hexdigest(), "body": body[:65536]}


def redact(line):
    return SECRETISH.sub(lambda m: m.group(1) + "•••", line)


# ---------------------------------------------------------------- threat intel
INTEL = os.path.join(CACHE_DIR, "guard-intel.json")
IOC_FILE = os.path.join(CFG_DIR, "ioc.txt")
FEEDS = [   # name, url, severity on hit, label
    ("c2intel", "https://raw.githubusercontent.com/drb-ra/C2IntelFeeds/master/feeds/IPC2s-30day.csv", "kritis", ""),
    ("feodo", "https://feodotracker.abuse.ch/downloads/ipblocklist.txt", "kritis", "botnet C2 (abuse.ch Feodo Tracker)"),
    ("ipsum", "https://raw.githubusercontent.com/stamparm/ipsum/master/levels/5.txt", "tinggi", "IP berbahaya (ada di 5+ blacklist, IPsum)"),
]
IP_LINE = re.compile(r"^\s*(\d{1,3}(?:\.\d{1,3}){3}|[0-9a-fA-F]*:[0-9a-fA-F:]+)\s*(?:[,;\t ]\s*(.*))?$")


def parse_ips(text, label):
    out = {}
    for line in text.splitlines():
        if not line.strip() or line.lstrip().startswith("#"):
            continue
        m = IP_LINE.match(line)
        if m:
            out[m.group(1)] = (label or (m.group(2) or "").strip() or "IOC")[:80]
    return out


class Intel:
    """Known-bad IP lists, refreshed in a background thread every 12 h, plus a hand-kept IOC file."""
    def __init__(self):
        self.data = jload(INTEL, {})
        self.err = {}
        self.busy = False
        self.ioc = {}
        self._ioc_m = None
        self.ips = {}
        self.rebuild()

    def rebuild(self):
        ips = {}
        for name, _, sev, _ in FEEDS:
            for ip, label in self.data.get("feeds", {}).get(name, {}).get("ips", {}).items():
                ips.setdefault(ip, (sev, label, name))
        for ip, label in self.ioc.items():
            ips[ip] = ("kritis", label, "ioc")
        self.ips = ips

    def load_ioc(self):
        try:
            m = os.stat(IOC_FILE).st_mtime_ns
        except OSError:
            m = None
        if m != self._ioc_m:
            self._ioc_m = m
            self.ioc = parse_ips(rd(IOC_FILE) or "", "") if m else {}
            self.ioc = {ip: (lab if lab != "IOC" else "IOC manual") for ip, lab in self.ioc.items()}
            self.rebuild()

    def refresh(self, force=False):
        if self.busy or (not force and time.time() - self.data.get("updated", 0) < 12 * 3600):
            return
        self.busy = True
        threading.Thread(target=self._fetch, daemon=True).start()

    def _fetch(self):
        feeds, ok = dict(self.data.get("feeds", {})), 0
        for name, url, _, label in FEEDS:
            try:
                req = urllib.request.Request(url, headers={"User-Agent": "recon-jaga/1.0"})
                with urllib.request.urlopen(req, timeout=25) as r:
                    ips = parse_ips(r.read(8_000_000).decode("utf-8", "replace"), label)
                if not ips:
                    raise ValueError("daftar kosong")
                feeds[name] = {"ips": ips, "ok": time.time()}
                self.err.pop(name, None)
                ok += 1
            except Exception as e:                      # keep the old copy of that feed
                self.err[name] = str(e)[:100]
        # all failed (offline): try again in an hour instead of 12
        self.data = {"updated": time.time() - (0 if ok else 11 * 3600), "feeds": feeds}
        try:
            jsave(INTEL, self.data)
        except OSError:
            pass
        self.rebuild()
        self.busy = False

    def summary(self):
        f = self.data.get("feeds", {})
        return {"count": len(self.ips), "updated": self.data.get("updated", 0), "busy": self.busy, "ioc": len(self.ioc),
                "feeds": {n: len(f.get(n, {}).get("ips", {})) for n, _, _, _ in FEEDS}, "err": self.err}


# ---------------------------------------------------------------- program identity
KNOWN = os.path.join(CACHE_DIR, "guard-known.json")
SCRIPT_HOSTS = re.compile(r"^(python[\d.]*|perl[\d.]*|ruby[\d.]*|node|bun|deno|php[\d.]*|lua[\d.]*|bash|sh|zsh|dash|fish|java)$")
SYS_TRUST = ("/app/", "/snap/", "/var/lib/flatpak/", "/usr/lib/flatpak/")
_rpm = {}


# package manager that owns a file: rpm (Fedora/openSUSE), pacman (Arch), dpkg (Debian/Ubuntu)
PKG_QUERY = next(([q for q in cmd] for exe, cmd in (("rpm", ["rpm", "-qf", "--qf", "%{NAME}"]), ("pacman", ["pacman", "-Qoq"]),
                                                   ("dpkg-query", ["dpkg-query", "-S"]))
                  if any(os.access(os.path.join(d, exe), os.X_OK) for d in ("/usr/bin", "/bin"))), None)


def rpm_owner(path):
    """name of the system package that owns `path`, or "" (name kept from the Fedora-only version)"""
    if path not in _rpm:
        _rpm[path] = ""
        if PKG_QUERY:
            try:
                r = subprocess.run(PKG_QUERY + [path], capture_output=True, text=True, timeout=5)
                if r.returncode == 0:
                    _rpm[path] = r.stdout.strip().split(":")[0].split("\n")[0]
            except (OSError, subprocess.TimeoutExpired):
                pass
    return _rpm[path]


def subject(p):
    """what actually runs: the script for interpreters (python x.py → x.py), else the executable.
    Returns (exe, subject, subject_is_a_file)."""
    exe = (p["exe"] or "").replace(" (deleted)", "")
    argv = p["argv"]
    if not exe or not SCRIPT_HOSTS.match(os.path.basename(exe)):
        return exe, exe, True
    i = 1
    while i < len(argv):
        a = argv[i]
        if a in ("-c", "-e", "--eval", "-E", "-p", "--print"):
            return exe, exe + " " + a, False                 # inline code
        if a == "-m" and i + 1 < len(argv):
            return exe, exe + " -m " + argv[i + 1], False
        if a == "-jar" and i + 1 < len(argv):
            a = argv[i + 1]
        elif a.startswith("-"):
            i += 1
            continue
        if not a.startswith("/"):
            try:
                a = os.path.normpath(os.path.join(os.readlink(f"/proc/{p['pid']}/cwd"), a))
            except OSError:
                pass
        return exe, a, True
    return exe, exe, True


def norm_key(path):
    """collapse version / mount-id directories so an app update keeps the same identity"""
    d, b = os.path.split(path)
    d = "/".join("*" if re.search(r"\d+\.\d+|^\.mount_", seg) else seg for seg in d.split("/"))
    return d + "/" + b if d else b


def fstat_key(path):
    try:
        st = os.stat(path)
        return [st.st_size, st.st_mtime_ns]
    except OSError:
        return None


# ---------------------------------------------------------------- bytes per connection (ss, netlink: no root, all sockets)
def norm_ip(a):
    a = a.strip("[]")
    return a[7:] if a.startswith("::ffff:") and "." in a else a


def ss_bytes():
    """(lport, raddr, rport) -> (bytes_sent, bytes_received) for every established TCP connection"""
    try:
        txt = subprocess.run(["ss", "-tinHn", "state", "established"], capture_output=True, text=True, timeout=3).stdout
    except (OSError, subprocess.TimeoutExpired):
        return {}
    out, key = {}, None
    for line in txt.splitlines():
        if not line[:1].isspace():
            f = line.split()
            if len(f) >= 4:
                try:
                    la, lp = f[2].rsplit(":", 1)
                    ra, rp = f[3].rsplit(":", 1)
                    key = (int(lp), norm_ip(ra), int(rp))
                except ValueError:
                    key = None
            continue
        if key:
            m1 = re.search(r"bytes_sent:(\d+)", line)
            m2 = re.search(r"bytes_received:(\d+)", line)
            out[key] = (int(m1.group(1)) if m1 else 0, int(m2.group(1)) if m2 else 0)
            key = None
    return out


def human(n):
    return f"{n} B" if n < 1024 else f"{n / 1024:.1f} KB" if n < 1 << 20 else f"{n / 1048576:.1f} MB"


# ---------------------------------------------------------------- activity recorder (scripts/guard_tap.py)
TAP_DIR = os.path.join(os.environ.get("XDG_STATE_HOME") or HOME + "/.local/state", "recon", "jaga")
TAP = os.path.join(os.path.dirname(os.path.abspath(__file__)), "guard_tap.py")
# findings that start a recording on their own (own processes only); tmpexec/newnet only when "tinggi"
AUTO_TAP = {"revshell", "stdiosock", "pipeshell", "notty", "cmdline", "fileless", "intel", "beacon", "spawn", "preload", "shellnet", "relay", "pivot"}
AUTO_TAP_HIGH = {"tmpexec", "newnet", "binchange", "listen", "scan"}     # not "tunnel": tracing a busy proxy slows it down
NO_TAP = {"qs", "quickshell", "claude", "niri", "systemd", "dbus-broker", "pipewire", "wireplumber"}
MAX_TAPS = 4


class Taps:
    def __init__(self):
        self.live = {}          # dir -> {"proc", "pid", "start", "auto", "mode"}
        self.done = {}          # dir -> last summary of finished recordings (this run)
        self.tried = set()      # (pid, start) already recorded once: never auto-attach again
        self.sums = {}          # dir -> (mtime, summary)

    def start(self, p=None, auto=False, minutes=None, pcap=None):
        os.makedirs(TAP_DIR, mode=0o700, exist_ok=True)
        stamp = time.strftime("%Y%m%d-%H%M%S")
        if pcap:
            ip, port, pid, comm = pcap
            d = os.path.join(TAP_DIR, f"{stamp}-pcap-{ip.replace(':', '_')}-{port}")
            argv = [sys.executable, TAP, "--pcap", "--remote", ip, "--port", str(port), "--pid", str(pid or 0), "--comm", comm or "",
                    "--dir", d, "--minutes", str(minutes or 30)]
            key = None
        else:
            key = (p["pid"], p["start"])
            if key in self.tried or any((t["pid"], t["start"]) == key for t in self.live.values()):
                return None
            self.tried.add(key)
            d = os.path.join(TAP_DIR, f"{stamp}-{re.sub(r'[^\w.-]', '_', p['comm'])}-{p['pid']}")
            argv = [sys.executable, TAP, "--pid", str(p["pid"]), "--dir", d, "--minutes", str(minutes or (20 if auto else 60))]
        try:
            proc = subprocess.Popen(argv, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)
        except OSError:
            return None
        self.live[d] = {"proc": proc, "pid": key[0] if key else 0, "start": key[1] if key else "", "auto": auto, "mode": "pcap" if pcap else "ptrace"}
        return d

    def stop(self, d=None, pid=None):
        for k, t in list(self.live.items()):
            if k == d or (pid and t["pid"] == pid):
                try:
                    t["proc"].terminate()
                except OSError:
                    pass

    def stop_all(self):
        for t in self.live.values():
            try:
                t["proc"].terminate()
            except OSError:
                pass

    def summary(self, d):
        path = os.path.join(d, "summary.json")
        try:
            m = os.stat(path).st_mtime_ns
        except OSError:
            return None
        if d not in self.sums or self.sums[d][0] != m:
            s = jload(path, None)
            if s is None:
                return self.sums.get(d, (0, None))[1]
            self.sums[d] = (m, s)
        return self.sums[d][1]

    def poll(self):
        """-> summaries of live + recently finished recordings"""
        out = []
        for d, t in list(self.live.items()):
            s = self.summary(d) or {"dir": d, "pid": t["pid"], "alive": True, "mode": t["mode"], "alerts": [], "timeline": [],
                                    "remotes": [], "execs": [], "reads": [], "writes": [], "sent": 0, "recv": 0, "started": time.time()}
            s = dict(s, auto=t["auto"], running=t["proc"].poll() is None)
            if not s["running"]:
                del self.live[d]
                s["alive"] = False
                self.done[d] = s
                continue
            out.append(s)
        for d in sorted(self.done, reverse=True)[8:] + [d for d, x in self.done.items() if time.time() - (x.get("updated") or 0) > 1800]:
            self.done.pop(d, None)                         # finished recordings stay as findings for 30 min
        out += [dict(s, running=False) for s in sorted(self.done.values(), key=lambda s: -s.get("started", 0))]
        return out


def ago_txt(sec):
    return f"{round(sec)} dtk" if sec < 90 else f"{round(sec / 60)} mnt"


# ---------------------------------------------------------------- main loop
class Guard:
    def __init__(self):
        self.cfg = jload(CFG, {})
        self.cfg.setdefault("allowParents", DEFAULT_ALLOW_PARENTS)
        self.cfg.setdefault("ignore", [])
        self.base = jload(BASE, {})
        self.base.setdefault("files", {})
        self.first_files = not self.base["files"]
        self.listen0 = None                            # listeners at monitor start
        self.seen = {}                                 # finding id -> first ts
        self.hits = {}                                 # finding id -> consecutive scans
        self.history = []
        self.cron_t = 0
        self.cron_fp = None
        self.fstat = {}
        self.intel = Intel()
        self.known = jload(KNOWN, {})
        if not self.known:                              # first run: learn what's normal for 10 minutes
            self.known = {"programs": {}, "beacons": {}, "learnUntil": time.time() + 600}
            jsave(KNOWN, self.known)
        self.known.setdefault("programs", {})
        self.known.setdefault("beacons", {})
        self.known_dirty = 0
        self.conn_first = {}                            # (lport, raddr, rport) -> first seen
        self.conn_last = {}
        self.events = {}                                # (raddr, rport) -> [connection start times]
        self.remote_owner = {}                          # (raddr, rport) -> program info of last known owner
        self.warm = False
        self.cfg.setdefault("autoTap", True)
        self.taps = Taps()
        self.dests = {}                                 # (pid, start) -> {(raddr, rport): (last seen, state)}
        self.fwd0 = None

    def save_cfg(self):
        jsave(CFG, self.cfg)

    def ignored(self, rule, p):
        keys = tokens(p) if p else set()
        for ig in self.cfg["ignore"]:
            if ig.get("rule") in (rule, "*") and ig.get("match") in keys:
                return True
        return False

    def allowed_by_parent(self, ps, pid):
        allow = set(self.cfg["allowParents"])
        return any(tokens(a) & allow for a in chain(ps, pid, 12)[1:])

    def command(self, c):
        cmd = c.get("cmd")
        if cmd == "ignore" and c.get("rule") and c.get("match"):
            self.cfg["ignore"].append({"rule": c["rule"], "match": c["match"]})
            self.save_cfg()
        elif cmd == "unignore":
            self.cfg["ignore"] = [i for i in self.cfg["ignore"] if not (i.get("rule") == c.get("rule") and i.get("match") == c.get("match"))]
            self.save_cfg()
        elif cmd == "allowParent" and c.get("name"):
            if c["name"] not in self.cfg["allowParents"]:
                self.cfg["allowParents"].append(c["name"])
                self.save_cfg()
        elif cmd == "disallowParent":
            self.cfg["allowParents"] = [x for x in self.cfg["allowParents"] if x != c.get("name")]
            self.save_cfg()
        elif cmd == "accept" and c.get("path"):
            fp = self.cron_fp if c["path"] == "@crontab" else fingerprint(c["path"])
            if fp:
                self.base["files"][c["path"]] = fp
            else:
                self.base["files"].pop(c["path"], None)
            jsave(BASE, self.base)
        elif cmd == "acceptAll":
            for path in list(watch_paths()) + ["@crontab"]:
                fp = self.cron_fp if path == "@crontab" else fingerprint(path)
                if fp:
                    self.base["files"][path] = fp
            jsave(BASE, self.base)
        elif cmd == "trust" and c.get("key"):
            prog = self.known["programs"].setdefault(c["key"], {"first": time.time()})
            prog.update({"path": c.get("path") or prog.get("path", ""), "how": "diizinkan", "last": time.time()})
            prog["stat"] = fstat_key(prog["path"]) if prog["path"] else None
            jsave(KNOWN, self.known)
        elif cmd == "trustBeacon" and c.get("key"):
            self.known["beacons"][c["key"]] = time.time()
            jsave(KNOWN, self.known)
        elif cmd == "learn":
            self.known["learnUntil"] = time.time() + max(0, int(c.get("minutes", 10))) * 60
            jsave(KNOWN, self.known)
        elif cmd == "refreshIntel":
            self.intel.refresh(force=True)
        elif cmd == "rebaseListen":
            self.listen0 = None
        elif cmd == "tap" and c.get("pid"):
            pid = int(c["pid"])
            st = rd(f"/proc/{pid}/stat")
            if st and os.stat(f"/proc/{pid}").st_uid == UID:
                f = st[st.rfind(")") + 2:].split()
                p = {"pid": pid, "start": f[19], "comm": st[st.find("(") + 1:st.rfind(")")]}
                self.taps.tried.discard((pid, f[19]))
                self.taps.start(p, auto=False, minutes=c.get("minutes"))
        elif cmd == "capture" and c.get("remote"):
            self.taps.start(pcap=(c["remote"], int(c.get("port") or 0), int(c.get("pid") or 0), c.get("comm", "")), minutes=c.get("minutes"))
        elif cmd == "untap":
            self.taps.stop(d=c.get("dir"), pid=c.get("pid"))
        elif cmd == "forgetTaps":
            self.taps.done.clear()
        elif cmd == "autoTap":
            self.cfg["autoTap"] = bool(c.get("on"))
            self.save_cfg()

    def program(self, p, now, cache):
        """identity + trust verdict for an own process that talks to the network"""
        key0 = (p["pid"], p["start"])
        if key0 in cache:
            return cache[key0]
        exe, subj, is_file = subject(p)
        info = None
        if exe:
            key = norm_key(subj) if is_file else norm_key(exe) + subj[len(exe):]
            path = subj if is_file else exe
            trusted = is_file and (path.startswith(SYS_TRUST) or bool(rpm_owner(path)))       # rpm/pacman/dpkg
            info = {"key": key, "path": path, "trusted": trusted, "pkg": rpm_owner(path) if trusted and not path.startswith(SYS_TRUST) else "",
                    "inline": not is_file, "state": "trusted" if trusted else "", "comm": p["comm"], "pid": p["pid"]}
            if not trusted:
                rec = self.known["programs"].get(key)
                st = fstat_key(path) if is_file else None
                if rec is None:
                    if now < self.known.get("learnUntil", 0):
                        self.known["programs"][key] = {"path": path, "stat": st, "first": now, "last": now, "how": "belajar"}
                        self.known_dirty = now
                        info["state"] = "known"
                    else:
                        info["state"] = "unknown"
                else:
                    info["state"] = "known"
                    if rec.get("path") != path:            # same app, new version directory
                        rec.update({"path": path, "stat": st})
                        self.known_dirty = now
                    elif st and rec.get("stat") and list(rec["stat"]) != st:
                        if now < self.known.get("learnUntil", 0):
                            rec["stat"] = st
                        else:
                            info["state"] = "changed"
                    if now - rec.get("last", 0) > 300:
                        rec["last"] = now
                        self.known_dirty = now
        cache[key0] = info
        return info

    def files(self, now):
        out, finds = [], []
        if now - self.cron_t > 30:
            self.cron_t = now
            self.cron_fp = fingerprint("@crontab")
        paths = watch_paths()
        known = set(self.base["files"])
        changed_base = False
        for path in paths + ["@crontab"]:
            if path == "@crontab":
                fp = self.cron_fp
            else:
                try:
                    st = os.lstat(path)
                    key = (st.st_size, st.st_mtime_ns, st.st_ino)
                except OSError:
                    key = None
                cached = self.fstat.get(path)
                if cached and cached[0] == key:
                    fp = cached[1]
                else:
                    fp = fingerprint(path) if key else None
                    self.fstat[path] = (key, fp)
            if fp is None:
                continue
            old = self.base["files"].get(path)
            name = "crontab (user)" if path == "@crontab" else path.replace(HOME, "~")
            if old is None:
                if self.first_files:
                    self.base["files"][path] = fp
                    changed_base = True
                    state = "ok"
                else:
                    state = "new"
            else:
                state = "ok" if old["sig"] == fp["sig"] else "changed"
            if path == "/etc/ld.so.preload" and (fp.get("body") or "").strip():
                state = "preload"
            out.append({"path": path, "name": name, "state": state})
            if state in ("new", "changed", "preload"):
                added = []
                if fp.get("body") is not None:
                    before = set((old or {}).get("body", "").splitlines()) if old else set()
                    added = [redact(l)[:160] for l in fp["body"].splitlines() if l.strip() and l not in before][:6]
                sev = "kritis" if state == "preload" or "authorized_keys" in path else "tinggi"
                title = {"new": "File startup baru", "changed": "File startup berubah", "preload": "/etc/ld.so.preload aktif (pola rootkit)"}[state]
                finds.append({"id": "persist:" + path, "sev": sev, "rule": "persist", "title": title, "path": path,
                              "detail": name, "added": added, "confirmed": True})
        for path in known - set(paths) - {"@crontab"}:
            out.append({"path": path, "name": path.replace(HOME, "~"), "state": "missing"})
        if changed_base:
            jsave(BASE, self.base)
        self.first_files = False
        return out, finds

    def scan(self):
        now = time.time()
        t0 = time.perf_counter()
        socks = sockets()
        self.n = getattr(self, "n", 0) + 1
        ps = procs(socks, full=self.n % 3 == 1)
        owner = {}
        for p in ps.values():
            for ino in p["inet"]:
                owner[ino] = p["pid"]
        finds = []

        def add(rule, sev, title, p, why, sock=None, extra=None):
            if p and self.ignored(rule, p):
                return
            if p and p["pid"] == SELF:
                return
            fid = f"{rule}:{p['pid'] if p else '-'}:{p['start'] if p else ''}:{(sock or {}).get('raddr', '')}:{(sock or {}).get('rport', '')}"
            f = {"id": fid, "sev": sev, "rule": rule, "title": title, "why": why}
            if p:
                f.update({"pid": p["pid"], "comm": p["comm"], "exe": p["exe"] or "", "cmd": cmdline(p)[:400], "own": p["own"],
                          "match": p["exe"] or p["comm"],
                          "chain": [{"pid": a["pid"], "comm": a["comm"], "tty": a["tty"] != 0} for a in chain(ps, p["pid"])]})
            if sock:
                f["remote"] = f"{sock['raddr']}:{sock['rport']}" if sock["rport"] else f"{sock['laddr']}:{sock['lport']}"
                f["proto"] = sock["proto"]
                if sock["rport"] in SUS_PORTS:
                    f["portNote"] = SUS_PORTS[sock["rport"]]
            if extra:
                f.update(extra)
            finds.append(f)

        def inet(p, want=None):
            return [socks[i] for i in p["inet"] if i in socks and (want is None or want(socks[i]))]

        def ext(s):
            return s["state"] not in ("LISTEN",) and s["rport"] and not is_loop(s["raddr"])

        for p in ps.values():
            name, argv = p["comm"], p["argv"]
            shellish = is_shell(p) or bool(INTERP.match(name))
            # R1: shell/interpreter whose stdin/stdout/stderr is a network socket
            # (any process whose stdio is a TCP socket: also catches commands an attacker runs through the shell)
            if p["stdio"]:
                s = socks[next(iter(p["stdio"].values()))]
                if shellish:
                    add("revshell", "kritis", "Shell terhubung langsung ke jaringan",
                        p, f"stdin/stdout {name} adalah socket {s['proto']}: pola reverse/bind shell", s)
                elif s["proto"] == "tcp" and s["state"] != "LISTEN":
                    add("stdiosock", "tinggi", "Perintah dijalankan lewat koneksi jaringan",
                        p, f"stdin/stdout {name} adalah socket TCP, biasanya perintah yang diketik lewat reverse shell", s)
            # R2: known reverse-shell one-liners in the command line
            cl = cmdline(p)
            if cl not in _rule_cache:
                _rule_cache[cl] = next((label for rx, label in CMD_RULES if rx.search(cl)), "")
            if _rule_cache[cl] and p["pid"] != SELF and not self.allowed_by_parent(ps, p["pid"]):
                add("cmdline", "tinggi", "Perintah pola reverse shell", p, _rule_cache[cl], (inet(p, ext) or [None])[0])
            # R17: tunnel / port-forward / pivot tooling: this machine used as a bridge
            if cl not in _tun_cache:
                if len(_tun_cache) > 4000:
                    _tun_cache.clear()
                _tun_cache[cl] = next((label for rx, label in TUNNEL_RULES if rx.search(cl)), "")
            if _tun_cache[cl] and p["pid"] != SELF:
                tty = any(a["tty"] != 0 for a in chain(ps, p["pid"], 12))
                add("tunnel", "sedang" if tty else "tinggi", "Komputer dipakai sebagai jembatan: " + _tun_cache[cl].split(" ")[0], p,
                    _tun_cache[cl] + ("; dijalankan dari terminal" if tty else "; berjalan tanpa terminal (bukan Anda yang mengetik?)"),
                    (inet(p, ext) or [None])[0])
            # R3/R4: running from a writable temp dir, or from memory
            exe = p["exe"] or ""
            if exe.startswith(("/memfd:", "memfd:")) or ("(deleted)" in exe and exe.startswith(("/tmp/", "/dev/shm/", "/var/tmp/"))):
                add("fileless", "tinggi", "Program berjalan dari memori", p, "executable tidak ada di disk (" + exe + ")", (inet(p, ext) or [None])[0])
            elif exe.startswith(("/tmp/", "/dev/shm/", "/var/tmp/")) and not exe.startswith("/tmp/.mount_") and "/go-build" not in exe:
                net = inet(p, ext)
                add("tmpexec", "tinggi" if net else "sedang", "Program berjalan dari folder sementara", p,
                    exe + (", dan membuka koneksi keluar" if net else ""), net[0] if net else None)
            # R9: userland process pretending to be a kernel thread
            if argv and re.match(r"^\[[^\]]+\]$", argv[0]) and p["ppid"] != 2:
                add("masq", "tinggi", "Proses menyamar jadi kernel thread", p, f"argv[0] = {argv[0]}, tapi ini proses user (ppid {p['ppid']})")
            # R5: a document viewer / browser / server spawning a shell
            par = ps.get(p["ppid"])
            if shellish and par and RISKY_PARENTS.match(par["comm"]) and not NETTOOLS.match(par["comm"]):
                add("spawn", "tinggi", f"{par['comm']} menjalankan {name}", p,
                    f"{par['comm']} (pid {par['pid']}) tidak seharusnya membuka shell; tanda eksploit dokumen/browser/server")
            # R10: interactive shell with no terminal; worse if a net tool sits in the same pipeline
            if is_shell(p) and p["tty"] == 0 and any(a in ("-i", "--interactive") or re.match(r"^-[a-z]*i[a-z]*$", a) for a in argv[1:3]):
                mates = [q for q in ps.values() if q["pgrp"] == p["pgrp"] and q["pid"] != p["pid"] and NETTOOLS.match(q["comm"])]
                net = [s for q in mates for s in inet(q, ext)]
                if mates:
                    add("pipeshell", "kritis", "Shell interaktif disambung ke " + mates[0]["comm"], p,
                        f"{name} -i tanpa terminal, satu pipeline dengan {mates[0]['comm']} (pid {mates[0]['pid']}): reverse shell via pipe",
                        net[0] if net else None)
                elif not self.allowed_by_parent(ps, p["pid"]):
                    add("notty", "tinggi", "Shell interaktif tanpa terminal", p, f"{name} -i berjalan tanpa TTY, biasa terjadi pada shell hasil eksploit")
            # R11: LD_PRELOAD injection
            pre = [x for x in re.split(r"[\s:]+", p.get("preload") or "") if "/" in x and not x.startswith(SAFE_LIB)]
            if pre:
                add("preload", "kritis" if pre[0].startswith(("/tmp/", "/dev/shm/", "/var/tmp/")) else "tinggi",
                    "Library disisipkan lewat LD_PRELOAD", p, ", ".join(pre)[:200])

        # which established sockets were accepted (inbound) rather than dialled out
        listen_ports = {(s["proto"], s["lport"]) for s in socks.values() if s["state"] == "LISTEN"}
        inbound_ino = {ino for ino, s in socks.items() if s["proto"] == "tcp" and s["state"] == "ESTABLISHED" and s["rport"]
                       and not is_loop(s["raddr"]) and ("tcp", s["lport"]) in listen_ports}
        # R6 / R12: outbound connections
        outbound = []
        progs = {}
        nbytes = ss_bytes()
        user_roots = {1} | {q["pid"] for q in ps.values() if q["own"] and q["comm"] == "systemd"}
        self.intel.load_ioc()
        self.intel.refresh()
        for ino, s in socks.items():
            if s["proto"] != "tcp" or not ext(s) or s["state"] not in ("ESTABLISHED", "SYN_SENT") or ino in inbound_ino:
                continue
            pid = owner.get(ino)
            p = ps.get(pid)
            tx, rx = nbytes.get((s["lport"], s["raddr"], s["rport"]), (0, 0))
            row = {"remote": s["raddr"], "rport": s["rport"], "state": s["state"], "lan": is_lan(s["raddr"]),
                   "pid": pid or 0, "comm": p["comm"] if p else "", "own": s["uid"] == UID, "uid": s["uid"], "flag": "", "tx": tx, "rx": rx}
            if p:
                ch = chain(ps, pid, 12)
                interactive = any(a["tty"] != 0 for a in ch)
                shell_up = [a for a in ch[1:] if is_shell(a)]
                if shell_up and not interactive and not self.allowed_by_parent(ps, pid):
                    sev = "tinggi" if s["rport"] in SUS_PORTS else "sedang"
                    add("shellnet", sev, "Koneksi keluar dari eksekusi shell", p,
                        f"dijalankan oleh {shell_up[0]['comm']} (pid {shell_up[0]['pid']}) tanpa terminal", s)
                    row["flag"] = "shell"
                elif s["rport"] in SUS_PORTS and not interactive:
                    add("susport", "sedang", f"Koneksi ke port {s['rport']} ({SUS_PORTS[s['rport']]})", p,
                        f"port {s['rport']} umum dipakai listener C2/reverse shell", s)
                    row["flag"] = "port"
                row["tty"] = interactive
                prog = self.program(p, now, progs)
                if prog and prog["state"] in ("unknown", "changed"):
                    detached = p["ppid"] in user_roots
                    origin = (rd(f"/proc/{pid}/cgroup") or "").strip().split("/")[-1]
                    risky = prog["path"].startswith(("/tmp/", "/dev/shm/", "/var/tmp/")) or "(deleted)" in (p["exe"] or "")
                    if prog["state"] == "changed":
                        add("binchange", "sedang", "Program yang diizinkan berubah isinya", p,
                            f"{prog['path']}: ukuran/waktu file berbeda sejak diizinkan; wajar setelah update, curigai kalau tidak", s,
                            {"id": "binchange:" + prog["key"], "key": prog["key"], "path": prog["path"]})
                    else:
                        title = ("Kode inline online: " if prog["inline"] else "Program tak dikenal online di latar belakang: " if detached
                                 else "Program baru terhubung ke internet: ") + p["comm"]
                        why = (f"{prog['key']}: " + ("kode dijalankan langsung dari argumen, bukan file" if prog["inline"] else "tidak dimiliki paket sistem dan belum pernah diizinkan")
                               + (f"; berjalan lepas dari induknya (asal {origin})" if detached else ""))
                        add("newnet", "tinggi" if risky or detached or prog["inline"] else "sedang", title, p, why, s,
                            {"id": "newnet:" + prog["key"], "key": prog["key"], "path": prog["path"]})
                    row["flag"] = row["flag"] or "baru"
            hit = self.intel.ips.get(s["raddr"])
            if hit:
                row["flag"] = "c2"
            # R15: big upload from something that is already suspicious (or unknown): exfiltration by volume
            if row["flag"] and tx >= 5 << 20 and tx > 3 * max(rx, 1) and not row["lan"]:
                add("exfil", "kritis" if row["flag"] == "c2" else "tinggi", f"Unggahan besar ke {s['raddr']}", p,
                    f"{human(tx)} dikirim, hanya {human(rx)} diterima, pola exfiltrasi data", s, {"id": f"exfil:{s['raddr']}:{s['rport']}:{pid}"})
            outbound.append(row)
            if p and p["own"]:
                self.dests.setdefault((pid, p["start"]), {})[(s["raddr"], s["rport"])] = (now, s["state"])

        # inbound connections from outside (someone connected *to* this machine)
        inbound = []
        out_by_pid = {}
        for r in outbound:
            if r["pid"]:
                out_by_pid.setdefault(r["pid"], []).append(r)
        for ino in inbound_ino:
            s = socks[ino]
            pid = owner.get(ino)
            p = ps.get(pid)
            tx, rx = nbytes.get((s["lport"], s["raddr"], s["rport"]), (0, 0))
            row = {"remote": s["raddr"], "rport": s["rport"], "lport": s["lport"], "lan": is_lan(s["raddr"]), "pid": pid or 0,
                   "comm": p["comm"] if p else "", "uid": s["uid"], "tx": tx, "rx": rx, "flag": ""}
            if p:
                outs = [o for o in out_by_pid.get(pid, []) if (o["remote"], o["rport"]) != (s["raddr"], s["rport"])]
                prog = self.program(p, now, progs)
                odd = is_shell(p) or bool(NETTOOLS.match(p["comm"])) or (prog and not prog["trusted"])
                # R18: relay: what comes in on one connection goes out on another (port forward / bind pivot)
                if outs and odd:
                    o = outs[0]
                    add("relay", "kritis" if self.intel.ips.get(s["raddr"]) or NETTOOLS.match(p["comm"]) else "tinggi",
                        "Jembatan: koneksi masuk diteruskan keluar", p,
                        f"{s['raddr']} → port {s['lport']} → {p['comm']} → {o['remote']}:{o['rport']}"
                        + (f" (+{len(outs) - 1} tujuan lain)" if len(outs) > 1 else "") + "; komputer ini meneruskan lalu lintas orang lain",
                        s, {"id": f"relay:{pid}:{p['start']}"})
                    row["flag"] = "jembatan"
                    for o in outs:
                        o["flag"] = o["flag"] or "jembatan"
                elif odd and not self.ignored("inbound", p):
                    row["flag"] = "asing"
            if self.intel.ips.get(s["raddr"]):
                row["flag"] = "c2"
                hit = self.intel.ips[s["raddr"]]
                add("intel", hit[0], "Koneksi MASUK dari IP C2 / berbahaya", p, f"{s['raddr']} → port {s['lport']} · {hit[1]} · sumber {hit[2]}",
                    s, {"id": f"intelin:{s['raddr']}:{s['lport']}", "ioc": hit[1]})
            inbound.append(row)
        inbound.sort(key=lambda r: (r["flag"] == "", r["lport"]))

        # R19: pivot / scan: one process fanning out to many internal hosts or ports (last 2 minutes)
        for key in list(self.dests):
            d = {k: v for k, v in self.dests[key].items() if now - v[0] < 120}
            if not d or key[0] not in ps or ps[key[0]]["start"] != key[1]:
                self.dests.pop(key, None)
                continue
            self.dests[key] = d
            p = ps[key[0]]
            lan = {k for k in d if is_lan(k[0])}
            hosts = {k[0] for k in lan}
            per_host = max((sum(1 for k in d if k[0] == h) for h in {k[0] for k in d}), default=0)
            syn = sum(1 for v in d.values() if v[1] == "SYN_SENT")
            inet_long = [o for o in out_by_pid.get(p["pid"], []) if not o["lan"] and o["state"] == "ESTABLISHED"]
            prog = self.program(p, now, progs)
            interactive = any(a["tty"] != 0 for a in chain(ps, p["pid"], 12))
            if prog and prog["trusted"] and interactive:
                continue                                   # nmap & co typed by you in a terminal
            if len(hosts) >= 8 or per_host >= 12 or syn >= 10:
                add("scan", "tinggi" if not interactive else "sedang", "Pemindaian jaringan dari komputer ini", p,
                    f"{len(d)} tujuan dalam 2 menit ({len(hosts)} host LAN, sampai {per_host} port per host, {syn} koneksi menggantung)"
                    + (", lewat jembatan dari " + inet_long[0]["remote"] if inet_long else ""), None, {"id": f"scan:{key[0]}:{key[1]}"})
            elif len(hosts) >= 3 and inet_long and not interactive:
                add("pivot", "tinggi", "Pivot: proses internet menjangkau jaringan internal", p,
                    f"terhubung ke {inet_long[0]['remote']}:{inet_long[0]['rport']} dan sekaligus ke {len(hosts)} host LAN ({', '.join(sorted(hosts)[:4])}): pola tunnel/SOCKS pivot",
                    None, {"id": f"pivot:{key[0]}:{key[1]}"})

        # R20: the kernel was switched to routing mode (this machine forwards packets for others)
        fwd = (rd("/proc/sys/net/ipv4/ip_forward") or "0").strip()
        if self.fwd0 is None:
            self.fwd0 = fwd
        if fwd == "1" and self.fwd0 == "0":
            add("ipfwd", "tinggi", "IP forwarding baru diaktifkan", None,
                "kernel sekarang meneruskan paket untuk host lain (net.ipv4.ip_forward=1). Bisa karena VPN/Docker, atau komputer dijadikan router pivot",
                None, {"id": "ipfwd", "detail": "net.ipv4.ip_forward"})

        # every external TCP connection, live or just closed (TIME_WAIT keeps them visible ~60 s)
        cur = {}
        for ino, s in socks.items():
            if s["proto"] == "tcp" and ext(s) and s["state"] != "LISTEN":
                cur[(s["lport"], s["raddr"], s["rport"])] = (owner.get(ino), s)
        for s in getattr(sockets, "closed", []):
            if ext(s):
                cur.setdefault((s["lport"], s["raddr"], s["rport"]), (None, s))
        for cid, (pid, s) in cur.items():
            r = (cid[1], cid[2])
            p = ps.get(pid) if pid else None
            if p and p["own"]:
                prog = self.program(p, now, progs)
                if prog:
                    self.remote_owner[r] = prog
            if cid not in self.conn_first:
                self.conn_first[cid] = now
                if self.warm:
                    self.events.setdefault(r, []).append(now)
            self.conn_last[cid] = now
            # R13: known C2 / malicious IP
            hit = self.intel.ips.get(cid[1])
            if hit:
                sev, label, src = hit
                own = self.remote_owner.get(r)
                tx, rx = nbytes.get(cid, (0, 0))
                add("intel", sev, "Terhubung ke IP C2 / berbahaya yang dikenal", p,
                    f"{cid[1]} · {label}" + (f" · pemilik {own['comm']}" if own and not p else "") + f" · sumber {src}"
                    + (f" · terkirim {human(tx)}, diterima {human(rx)}" if tx or rx else ""),
                    s, {"id": f"intel:{cid[1]}:{cid[2]}", "ioc": label})
        for cid in [c for c, t in self.conn_last.items() if now - t > 180]:
            self.conn_first.pop(cid, None)
            self.conn_last.pop(cid, None)
        self.warm = True

        # R14: beaconing: new connections to the same place at a steady rhythm
        for r, ts in list(self.events.items()):
            ts = [t for t in ts if now - t < 3 * 3600][-30:]
            if not ts:
                self.events.pop(r, None)
                continue
            self.events[r] = ts
            own = self.remote_owner.get(r)
            if own and own["trusted"]:
                continue
            need, cvmax = (6, 0.25) if own else (8, 0.15)
            if len(ts) < need:
                continue
            gaps = [b - a for a, b in zip(ts, ts[1:])]
            mean = statistics.fmean(gaps)
            cv = statistics.pstdev(gaps) / mean if mean else 9
            if mean < 20 or mean > 3600 or cv > cvmax or now - ts[-1] > mean * 3:
                continue
            bkey = f"{own['key'] if own else '?'}>{r[0]}:{r[1]}"
            if bkey in self.known["beacons"]:
                continue
            p = ps.get(own["pid"]) if own else None
            hit = self.intel.ips.get(r[0])
            add("beacon", "kritis" if hit else "tinggi", "Pola beacon C2: koneksi berulang berirama", p,
                f"{len(ts)} koneksi baru ke {r[0]}:{r[1]} tiap ~{ago_txt(mean)} (variasi {round(cv * 100)}%)"
                + (f" dari {own['comm']}" if own else "; pemilik tidak terlihat (proses root/sudah keluar)")
                + (f" · IP ada di daftar {hit[2]}" if hit else ""),
                {"proto": "tcp", "laddr": "", "lport": 0, "raddr": r[0], "rport": r[1], "state": "", "uid": -1},
                {"id": "beacon:" + bkey, "bkey": bkey})
        if self.known_dirty and now - self.known_dirty > 30:
            jsave(KNOWN, self.known)
            self.known_dirty = 0

        # R7: listening ports opened after the monitor started
        listen = []
        for ino, s in socks.items():
            if s["state"] != "LISTEN":
                continue
            p = ps.get(owner.get(ino))
            listen.append({"proto": s["proto"], "addr": s["laddr"], "port": s["lport"], "pid": p["pid"] if p else 0,
                           "comm": p["comm"] if p else "", "uid": s["uid"], "local": is_loop(s["laddr"]) and s["laddr"] not in ("0.0.0.0", "::")})
        keyset = {(l["proto"], l["addr"], l["port"]) for l in listen}
        if self.listen0 is None:
            self.listen0 = keyset
        for l in listen:
            l["new"] = (l["proto"], l["addr"], l["port"]) not in self.listen0
            if l["new"] and not l["local"] and l["proto"] == "tcp":
                p = ps.get(l["pid"])
                if p is None or not self.ignored("listen", p):
                    sev = "kritis" if p and (is_shell(p) or NETTOOLS.match(p["comm"])) else "sedang"
                    add("listen", sev, f"Port {l['port']} baru terbuka ke jaringan", p,
                        f"{l['proto']} {l['addr']}:{l['port']} · " + (p["comm"] if p else f"pemilik uid {l['uid']}"),
                        {"proto": l["proto"], "laddr": l["addr"], "lport": l["port"], "raddr": "", "rport": 0})
        listen.sort(key=lambda l: (not l["new"], l["local"], l["port"]))

        files, pf = self.files(now)
        finds += pf

        # R16: what recorded processes actually did (scripts/guard_tap.py)
        tap_pids = {}
        taps = self.taps.poll()
        for t in taps:
            if t.get("pid"):
                tap_pids.setdefault(t["pid"], t)
            p = ps.get(t.get("pid")) if t.get("running") else None
            for a in t.get("alerts", []):
                f0 = len(finds)
                add("tap", a["sev"], a["title"], p, a["why"],
                    {"proto": "tcp", "laddr": "", "lport": 0, "raddr": t.get("remote", ""), "rport": t.get("port", 0)} if t.get("mode") == "pcap" else None,
                    {"id": f"tap:{os.path.basename(t['dir'])}:{a['key']}", "tapDir": t["dir"], "confirmed": True})
                if len(finds) > f0 and not p:
                    finds[-1].update({"comm": t.get("comm", ""), "detail": t.get("comm", "")})
        if self.cfg.get("autoTap", True):
            running = sum(1 for t in taps if t.get("running"))
            tapped = set(tap_pids)
            for f in sorted(finds, key=lambda f: f["sev"] != "kritis"):
                if running >= MAX_TAPS:
                    break
                if f["rule"] not in AUTO_TAP and not (f["rule"] in AUTO_TAP_HIGH and f["sev"] != "sedang"):
                    continue
                p = ps.get(f.get("pid"))
                if not p or not p["own"] or p["pid"] == SELF or tokens(p) & NO_TAP or self.hits.get(f["id"], 0) < 1 and f["sev"] != "kritis":
                    continue
                if any(a["pid"] in tapped for a in chain(ps, p["pid"], 12)):
                    continue                                   # an ancestor is already recorded (children are followed)
                if self.taps.start(p, auto=True):
                    running += 1
                    tapped.add(p["pid"])
        for f in finds:
            t = tap_pids.get(f.get("pid"))
            if t:
                f["tap"] = {"dir": t["dir"], "running": t.get("running", False), "sent": t.get("sent", 0), "recv": t.get("recv", 0),
                            "nexec": t.get("nexec", 0), "alerts": len(t.get("alerts", []))}

        # confirm: a finding must survive two scans (transient grep/ps lines don't count)
        ids = {f["id"] for f in finds}
        for f in finds:
            self.hits[f["id"]] = self.hits.get(f["id"], 0) + 1
            self.seen.setdefault(f["id"], now)
            f["since"] = self.seen[f["id"]]
            f.setdefault("confirmed", self.hits[f["id"]] >= 2 or f["sev"] == "kritis")
        for fid in list(self.seen):
            if fid not in ids:
                if self.hits.get(fid, 0) >= 2:
                    self.history.insert(0, {"id": fid, "ended": now, "since": self.seen[fid], "title": self._last.get(fid, {}).get("title", fid),
                                            "comm": self._last.get(fid, {}).get("comm", ""), "sev": self._last.get(fid, {}).get("sev", "")})
                self.seen.pop(fid, None)
                self.hits.pop(fid, None)
        self.history = self.history[:30]
        self._last = {f["id"]: f for f in finds}
        order = {"kritis": 0, "tinggi": 1, "sedang": 2}
        finds.sort(key=lambda f: (order.get(f["sev"], 3), -f["since"]))
        return {"ts": now, "ms": round((time.perf_counter() - t0) * 1000, 1), "procs": len(ps),
                "conns": len(outbound), "findings": [f for f in finds if f["confirmed"]], "outbound": outbound[:80], "inbound": inbound[:40],
                "listening": listen[:60], "files": files, "history": self.history,
                "allowParents": self.cfg["allowParents"], "ignore": self.cfg["ignore"],
                "intel": self.intel.summary(), "learnUntil": self.known.get("learnUntil", 0),
                "known": len(self.known["programs"]), "trustedBeacons": len(self.known["beacons"]),
                "taps": [{k: t.get(k) for k in ("dir", "pid", "comm", "cmd", "mode", "remote", "port", "started", "updated", "running", "auto",
                                                "error", "sent", "recv", "nexec", "alerts", "remotes", "execs", "reads", "writes", "timeline")}
                         for t in taps], "autoTap": self.cfg.get("autoTap", True), "tapDir": TAP_DIR}

    _last = {}


def main():
    g = Guard()
    import atexit
    atexit.register(g.taps.stop_all)
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(0))
    once = "--once" in sys.argv
    buf = ""
    while True:
        out = g.scan()
        sys.stdout.write(json.dumps(out, separators=(",", ":")) + "\n")
        sys.stdout.flush()
        if once:
            return
        deadline = time.time() + INTERVAL
        while (left := deadline - time.time()) > 0:
            r, _, _ = select.select([sys.stdin], [], [], left)
            if not r:
                break
            chunk = os.read(sys.stdin.fileno(), 65536).decode("utf-8", "replace")
            if not chunk:                                  # stdin closed: parent went away
                return
            buf += chunk
            while "\n" in buf:
                line, buf = buf.split("\n", 1)
                try:
                    g.command(json.loads(line))
                except (ValueError, AttributeError):
                    continue
                break
            else:
                continue
            break                                          # a command arrived: rescan now


if __name__ == "__main__":
    main()
