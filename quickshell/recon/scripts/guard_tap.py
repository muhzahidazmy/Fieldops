#!/usr/bin/env python3
"""RECON Jaga: perekam aktivitas (tap).

Shows *what* a suspicious process does, not only where it connects:
  - every byte it sends to / receives from the network (the C2's commands and the replies),
  - every program it (or its children) executes, and the files it reads and writes,
decoded into plain findings: TLS server name, HTTP requests, DNS queries (and DNS tunnels),
base64 blobs, private keys / archives / databases leaving the machine, and file contents that
were read and then sent out (exfiltration).

Two backends:
  ptrace (default)  attach to an own process tree (no root; kernel.yama.ptrace_scope must be 0).
                    Sees the data *as the program writes it*: plaintext for reverse shells and
                    plain-HTTP/DNS C2, ciphertext for TLS (then only the SNI, sizes and timing).
  pcap  (--pcap)    `pkexec tcpdump` on one remote ip:port, for processes owned by root/other users.

Usage:  guard_tap.py --pid PID --dir DIR [--minutes N]
        guard_tap.py --pcap --remote IP --port P --dir DIR [--minutes N]
Writes DIR/events.jsonl (full captured data, base64), DIR/transcript.txt (human readable) and
DIR/summary.json (rewritten every second, read by guard.py). Stop with SIGTERM: it detaches
cleanly, the traced program keeps running.
"""
import base64, ctypes, errno, json, math, os, re, signal, socket, struct, subprocess, sys, threading, time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from guard import addr as hexaddr                       # /proc/net hex address parser

HOME = os.path.expanduser("~")
X86_64 = 0xC000003E
DEBUG = bool(os.environ.get("GTAP_DEBUG"))

# ---------------------------------------------------------------- what is sensitive
_H = re.escape(HOME)
SENSITIVE = [(re.compile(p), label) for p, label in [
    (_H + r"/\.ssh/(id_[^/]*|[^/]*\.pem|[^/]*_key)$", "kunci SSH"),
    (_H + r"/\.ssh/(known_hosts|config|authorized_keys)$", "konfigurasi SSH"),
    (_H + r"/\.aws/(credentials|config)$", "kredensial AWS"),
    (_H + r"/\.config/gcloud/", "kredensial Google Cloud"),
    (_H + r"/\.azure/", "kredensial Azure"),
    (_H + r"/\.kube/config$", "kubeconfig"),
    (_H + r"/\.docker/config\.json$", "kredensial Docker"),
    (_H + r"/\.gnupg/", "kunci GPG"),
    (_H + r"/\.password-store/", "password-store"),
    (_H + r"/\.local/share/keyrings/", "keyring GNOME"),
    (_H + r"/\.mozilla/firefox/[^/]+/(logins\.json|key4\.db|cookies\.sqlite|formhistory\.sqlite|places\.sqlite)", "data login/cookie Firefox"),
    (_H + r"/\.config/(google-chrome|chromium|BraveSoftware/Brave-Browser|microsoft-edge|vivaldi)/[^/]+/(Login Data|Cookies|Web Data|Local State)", "data login/cookie browser"),
    (_H + r"/\.config/(google-chrome|chromium|BraveSoftware/Brave-Browser)/Local State$", "kunci enkripsi browser"),
    (_H + r"/\.(bash|zsh|python|mysql|psql|node_repl|sqlite)_history$|" + _H + r"/\.local/share/fish/fish_history$", "riwayat perintah"),
    (_H + r"/\.(netrc|git-credentials|pgpass|my\.cnf)$", "kredensial"),
    (_H + r"/\.config/gh/hosts\.yml$", "token GitHub CLI"),
    (_H + r"/\.(npmrc|pypirc)$|" + _H + r"/\.cargo/credentials", "token registry paket"),
    (_H + r"/\.claude/\.credentials\.json$|" + _H + r"/\.config/(opencode|cline)/.*(auth|cred)", "token agen AI"),
    (_H + r"/\.(electrum|bitcoin|ethereum|monero)/|wallet\.dat$|" + _H + r"/\.config/(Exodus|Electrum|atomic)/", "dompet kripto"),
    (_H + r"/\.config/discord/Local Storage/|" + _H + r"/\.local/share/TelegramDesktop/tdata/", "sesi Discord/Telegram"),
    (r"/\.env(\.[\w-]+)?$", "file .env (rahasia aplikasi)"),
    (r"^/etc/(shadow|gshadow|sudoers)", "file sistem rahasia"),
]]
PERSIST = re.compile(_H + r"/(\.(bash|zsh)rc|\.(bash_)?profile|\.zprofile|\.zshenv|\.config/fish/(config\.fish|conf\.d/)|"
                      r"\.config/autostart/|\.config/systemd/user/|\.config/environment\.d/|\.ssh/(authorized_keys|rc)|"
                      r"\.local/share/applications/|\.xprofile|\.pam_environment)|^/etc/ld\.so\.preload$|^/var/spool/cron")
NOISE_READ = re.compile(r"^(/usr/|/lib|/proc/|/sys/|/dev/|/etc/ld\.so|/etc/(localtime|nsswitch|host\.conf|resolv\.conf|hosts|gai\.conf|"
                        r"locale|ssl/|pki/|crypto-policies/|passwd$|group$))")
EXEC_KIND = [(re.compile(r"^(whoami|id|uname|hostname|hostnamectl|ifconfig|ip|ps|netstat|ss|w|who|last|lsb_release|env|printenv|"
                         r"groups|getent|arp|route|lscpu|lsblk|df|mount|crontab -l|sudo -l)\b"), "pengintaian"),
             (re.compile(r"\b(find\s+/.*-perm|getcap|sudo\s+-l|cat\s+/etc/(passwd|shadow|sudoers))"), "pengintaian / eskalasi"),
             (re.compile(r"^(curl|wget|scp|rsync|sftp|ftp|tftp|nc|ncat|socat)\b"), "transfer jaringan"),
             (re.compile(r"\b(crontab\s+(-e|-)|systemctl\s+--user\s+(enable|start)|authorized_keys|\.bashrc|autostart)"), "persistensi"),
             (re.compile(r"\b(history\s+-c|rm\s+.*_history|shred|unset\s+HISTFILE|HISTFILE=/dev/null)"), "menghapus jejak"),
             (re.compile(r"\b(tar|zip|7z|gzip|base64|xxd|openssl\s+enc)\b"), "mengemas data")]
SECRET_RX = re.compile(rb"(AKIA[0-9A-Z]{16}|gh[pousr]_[A-Za-z0-9]{30,}|xox[abpr]-[A-Za-z0-9-]{10,}|sk-[A-Za-z0-9_-]{20,}|"
                       rb"eyJ[A-Za-z0-9_-]{10,}\.eyJ[A-Za-z0-9_-]{10,}|-----BEGIN [A-Z ]*PRIVATE KEY-----|openssh-key-v1|"
                       rb"(?i:password|passwd|secret|api[_-]?key|token)[\"']?\s*[:=]\s*[\"']?[^\s\"']{6,})")


MASK = re.compile(r"(AKIA[0-9A-Z]{4})[0-9A-Z]{12}|(gh[pousr]_[A-Za-z0-9]{4})[A-Za-z0-9]{26,}|(xox[abpr]-)[A-Za-z0-9-]{10,}|(sk-[A-Za-z0-9]{3})[A-Za-z0-9_-]{17,}|"
                  r"(eyJ[A-Za-z0-9_-]{4})[A-Za-z0-9_.-]{20,}|((?:secret|password|passwd|token|api[_-]?key|access_key)\w*[\"']?\s*[:=]\s*[\"']?)[^\s\"'⏎,]{3,}", re.I)


def mask(text):
    """hide secret values in what the UI and notifications show; transcript.txt / events.jsonl keep the evidence"""
    return MASK.sub(lambda m: next(g for g in m.groups() if g) + "•••", text)


def sensitive(path):
    for rx, label in SENSITIVE:
        if rx.search(path):
            return label
    return ""


def short(path):
    return path.replace(HOME, "~", 1) if path.startswith(HOME) else path


# ---------------------------------------------------------------- payload decoding
def entropy(b):
    if not b:
        return 0.0
    c = [0] * 256
    for x in b:
        c[x] += 1
    n = len(b)
    return -sum(v / n * math.log2(v / n) for v in c if v)


def printable(b, n=400):
    s = b[:n * 2].decode("utf-8", "replace")
    out = []
    for ch in s:
        if ch == "\n":
            out.append("⏎")
        elif ch == "\t":
            out.append(" ")
        elif ch == "\r":
            continue
        elif ch.isprintable() and ch != "�":
            out.append(ch)
        else:
            out.append("·")
        if len(out) >= n:
            break
    return "".join(out)


def text_ratio(b):
    if not b:
        return 0
    sample = b[:4096]
    ok = sum(1 for x in sample if 32 <= x < 127 or x in (9, 10, 13))
    return ok / len(sample)


def tls_sni(b):
    """server name from a TLS ClientHello (first bytes of a TLS connection)"""
    try:
        if len(b) < 48 or b[0] != 0x16 or b[1] != 3 or b[5] != 1:
            return None
        i = 9 + 2 + 32
        i += 1 + b[i]                                   # session id
        i += 2 + struct.unpack(">H", b[i:i + 2])[0]     # cipher suites
        i += 1 + b[i]                                   # compression
        end = i + 2 + struct.unpack(">H", b[i:i + 2])[0]
        i += 2
        while i + 4 <= min(end, len(b)):
            et, el = struct.unpack(">HH", b[i:i + 4])
            if et == 0:
                n = struct.unpack(">H", b[i + 7:i + 9])[0]
                return b[i + 9:i + 9 + n].decode("ascii", "replace")
            i += 4 + el
    except (IndexError, struct.error):
        pass
    return ""


def dns_qname(b, tcp=False):
    try:
        if tcp:
            b = b[2:]
        if len(b) < 17 or b[2] & 0x80 or struct.unpack(">H", b[4:6])[0] != 1:
            return None
        i, labels = 12, []
        while b[i]:
            n = b[i]
            if n > 63:
                return None
            labels.append(b[i + 1:i + 1 + n].decode("ascii"))
            i += 1 + n
        qtype = struct.unpack(">H", b[i + 1:i + 3])[0]
        return ".".join(labels), {1: "A", 28: "AAAA", 16: "TXT", 5: "CNAME", 15: "MX", 10: "NULL", 65: "HTTPS"}.get(qtype, str(qtype))
    except (IndexError, UnicodeDecodeError, struct.error):
        return None


def inner_proto(b, out):
    """recognise the protocol spoken on a connection: (tag, note) or None"""
    try:
        if b.startswith(b"SSH-2.0") or b.startswith(b"SSH-1."):
            return "ssh", "SSH " + b.split(b"\r\n", 1)[0].decode("latin1")[:60]
        if b[:1] == b"\x05" and 3 <= len(b) <= 10 and b[1] == len(b) - 2:
            return "socks", "SOCKS5 salam (proxy)"
        if len(b) >= 10 and b[:3] == b"\x05\x01\x00" and b[3] in (1, 3, 4):
            if b[3] == 1:
                host = socket.inet_ntoa(b[4:8]); port = struct.unpack(">H", b[8:10])[0]
            elif b[3] == 3:
                n = b[4]; host = b[5:5 + n].decode("latin1"); port = struct.unpack(">H", b[5 + n:7 + n])[0]
            else:
                host = "[" + socket.inet_ntop(socket.AF_INET6, b[4:20]) + "]"; port = struct.unpack(">H", b[20:22])[0]
            return "socks", f"SOCKS5 CONNECT → {host}:{port}"
        if len(b) >= 9 and b[:2] == b"\x04\x01":
            return "socks", f"SOCKS4 CONNECT → {socket.inet_ntoa(b[4:8])}:{struct.unpack('>H', b[2:4])[0]}"
        if len(b) >= 8 and b[4:8] in (b"\xffSMB", b"\xfeSMB"):
            return "smb", "SMB (berbagi file Windows / lateral movement)"
        if len(b) >= 11 and b[:2] == b"\x03\x00" and b[5] in (0xE0, 0xD0):
            m = re.search(rb"Cookie: mstshash=([^\r\n]+)", b)
            return "rdp", "RDP" + (" user=" + m.group(1).decode("latin1") if m else "")
        if re.match(rb"\*\d+\r\n\$\d+\r\n", b):
            cmds = []
            for arr in re.findall(rb"\*\d+\r\n((?:\$\d+\r\n[^\r]*\r\n)+)", b[:4096])[:3]:
                cmds.append(" ".join(x.decode("latin1") for x in re.findall(rb"\$\d+\r\n([^\r]*)\r\n", arr)))
            return "redis", "Redis: " + " ; ".join(cmds)[:160]
        if len(b) >= 8 and b[4:8] == b"\x00\x03\x00\x00":
            kv = b[8:].split(b"\x00")
            d = dict(zip(kv[::2], kv[1::2]))
            return "pgsql", "PostgreSQL login user=" + d.get(b"user", b"?").decode("latin1") + " db=" + d.get(b"database", b"?").decode("latin1")
        if out and len(b) > 5 and b[3] == 0 and b[4] == 3 and len(b) == 4 + int.from_bytes(b[:3], "little"):
            return "mysql", "MySQL query: " + b[5:].decode("utf-8", "replace")[:160]
        if len(b) > 5 and b[3] == 0 and b[4] == 10 and b"mysql" in b[:80].lower():
            return "mysql", "MySQL server " + b[5:40].split(b"\x00")[0].decode("latin1")
        if re.match(rb"(USER|PASS|RETR|STOR|LIST) ", b) or b.startswith(b"220 ") and b"FTP" in b[:100]:
            return "ftp", "FTP " + b.split(b"\r\n")[0].decode("latin1")[:80]
        if re.match(rb"POST /wsman", b):
            return "winrm", "WinRM (remote PowerShell)"
    except (IndexError, struct.error, OSError, ValueError):
        pass
    return None


MAGIC = [(b"\x7fELF", "program Linux (ELF)", "exe"), (b"MZ", "program Windows (PE)", "exe"), (b"PK\x03\x04", "arsip ZIP", "arc"),
         (b"\x1f\x8b", "arsip gzip", "arc"), (b"7z\xbc\xaf\x27\x1c", "arsip 7z", "arc"), (b"Rar!", "arsip RAR", "arc"),
         (b"SQLite format 3\x00", "database SQLite (cookie/login browser?)", "db"), (b"#!/", "script", "exe"),
         (b"\x28\xb5\x2f\xfd", "arsip zstd", "arc"), (b"BZh", "arsip bzip2", "arc")]
B64 = re.compile(rb"[A-Za-z0-9+/_-]{48,}={0,2}")


def analyze(b, out, proto, rport):
    """-> (tags, notes) for one chunk of payload. tags drive alerts, notes are shown to the user."""
    tags, notes = set(), []
    if not b:
        return tags, notes
    sni = tls_sni(b) if out else None
    if sni is not None:
        tags.add("tls")
        notes.append(f"TLS ClientHello → {sni or '(tanpa SNI)'}")
        return tags, notes
    if len(b) >= 5 and b[0] in (0x14, 0x15, 0x16, 0x17) and b[1] == 3 and b[2] <= 4:
        tags.add("tls")
        notes.append("TLS terenkripsi; isi tidak terbaca, hanya ukuran & waktu")
        return tags, notes
    if proto == "udp" or rport == 53:
        q = dns_qname(b, tcp=proto == "tcp")
        if q and out:
            name, qt = q
            tags.add("dns")
            longest = max((len(l) for l in name.split(".")), default=0)
            if longest >= 40 or len(name) >= 100 or (qt in ("TXT", "NULL") and longest >= 25):
                tags.add("dnstunnel")
                notes.append(f"DNS {qt} {name[:120]}: label sangat panjang, pola DNS tunneling/exfil")
            else:
                notes.append(f"DNS {qt} {name}")
            return tags, notes
    proto_note = inner_proto(b, out)
    if proto_note:
        tag, note = proto_note
        tags.add(tag)
        notes.append(note)
        if tag in ("socks", "ssh", "rdp", "smb"):
            return tags, notes
    m = re.match(rb"(GET|POST|PUT|PATCH|DELETE|HEAD|OPTIONS|CONNECT) (\S{1,300}) HTTP/1\.[01]\r?\n", b)
    if m:
        host = re.search(rb"\r?\nHost:\s*([^\r\n]+)", b, re.I)
        ua = re.search(rb"\r?\nUser-Agent:\s*([^\r\n]+)", b, re.I)
        tags.add("http")
        notes.append(f"HTTP {m.group(1).decode()} {(host.group(1).decode('latin1') if host else '')}{m.group(2).decode('latin1')[:160]}"
                     + (f" · UA {ua.group(1).decode('latin1')[:60]}" if ua else ""))
        if m.group(1) in (b"POST", b"PUT"):
            tags.add("upload")
    elif b.startswith(b"HTTP/1."):
        tags.add("http")
        notes.append("HTTP " + b.split(b"\r\n", 1)[0].decode("latin1")[:80])
    body = b
    for magic, label, kind in MAGIC:
        if body.startswith(magic) or (len(body) > 200 and magic in body[:4096] and len(magic) >= 4):
            if kind == "exe" and magic == b"#!/" and not body.startswith(magic):
                continue
            tags.add(kind)
            notes.append(label)
            break
    if SECRET_RX.search(b):
        tags.add("secret")
        notes.append("berisi pola rahasia (kunci privat/token/password)")
    if re.search(rb"uid=\d+\(\w+\) gid=\d+", b):
        tags.add("recon"); notes.append("output perintah `id`")
    if re.search(rb"root:[x*!]:0:0:", b):
        tags.add("recon"); notes.append("isi /etc/passwd")
    for blob in B64.findall(b[:65536])[:4]:
        try:
            dec = base64.b64decode(blob + b"=" * (-len(blob) % 4), altchars=b"-_" if (b"-" in blob or b"_" in blob) else None)
        except ValueError:
            continue
        if len(dec) < 24:
            continue
        sub, subn = analyze(dec, out, "tcp", 0)
        tags |= sub - {"tls", "random"}
        if text_ratio(dec) > 0.85:
            tags.add("b64")
            notes.append("base64 → " + printable(dec, 120))
        notes += ["base64 → " + n for n in subn if not n.startswith(("TLS", "data acak"))]
    if len(b) >= 256 and text_ratio(b) < 0.6 and not tags and entropy(b[:65536]) > 7.2:
        tags.add("random")
        notes.append("data acak (terenkripsi/terkompresi oleh program sendiri)")
    return tags, notes


# ---------------------------------------------------------------- session recorder (shared by both backends)
class Session:
    CAP_TOTAL = 64 << 20

    def __init__(self, d, meta):
        self.dir = d
        os.makedirs(d, mode=0o700, exist_ok=True)
        self.ev = open(os.path.join(d, "events.jsonl"), "a", buffering=1)
        self.tx = open(os.path.join(d, "transcript.txt"), "a", buffering=1)
        for f in (self.ev, self.tx):
            os.chmod(f.name, 0o600)
        self.meta = meta
        self.started = time.time()
        self.alive = True
        self.error = ""
        self.captured = 0
        self.sent = self.recv = 0
        self.remotes = {}
        self.execs, self.reads, self.writes, self.timeline = [], {}, [], []
        self.alerts = {}
        self.snips = {}                     # sensitive path -> byte snippets of what was read
        self.last_recv = (0, b"")
        self.saved = 0
        self.recent_in = []                 # (t, remote, bytes) received in the last few seconds
        self.relays = {}                    # (from remote, to remote) -> {"n": bytes, "hits": matches, "how": content|timing}
        self.accepted = set()               # remotes that connected *to* the process
        self.lock = threading.RLock()
        self.pending = None                 # coalesced data event
        self.tx.write(f"== RECON Jaga · rekaman {meta.get('comm', '')} pid {meta.get('pid', '')} · {meta.get('mode')} · "
                      f"mulai {time.strftime('%Y-%m-%d %H:%M:%S')}\n== {meta.get('cmd', '')}\n\n")

    def alert(self, key, sev, title, why):
        why = mask(why)
        if key not in self.alerts:
            self.alerts[key] = {"key": key, "sev": sev, "title": title, "why": why, "t": time.time()}
            self.tx.write(f"!! [{sev.upper()}] {title}: {why}\n")
        elif {"kritis": 0, "tinggi": 1, "sedang": 2}[sev] < {"kritis": 0, "tinggi": 1, "sedang": 2}[self.alerts[key]["sev"]]:
            self.alerts[key].update(sev=sev, title=title, why=why)

    def line(self, t, k, s):
        self.timeline.append({"t": t, "k": k, "s": mask(s[:300])})
        if len(self.timeline) > 200:
            del self.timeline[:50]

    # ---- data on a socket: coalesce byte-by-byte reads (bash reads its stdin one byte at a time)
    def data(self, t, pid, comm, fd, out, proto, remote, local, b, n):
        p = self.pending
        if p and (p["pid"], p["fd"], p["out"]) == (pid, fd, out) and t - p["t1"] < 0.6 and len(p["b"]) < 65536:
            p["b"] += b
            p["n"] += n
            p["t1"] = t
            return
        self.flush()
        self.pending = {"t": t, "t1": t, "pid": pid, "comm": comm, "fd": fd, "out": out, "proto": proto, "remote": remote,
                        "local": local, "b": bytearray(b), "n": n}

    def flush(self):
        p, self.pending = self.pending, None
        if not p:
            return
        b, out, remote = bytes(p["b"]), p["out"], p["remote"]
        rport = int(remote.rsplit(":", 1)[1]) if ":" in remote else 0
        tags, notes = analyze(b, out, p["proto"], rport)
        r = self.remotes.setdefault(remote, {"remote": remote, "proto": p["proto"], "sent": 0, "recv": 0, "first": p["t"], "last": p["t"],
                                             "notes": [], "local": p["local"]})
        r["sent" if out else "recv"] += p["n"]
        r["last"] = p["t1"]
        for n in notes:
            if n not in r["notes"] and len(r["notes"]) < 8 and not n.startswith("TLS terenkripsi"):
                r["notes"].append(n)
        if out:
            self.sent += p["n"]
        else:
            self.recv += p["n"]
            self.last_recv = (p["t1"], b)
        keep = b[:max(0, min(len(b), self.CAP_TOTAL - self.captured))]
        self.captured += len(keep)
        self.ev.write(json.dumps({"t": p["t"], "k": "send" if out else "recv", "pid": p["pid"], "comm": p["comm"], "fd": p["fd"],
                                  "proto": p["proto"], "remote": remote, "n": p["n"], "tags": sorted(tags), "notes": notes,
                                  "data": base64.b64encode(keep).decode()}) + "\n")
        arrow = "→" if out else "←"
        txt = printable(b, 4000)
        self.tx.write(f"[{time.strftime('%H:%M:%S', time.localtime(p['t']))}] {arrow} {remote} {p['proto']} {p['n']} B · {p['comm']}[{p['pid']}]"
                      + ("".join("\n   ~ " + n for n in notes)) + ("\n   " + txt if "tls" not in tags and "random" not in tags else "") + "\n")
        shown = notes[0] if notes and ("tls" in tags or "random" in tags or "dns" in tags) else printable(b, 140)
        self.line(p["t"], "send" if out else "recv", f"{arrow} {remote} · {human(p['n'])} · {shown}")
        if not out:
            self.recent_in.append((p["t1"], remote, b[:16384]))
            self.recent_in = [x for x in self.recent_in if p["t1"] - x[0] < 5][-64:]
        else:
            self.relay_check(p["t"], remote, b, p["n"])
        if not out:
            if tags & {"exe"}:
                self.alert("dl:" + remote, "tinggi", "Mengunduh program/script dari jaringan", f"{remote}: {', '.join(notes)[:160]}")
            if text_ratio(b) > 0.9:                         # shell builtins never show up as exec: read them from the wire
                for ln in b.decode("utf-8", "replace").splitlines()[:20]:
                    kinds = [k for rx, k in EXEC_KIND if rx.search(ln.strip())]
                    if "menghapus jejak" in kinds:
                        self.alert("wipe", "tinggi", "Menghapus jejak", f"`{ln.strip()[:120]}` diterima dari {remote}")
                    if "persistensi" in kinds:
                        self.alert("persistcmd", "kritis", "Perintah persistensi dari remote", f"`{ln.strip()[:120]}` diterima dari {remote}")
            return
        if "dns" in tags and p["local"] and "dnstunnel" not in tags:
            return
        # ---- outbound alerts
        if "secret" in tags:
            self.alert("secret:" + remote, "kritis", "Rahasia dikirim keluar", f"{human(p['n'])} ke {remote}: {', '.join(notes)[:200]}")
        if tags & {"arc", "db"}:
            self.alert("pack:" + remote, "kritis" if "db" in tags else "tinggi", "Arsip/database dikirim keluar", f"{', '.join(notes)[:160]} → {remote}")
        if "dnstunnel" in tags:
            self.alert("dnst:" + remote, "tinggi", "Pola DNS tunneling", notes[0][:200])
        if "recon" in tags:
            self.alert("reconout:" + remote, "tinggi", "Hasil pengintaian dikirim ke remote", f"{', '.join(n for n in notes if 'output' in n or 'passwd' in n)} → {remote}")
        blobs = [b] + [base64.b64decode(x + b"=" * (-len(x) % 4), altchars=b"-_") for x in B64.findall(b[:65536])[:6]
                       if not re.search(rb"[^A-Za-z0-9+/=_-]", x)]
        for path, snips in self.snips.items():
            if any(s in blob for s in snips for blob in blobs):
                self.alert("exfil:" + path, "kritis", "Isi file sensitif dikirim keluar",
                           f"{short(path)} ({self.reads.get(path, {}).get('label', '')}) terdeteksi di data ke {remote}")
        if self.snips and r["sent"] > 256:
            names = ", ".join(short(x) for x in list(self.snips)[:3])
            self.alert("readsend:" + remote, "tinggi", "Membaca file sensitif lalu mengirim data keluar",
                       f"{names} dibaca, lalu {human(r['sent'])} dikirim ke {remote}")

    def relay_check(self, t, dst, b, n):
        """data leaving to `dst` that just arrived from another remote → this process is a bridge"""
        for t0, src, rb in reversed(self.recent_in):
            if src == dst or src == "?" or dst == "?":
                continue
            same = len(b) >= 16 and (b[:48] in rb or rb[:48] in b)
            quick = t - t0 < 0.25 and abs(len(rb) - len(b)) <= max(64, len(b) // 8)    # encrypted tunnel: same size, right away
            if not (same or quick):
                continue
            r = self.relays.setdefault((src, dst), {"from": src, "to": dst, "n": 0, "hits": 0, "how": "isi"})
            r["n"] += n
            r["hits"] += 1
            if not same and r["how"] == "isi" and r["hits"] == 1:
                r["how"] = "waktu & ukuran"
            if same:
                r["how"] = "isi"
            if dst in self.accepted:
                return                                  # replies going back to whoever connected in: counted, not a new alert
            if r["hits"] == 3 or (same and r["hits"] == 1 and len(b) >= 64):
                if src in self.accepted:
                    why = (f"{src} masuk ke sini, dan datanya diteruskan ke {dst} (cocok berdasar {r['how']}). "
                           f"Perintah dieksekusi di {dst}; komputer ini hanya jembatan")
                else:
                    why = (f"data dari {src} diteruskan ke {dst} (cocok berdasar {r['how']}). Pola tunnel/pivot: "
                           f"salah satunya server penyerang, yang lain target yang dijangkau lewat sini")
                pair = "relay:" + ">".join(sorted((src, dst)))
                self.alert(pair, "kritis" if same else "tinggi", "Meneruskan lalu lintas (jembatan/pivot)", why)
                self.line(t, "relay", f"⇄ {src} → {dst}")
            return

    def accept(self, t, remote):
        self.flush()
        self.accepted.add(remote)
        r = self.remotes.setdefault(remote, {"remote": remote, "proto": "tcp", "sent": 0, "recv": 0, "first": t, "last": t, "notes": [],
                                             "local": is_local(remote)})
        if "koneksi MASUK" not in r["notes"]:
            r["notes"].insert(0, "koneksi MASUK")
        self.ev.write(json.dumps({"t": t, "k": "accept", "remote": remote}) + "\n")
        self.tx.write(f"[{time.strftime('%H:%M:%S', time.localtime(t))}] accept ← {remote} (koneksi masuk)\n")
        self.line(t, "accept", f"⇠ terima koneksi dari {remote}")

    def exec_(self, t, pid, ppid, argv, ok):
        cmd = " ".join(argv)[:600]
        bare = " ".join([os.path.basename(argv[0])] + argv[1:]) if argv else ""
        kinds = [k for rx, k in EXEC_KIND if rx.search(bare)]
        rt, rb = self.last_recv
        from_net = bool(rb) and t - rt < 3 and argv and argv[0].split("/")[-1].encode() in rb
        self.flush()
        self.execs.append({"t": t, "pid": pid, "ppid": ppid, "cmd": mask(cmd), "ok": ok, "kind": kinds, "net": from_net})
        self.execs = self.execs[-300:]
        self.ev.write(json.dumps({"t": t, "k": "exec", "pid": pid, "ppid": ppid, "argv": argv, "ok": ok, "kind": kinds, "fromNet": from_net}) + "\n")
        self.tx.write(f"[{time.strftime('%H:%M:%S', time.localtime(t))}] $ {cmd}" + (f"   # {', '.join(kinds)}" if kinds else "")
                      + ("   # perintah datang dari jaringan" if from_net else "") + ("" if ok else "   (gagal)") + "\n")
        self.line(t, "exec", "$ " + cmd)
        if from_net:
            self.alert("netexec", "kritis", "Perintah dari jaringan dijalankan", f"`{cmd[:120]}` dijalankan sesaat setelah diterima dari socket; remote shell aktif")
        if "menghapus jejak" in kinds:
            self.alert("wipe", "tinggi", "Menghapus jejak", cmd[:160])
        if "persistensi" in kinds:
            self.alert("persistexec", "kritis", "Memasang persistensi", cmd[:160])
        if argv and argv[0].startswith(("/tmp/", "/dev/shm/", "/var/tmp/", "/memfd:")):
            self.alert("tmpexec:" + argv[0], "tinggi", "Menjalankan program dari folder sementara", cmd[:160])

    def file_read(self, t, path, n, b, comm=""):
        rec = self.reads.get(path)
        if rec is None:
            label = sensitive(path)
            if label == "riwayat perintah" and comm in ("bash", "zsh", "fish", "sh", "python3", "python", "node"):
                label = ""
            if not label and NOISE_READ.match(path):
                return
            rec = self.reads[path] = {"path": path, "n": 0, "label": label, "t": t}
            if label:
                self.flush()
                self.ev.write(json.dumps({"t": t, "k": "read", "path": path, "label": label}) + "\n")
                self.tx.write(f"[{time.strftime('%H:%M:%S', time.localtime(t))}] r {short(path)}   # {label}\n")
                self.line(t, "read", f"baca {short(path)} · {label}")
                self.alert("read:" + path, "tinggi", "Membaca file sensitif", f"{short(path)}: {label}")
            if len(self.reads) > 400:
                for k in [k for k, v in self.reads.items() if not v["label"]][:100]:
                    del self.reads[k]
        rec["n"] += n
        if rec["label"] and b:
            sn = self.snips.setdefault(path, [])
            for i in range(0, min(len(b), 8192) - 24, 512):
                w = b[i:i + 24]
                if len(set(w)) > 6 and len(sn) < 64:
                    sn.append(bytes(w))

    def file_write(self, t, path, how="tulis"):
        if any(w["path"] == path for w in self.writes) or NOISE_READ.match(path) and not path.startswith("/etc/ld.so.preload"):
            return
        self.flush()
        self.writes.append({"t": t, "path": path, "how": how})
        self.writes = self.writes[-200:]
        self.ev.write(json.dumps({"t": t, "k": "write", "path": path, "how": how}) + "\n")
        self.tx.write(f"[{time.strftime('%H:%M:%S', time.localtime(t))}] w {short(path)} ({how})\n")
        self.line(t, "write", f"{how} {short(path)}")
        if PERSIST.search(path):
            self.alert("persist:" + path, "kritis", "Menulis file startup (persistensi)", short(path))
        elif path.startswith(("/tmp/", "/dev/shm/", "/var/tmp/")) and how == "memfd":
            self.alert("memfd", "sedang", "Membuat file di memori (memfd)", path)

    def connect(self, t, remote, proto):
        self.flush()
        r = self.remotes.setdefault(remote, {"remote": remote, "proto": proto, "sent": 0, "recv": 0, "first": t, "last": t, "notes": [],
                                             "local": is_local(remote)})
        r["last"] = t
        self.ev.write(json.dumps({"t": t, "k": "connect", "remote": remote, "proto": proto}) + "\n")
        self.tx.write(f"[{time.strftime('%H:%M:%S', time.localtime(t))}] connect {proto} {remote}\n")
        self.line(t, "connect", f"sambung {remote}")

    def summary(self, force=False):
      with self.lock:
          now = time.time()
          if not force and now - self.saved < 1.0:
              return
          if self.pending and now - self.pending["t1"] > 0.6:
              self.flush()
          self.saved = now
          s = dict(self.meta)
          s.update({"dir": self.dir, "started": self.started, "updated": now, "alive": self.alive, "error": self.error,
                    "sent": self.sent, "recv": self.recv,
                    "remotes": sorted(self.remotes.values(), key=lambda r: -(r["sent"] + r["recv"]))[:20],
                    "execs": self.execs[-40:], "nexec": len(self.execs),
                    "reads": sorted([r for r in self.reads.values() if r["label"]], key=lambda r: r["t"])[:30]
                             + sorted([r for r in self.reads.values() if not r["label"]], key=lambda r: -r["n"])[:10],
                    "writes": self.writes[-30:], "timeline": self.timeline[-60:],
                  "relays": sorted(self.relays.values(), key=lambda r: -r["n"])[:10],
                    "alerts": sorted(self.alerts.values(), key=lambda a: ({"kritis": 0, "tinggi": 1}.get(a["sev"], 2), a["t"]))})
          tmp = os.path.join(self.dir, "summary.json.tmp")
          with open(os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "w") as f:
              json.dump(s, f)
          os.replace(tmp, os.path.join(self.dir, "summary.json"))

    def close(self, err=""):
        self.flush()
        self.alive = False
        if err:
            self.error = err
        self.tx.write(f"\n== selesai {time.strftime('%Y-%m-%d %H:%M:%S')} · terkirim {human(self.sent)} · diterima {human(self.recv)}"
                      + (f" · {err}" if err else "") + "\n")
        self.summary(force=True)


def human(n):
    return f"{n} B" if n < 1024 else f"{n / 1024:.1f} KB" if n < 1 << 20 else f"{n / 1048576:.1f} MB"


def is_local(remote):
    ip = remote.rsplit(":", 1)[0].strip("[]")
    return ip.startswith("127.") or ip in ("::1", "0.0.0.0", "::")


# ---------------------------------------------------------------- ptrace backend
libc = ctypes.CDLL(None, use_errno=True)
libc.ptrace.restype = ctypes.c_long
libc.ptrace.argtypes = [ctypes.c_long, ctypes.c_long, ctypes.c_void_p, ctypes.c_void_p]
PTRACE_SYSCALL, PTRACE_DETACH = 24, 17
PTRACE_SETOPTIONS, PTRACE_GETEVENTMSG, PTRACE_SEIZE, PTRACE_INTERRUPT, PTRACE_LISTEN = 0x4200, 0x4201, 0x4206, 0x4207, 0x4208
PTRACE_GET_SYSCALL_INFO = 0x420E
OPTS = 0x1 | 0x2 | 0x4 | 0x8 | 0x10                 # TRACESYSGOOD | FORK | VFORK | CLONE | EXEC
WALL = 0x40000000
STOPSIGS = {signal.SIGSTOP, signal.SIGTSTP, signal.SIGTTIN, signal.SIGTTOU}

NR = {0: "read", 1: "write", 2: "open", 3: "close", 17: "pread64", 19: "readv", 20: "writev", 33: "dup2", 40: "sendfile",
      42: "connect", 43: "accept", 288: "accept4", 44: "sendto", 45: "recvfrom", 46: "sendmsg", 47: "recvmsg", 59: "execve", 82: "rename", 101: "ptrace",
      257: "openat", 264: "renameat", 292: "dup3", 299: "recvmmsg", 307: "sendmmsg", 316: "renameat2", 319: "memfd_create",
      322: "execveat", 437: "openat2"}
SEND = {"write", "writev", "sendto", "sendmsg", "sendmmsg"}
RECV = {"read", "readv", "recvfrom", "recvmsg", "recvmmsg", "pread64"}


def ptrace(req, tid, addr=0, data=0):
    r = libc.ptrace(req, tid, ctypes.c_void_p(addr), ctypes.c_void_p(data))
    if r == -1:
        e = ctypes.get_errno()
        raise OSError(e, os.strerror(e))
    return r


def sockaddr(b):
    if len(b) < 8:
        return None
    fam = struct.unpack("<H", b[:2])[0]
    port = struct.unpack(">H", b[2:4])[0]
    if fam == socket.AF_INET:
        return f"{socket.inet_ntoa(b[4:8])}:{port}", fam
    if fam == socket.AF_INET6 and len(b) >= 24:
        a = socket.inet_ntop(socket.AF_INET6, b[8:24])
        if a.startswith("::ffff:") and "." in a:
            return f"{a[7:]}:{port}", fam
        return f"[{a}]:{port}", fam
    return None


class Stop(Exception):
    pass


class Ptrace:
    def __init__(self, pid, sess, deadline):
        self.root, self.s, self.deadline = pid, sess, deadline
        self.tids = {}                  # tid -> tgid
        self.entry = {}                 # tid -> (name, args)
        self.mem = {}                   # tgid -> fd of /proc/tgid/mem
        self.fds = {}                   # (tgid, fd) -> ("sock", proto, remote, local) | ("file", path) | ("other",)
        self.inodes, self.notinet = {}, set()
        self.listen_ports = set()
        self.comm = {}
        self.parent = {}
        self.fresh = set()              # just-forked children: their first stop is not a group-stop
        self.stop = False
        self.waiting = False
        self.info = ctypes.create_string_buffer(128)

    # ---- helpers
    def tgid(self, tid):
        if tid not in self.tids:
            st = open_read(f"/proc/{tid}/status")
            m = re.search(r"^Tgid:\s*(\d+)", st, re.M)
            self.tids[tid] = int(m.group(1)) if m else tid
        return self.tids[tid]

    def name(self, tgid):
        if tgid not in self.comm:
            self.comm[tgid] = (open_read(f"/proc/{tgid}/comm") or "?").strip()
        return self.comm[tgid]

    def peek(self, tgid, addr, n):
        if not addr or n <= 0:
            return b""
        fd = self.mem.get(tgid)
        if fd is None:
            try:
                fd = self.mem[tgid] = os.open(f"/proc/{tgid}/mem", os.O_RDONLY)
            except OSError:
                return b""
        try:
            return os.pread(fd, n, addr)
        except (OSError, OverflowError, ValueError):
            return b""

    def cstr(self, tgid, addr, n=4096):
        out = b""
        while len(out) < n:
            chunk = self.peek(tgid, addr + len(out), 256)
            if not chunk:
                break
            z = chunk.find(b"\0")
            if z >= 0:
                return out + chunk[:z]
            out += chunk
        return out

    def argv(self, tgid, addr):
        out = []
        for i in range(256):
            p = self.peek(tgid, addr + 8 * i, 8)
            if len(p) < 8:
                break
            ptr = struct.unpack("<Q", p)[0]
            if not ptr:
                break
            out.append(self.cstr(tgid, ptr, 2048).decode("utf-8", "replace"))
        return out

    def iov(self, tgid, addr, cnt, total):
        out = b""
        for i in range(min(cnt, 64)):
            p = self.peek(tgid, addr + 16 * i, 16)
            if len(p) < 16 or len(out) >= total:
                break
            base, ln = struct.unpack("<QQ", p)
            out += self.peek(tgid, base, min(ln, total - len(out), 65536))
        return out

    def refresh_inodes(self, tgid):
        m = {}
        for proto in ("tcp", "tcp6", "udp", "udp6"):
            for line in (open_read(f"/proc/{tgid}/net/{proto}") or "").splitlines()[1:]:
                p = line.split()
                if len(p) < 10:
                    continue
                try:
                    la, lp = hexaddr(p[1], proto.endswith("6"))
                    ra, rp = hexaddr(p[2], proto.endswith("6"))
                except (ValueError, OSError):
                    continue
                fmt = lambda a, pt: (f"[{a}]:{pt}" if ":" in a else f"{a}:{pt}")
                m[int(p[9])] = (proto.rstrip("6"), fmt(ra, rp) if rp else "", fmt(la, lp))
                if proto.startswith("tcp") and p[3] == "0A":
                    self.listen_ports.add(lp)
        self.inodes = m

    def fd(self, tgid, fd):
        k = (tgid, fd)
        if k in self.fds:
            return self.fds[k]
        try:
            link = os.readlink(f"/proc/{tgid}/fd/{fd}")
        except OSError:
            return ("other",)
        if link.startswith("socket:["):
            ino = int(link[8:-1])
            if ino not in self.inodes and ino not in self.notinet:
                self.refresh_inodes(tgid)
                if ino not in self.inodes:
                    self.notinet.add(ino)               # unix/netlink socket: never look it up again
            if ino in self.inodes:
                proto, remote, local = self.inodes[ino]
                v = ("sock", proto, remote, local)
                if remote and proto == "tcp" and int(local.rsplit(":", 1)[1]) in self.listen_ports and remote not in self.s.accepted:
                    self.s.accept(time.time(), remote)      # accepted before we attached: still an inbound connection
                if not remote:              # not connected yet / unconnected UDP: don't cache
                    return v
            else:
                v = ("other",)              # unix socket, netlink…
        elif link.startswith("/"):
            v = ("file", link)
        else:
            v = ("other",)
        self.fds[k] = v
        return v

    # ---- attach / detach
    def attach(self):
        todo = [self.root]
        kids = {}
        for d in os.listdir("/proc"):
            if d.isdigit():
                st = open_read(f"/proc/{d}/stat") or ""
                r = st.rfind(")")
                if r > 0:
                    kids.setdefault(int(st[r + 2:].split()[1]), []).append(int(d))
        procs, seen = [], set()
        while todo:
            p = todo.pop()
            if p in seen:
                continue
            seen.add(p)
            procs.append(p)
            todo += kids.get(p, [])
        ok = 0
        for p in procs:
            for _ in range(3):                             # threads may appear while attaching
                new = False
                for t in os.listdir(f"/proc/{p}/task") if os.path.isdir(f"/proc/{p}/task") else []:
                    t = int(t)
                    if t in self.tids:
                        continue
                    try:
                        ptrace(PTRACE_SEIZE, t, 0, OPTS)
                        ptrace(PTRACE_INTERRUPT, t)
                        self.tids[t] = p
                        ok += 1
                        new = True
                    except OSError as e:
                        if p == self.root and t == p:
                            raise
                if not new:
                    break
        return ok

    def detach_all(self):
        for t in list(self.tids):
            try:
                ptrace(PTRACE_INTERRUPT, t)
            except OSError:
                self.tids.pop(t, None)
        end = time.time() + 2
        while self.tids and time.time() < end:
            try:
                t, st = os.waitpid(-1, WALL | os.WNOHANG)
            except ChildProcessError:
                break
            if t == 0:
                time.sleep(0.01)
                continue
            if os.WIFSTOPPED(st):
                sig = os.WSTOPSIG(st)
                inject = sig if sig not in (signal.SIGTRAP, signal.SIGTRAP | 0x80) and (st >> 16) == 0 else 0
                try:
                    ptrace(PTRACE_DETACH, t, 0, inject)
                except OSError:
                    pass
            self.tids.pop(t, None)

    # ---- main loop
    def run(self):
        n = self.attach()
        self.s.meta["threads"] = n
        if not n:
            self.s.error = "proses sudah tidak ada"
        while self.tids and not self.stop:
            try:
                self.waiting = True                             # only here may SIGTERM/the deadline break in
                if self.stop:
                    break
                tid, st = os.waitpid(-1, WALL)
            except ChildProcessError:
                break
            except Stop:
                break
            finally:
                self.waiting = False
            if os.WIFEXITED(st) or os.WIFSIGNALED(st):
                g = self.tids.pop(tid, None)
                self.entry.pop(tid, None)
                if g == tid:
                    fd = self.mem.pop(g, None)
                    if fd is not None:
                        os.close(fd)
                    for k in [k for k in self.fds if k[0] == g]:
                        del self.fds[k]
                continue
            if not os.WIFSTOPPED(st):
                continue
            sig, ev = os.WSTOPSIG(st), st >> 16
            if DEBUG and sig != (signal.SIGTRAP | 0x80):
                print(f"stop tid={tid} sig={sig} ev={ev} known={tid in self.tids} fresh={tid in self.fresh}", file=sys.stderr)
            known = tid in self.tids
            if not known:
                self.tids[tid] = self.tgid(tid)
            elif ev == 128 and tid in self.fresh:
                self.fresh.discard(tid)
                known = False
            inject = 0
            try:
                if sig == (signal.SIGTRAP | 0x80):
                    try:
                        with self.s.lock:
                            self.syscall(tid)
                    except Exception as e:                  # never leave the tracee stopped because decoding failed
                        if DEBUG:
                            import traceback; traceback.print_exc()
                elif ev == 128:                                     # PTRACE_EVENT_STOP
                    if known and sig in STOPSIGS and tid not in self.fresh:
                        ptrace(PTRACE_LISTEN, tid)
                        continue
                elif sig == signal.SIGTRAP and ev:
                    if ev in (1, 2, 3):                             # fork / vfork / clone
                        msg = ctypes.c_ulong()
                        ptrace(PTRACE_GETEVENTMSG, tid, 0, ctypes.addressof(msg))
                        child = msg.value
                        if child not in self.tids:
                            self.fresh.add(child)
                        self.tids.pop(child, None)
                        if self.tgid(child) == child:               # a new process, not a thread
                            self.parent[child] = self.tgid(tid)
                            self.comm[child] = self.name(self.tgid(tid))
                    elif ev == 4:                                   # exec: new memory, new name
                        g = self.tgid(tid)
                        fd = self.mem.pop(g, None)
                        if fd is not None:
                            os.close(fd)
                        self.comm.pop(g, None)
                        for k in [k for k in self.fds if k[0] == g]:
                            del self.fds[k]
                else:
                    inject = sig                                    # a real signal: deliver it
                ptrace(PTRACE_SYSCALL, tid, 0, inject)
            except OSError:
                self.tids.pop(tid, None) if not os.path.exists(f"/proc/{tid}") else None
        self.s.flush()
        self.detach_all()

    def syscall(self, tid):
        ptrace(PTRACE_GET_SYSCALL_INFO, tid, 128, ctypes.addressof(self.info))
        raw = self.info.raw
        op, arch = raw[0], struct.unpack_from("<I", raw, 4)[0]
        if arch != X86_64:
            return
        if DEBUG:
            print(f"  sc tid={tid} op={op} nr/rv={struct.unpack_from('<q', raw, 24)[0]} t={time.time():.2f}", file=sys.stderr)
        if op == 1:
            nr = struct.unpack_from("<Q", raw, 24)[0]
            name = NR.get(nr)
            if not name:
                self.entry.pop(tid, None)
                return
            args = struct.unpack_from("<6Q", raw, 32)
            g = self.tgid(tid)
            pre = None
            if name in ("execve", "execveat"):
                i = 1 if name == "execveat" else 0
                pre = (self.cstr(g, args[i]).decode("utf-8", "replace"), self.argv(g, args[i + 1]))
            elif name in ("open", "openat", "openat2"):
                pre = self.cstr(g, args[0] if name == "open" else args[1]).decode("utf-8", "replace")
                if name == "openat2":
                    hdr = self.peek(g, args[2], 8)
                    args = (args[0], args[1], struct.unpack("<Q", hdr)[0] if len(hdr) == 8 else 0) + args[3:]
            elif name == "connect":
                pre = sockaddr(self.peek(g, args[1], min(args[2], 128)))
            elif name == "memfd_create":
                pre = self.cstr(g, args[0], 256).decode("utf-8", "replace")
            elif name in ("rename", "renameat", "renameat2"):
                pre = self.cstr(g, args[1] if name == "rename" else args[3]).decode("utf-8", "replace")
            self.entry[tid] = (name, args, pre)
            return
        if op != 2 or tid not in self.entry:
            return
        name, a, pre = self.entry.pop(tid)
        rval = struct.unpack_from("<q", raw, 24)[0]
        g = self.tgid(tid)
        t = time.time()
        if name in ("execve", "execveat"):
            path, argv = pre
            self.s.exec_(t, g, self.parent.get(g, 0), argv or [path], rval == 0)
            return
        if name == "close":
            self.fds.pop((g, a[0]), None)
            return
        if name in ("dup2", "dup3"):
            self.fds.pop((g, a[1]), None)
            return
        if rval < 0 and name != "connect":
            return
        if name in ("open", "openat", "openat2"):
            flags = a[1] if name == "open" else a[2]
            path = pre if pre.startswith("/") else os.path.normpath(os.path.join(os.readlink(f"/proc/{g}/cwd") if os.path.exists(f"/proc/{g}/cwd") else "/", pre))
            self.fds[(g, rval)] = ("file", path)
            if flags & 0o3 or flags & 0o100:
                self.s.file_write(t, path)
            else:
                self.s.file_read(t, path, 0, b"", self.name(g))
            return
        if name in ("accept", "accept4"):
            sa = sockaddr(self.peek(g, a[1], 128)) if a[1] else None
            f = self.fd(g, rval)
            remote = sa[0] if sa else (f[2] if f[0] == "sock" else "")
            if remote and f[0] == "sock":
                self.s.accept(t, remote)
            return
        if name == "connect":
            self.fds.pop((g, a[0]), None)
            if pre and (rval == 0 or rval == -errno.EINPROGRESS):
                self.s.connect(t, pre[0], "tcp" if self.fd(g, a[0])[1:2] != ("udp",) else "udp")
            return
        if name == "memfd_create":
            self.s.file_write(t, "/memfd:" + pre, "memfd")
            return
        if name in ("rename", "renameat", "renameat2"):
            self.s.file_write(t, pre, "rename")
            return
        if name == "ptrace" and a[0] == 0:
            self.s.alert("antidebug", "sedang", "Program memeriksa debugger (PTRACE_TRACEME)", self.name(g))
            return
        if name == "sendfile":
            src, dst = self.fd(g, a[1]), self.fd(g, a[0])
            if dst[0] == "sock" and src[0] == "file":
                self.s.file_read(t, src[1], rval, b"")
                self.s.data(t, g, self.name(g), a[0], True, dst[1], dst[2] or "?", is_local(dst[2] or ""), b"", rval)
                self.s.alert("sendfile:" + src[1], "kritis" if sensitive(src[1]) else "tinggi", "File dikirim langsung ke socket",
                             f"{short(src[1])} ({human(rval)}) → {dst[2]}")
            return
        if rval <= 0 or (name not in SEND and name not in RECV):
            return
        f = self.fd(g, a[0])
        out = name in SEND
        n = rval
        if f[0] == "file" and not out:
            want = 8192 if sensitive(f[1]) else 0
            self.s.file_read(t, f[1], n, self.peek(g, a[1], min(n, want)) if want and name in ("read", "pread64") else b"", self.name(g))
            return
        if f[0] != "sock":
            return
        proto, remote = f[1], f[2]
        cap = min(n, 65536)
        if name in ("write", "read", "pread64"):
            b = self.peek(g, a[1], cap)
        elif name in ("sendto", "recvfrom"):
            b = self.peek(g, a[1], cap)
            if not remote and name == "sendto" and a[4]:
                sa = sockaddr(self.peek(g, a[4], min(a[5], 128)))
                remote = sa[0] if sa else ""
        elif name in ("writev", "readv"):
            b = self.iov(g, a[1], a[2], cap)
        elif name in ("sendmsg", "recvmsg"):
            hdr = self.peek(g, a[1], 56)
            if len(hdr) < 56:
                return
            nameptr, namelen, iovp, iovlen = struct.unpack_from("<QI4xQQ", hdr)
            if not remote and nameptr:
                sa = sockaddr(self.peek(g, nameptr, min(namelen, 128)))
                remote = sa[0] if sa else ""
            b = self.iov(g, iovp, iovlen, cap)
        else:                                               # sendmmsg / recvmmsg: rval = number of messages
            b, n = b"", 0
            for i in range(min(rval, 16)):
                hdr = self.peek(g, a[1] + 64 * i, 64)
                if len(hdr) < 64:
                    break
                nameptr, namelen, iovp, iovlen = struct.unpack_from("<QI4xQQ", hdr)
                ln = struct.unpack_from("<I", hdr, 56)[0]
                if not remote and nameptr:
                    sa = sockaddr(self.peek(g, nameptr, min(namelen, 128)))
                    remote = sa[0] if sa else ""
                chunk = self.iov(g, iovp, iovlen, min(ln, 65536))
                self.s.data(t, g, self.name(g), a[0], out, proto, remote or "?", is_local(remote or ""), chunk, ln)
                self.s.flush()                              # each DNS datagram is its own query
            return
        self.s.data(t, g, self.name(g), a[0], out, proto, remote or "?", is_local(remote or ""), b, n)


def open_read(p):
    try:
        with open(p) as f:
            return f.read()
    except OSError:
        return None


# ---------------------------------------------------------------- pcap backend (root, via pkexec tcpdump)
def run_pcap(remote_ip, port, sess, deadline):
    flt = f"host {remote_ip}" + (f" and port {port}" if port else "")
    secs = max(10, int(deadline - time.time()))
    cmd = ["pkexec", "timeout", str(secs), "tcpdump", "-i", "any", "-U", "-n", "-s", "0", "-w", "-", flt]
    sess.meta["cmd"] = " ".join(cmd)
    try:
        pr = subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    except OSError as e:
        sess.close("pkexec/tcpdump tidak bisa dijalankan: " + str(e))
        return
    raw = open(os.path.join(sess.dir, "capture.pcap"), "wb")
    os.chmod(raw.name, 0o600)
    stop = {"v": False}
    signal.signal(signal.SIGTERM, lambda *_: stop.__setitem__("v", True))

    def rd(n):
        b = b""
        while len(b) < n:
            c = pr.stdout.read(n - len(b))
            if not c:
                return None
            b += c
        raw.write(b)
        return b

    gh = rd(24)
    if not gh:
        err = pr.stderr.read().decode("utf-8", "replace").strip()[-300:]
        sess.close("tangkapan gagal (" + (err or "dibatalkan / tidak ada agen polkit") + "). Jalankan manual: sudo tcpdump -i any -w capture.pcap '" + flt + "'")
        return
    endian = "<" if gh[:4] in (b"\xd4\xc3\xb2\xa1", b"\x4d\x3c\xb2\xa1") else ">"
    link = struct.unpack(endian + "I", gh[20:24])[0]
    seen = set()
    import select
    while not stop["v"] and time.time() < deadline:
        r, _, _ = select.select([pr.stdout], [], [], 0.5)
        sess.summary()
        if not r:
            if pr.poll() is not None:
                break
            continue
        h = rd(16)
        if not h:
            break
        ts, us, incl, _ = struct.unpack(endian + "IIII", h)
        pkt = rd(incl)
        if pkt is None:
            break
        try:
            if link == 276:
                eth, ip = struct.unpack(">H", pkt[:2])[0], pkt[20:]
            elif link == 113:
                eth, ip = struct.unpack(">H", pkt[14:16])[0], pkt[16:]
            elif link == 1:
                eth, ip = struct.unpack(">H", pkt[12:14])[0], pkt[14:]
            else:
                continue
            if eth == 0x0800:
                ihl = (ip[0] & 15) * 4
                proto, src, dst, l4 = ip[9], socket.inet_ntoa(ip[12:16]), socket.inet_ntoa(ip[16:20]), ip[ihl:struct.unpack(">H", ip[2:4])[0]]
            elif eth == 0x86DD:
                proto, src, dst = ip[6], socket.inet_ntop(socket.AF_INET6, ip[8:24]), socket.inet_ntop(socket.AF_INET6, ip[24:40])
                l4 = ip[40:40 + struct.unpack(">H", ip[4:6])[0]]
            else:
                continue
            if proto == 6:
                sp, dp, seq = struct.unpack(">HHI", l4[:8])
                payload = l4[(l4[12] >> 4) * 4:]
                pname = "tcp"
            elif proto == 17:
                sp, dp, seq = struct.unpack(">HH", l4[:4]) + (0,)
                payload = l4[8:]
                pname = "udp"
            else:
                continue
        except (IndexError, struct.error, OSError, ValueError):
            continue
        if not payload:
            continue
        out = dst == remote_ip
        k = (out, sp, dp, seq, len(payload))
        if pname == "tcp" and k in seen:                 # retransmission
            continue
        seen.add(k)
        if len(seen) > 50000:
            seen.clear()
        rem = f"[{remote_ip}]:{dp if out else sp}" if ":" in remote_ip else f"{remote_ip}:{dp if out else sp}"
        sess.data(ts + us / 1e6, 0, "wire", (sp if out else dp), out, pname, rem, False, payload, len(payload))
    raw.close()
    sess.close("" if stop["v"] or time.time() >= deadline else "tcpdump berhenti")


# ---------------------------------------------------------------- entry
def main():
    a = sys.argv[1:]
    opt = lambda k, d=None: a[a.index(k) + 1] if k in a else d
    d = opt("--dir")
    minutes = float(opt("--minutes", "60"))
    deadline = time.time() + minutes * 60
    if "--pcap" in a:
        ip, port = opt("--remote"), int(opt("--port", "0"))
        sess = Session(d, {"mode": "pcap", "remote": ip, "port": port, "pid": int(opt("--pid", "0")), "comm": opt("--comm", "")})
        run_pcap(ip, port, sess, deadline)
        return
    pid = int(opt("--pid"))
    comm = (open_read(f"/proc/{pid}/comm") or "?").strip()
    cmd = (open_read(f"/proc/{pid}/cmdline") or "").replace("\0", " ").strip()
    sess = Session(d, {"mode": "ptrace", "pid": pid, "comm": comm, "cmd": cmd[:400], "minutes": minutes})
    tr = Ptrace(pid, sess, deadline)

    def on_stop(*_):
        tr.stop = True
        if tr.waiting:
            raise Stop()
    signal.signal(signal.SIGTERM, on_stop)
    signal.signal(signal.SIGINT, on_stop)

    def ticker():                                       # summary + coalescing flush while the tracer blocks in waitpid
        while sess.alive:
            time.sleep(0.5)
            sess.summary()
            if time.time() > deadline and not tr.stop:
                sess.error = "batas waktu rekaman tercapai"
                os.kill(os.getpid(), signal.SIGTERM)
    threading.Thread(target=ticker, daemon=True).start()
    try:
        tr.run()
    except OSError as e:
        msg = str(e)
        if e.errno == errno.EPERM:
            msg = "tidak diizinkan menempel (proses milik user lain, sudah di-trace, atau kernel.yama.ptrace_scope > 0); pakai Tangkap paket"
        tr.detach_all()
        sess.close(msg)
        return
    sess.close(sess.error)


if __name__ == "__main__":
    main()
