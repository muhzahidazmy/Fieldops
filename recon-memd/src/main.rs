//! recon-memd: keep RAM free without stopping anything.
//!
//! Every app niri launches lives in its own cgroup scope under the user's `app.slice`.
//! For scopes the user has not focused for a while, recon-memd asks the kernel (cgroup v2
//! `memory.reclaim`) to move a small batch of their cold anonymous memory into zram.
//! Nothing is killed, frozen or restarted; pages come back on demand.
//!
//! Safety rails:
//!   * the focused app, niri, the RECON shell and an exclude list are never touched
//!   * scopes using CPU (doing real work in the background) are skipped
//!   * scopes that fault reclaimed memory back in (refaults) are backed off for a while
//!   * every scope keeps at least `keep` of its memory resident and is never pushed past
//!     `max_ratio` swapped
//!   * the whole tick is skipped under memory pressure (PSI) or when swap is getting full
//!
//! Stats for the shell widget: $XDG_RUNTIME_DIR/recon-memd.json

use serde_json::{json, Value};
use std::collections::HashMap;
use std::fs;
use std::io::{BufRead, BufReader, ErrorKind, Write};
use std::os::unix::net::UnixStream;
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

const MIB: u64 = 1024 * 1024;

struct Cfg {
    idle: Duration,
    interval: Duration,
    keep: u64,         // never reclaim a scope below this much resident anon memory
    max_step: u64,     // per scope per tick
    max_ratio: f64,    // stop once this share of a scope's anon memory is in swap
    cpu_busy: f64,     // % of one core over the interval → "busy", skip
    refault_pages: u64,// refaulted pages per tick → back off
    backoff: Duration,
    psi_limit: f64,    // memory "some" avg10 above this → skip tick
    swap_free_min: f64,// fraction of swap that must stay free
    dry_run: bool,
    once: bool,
    exclude: Vec<String>,
    slice: PathBuf,
    stats: PathBuf,
}

impl Cfg {
    fn from_args() -> Cfg {
        let uid = unsafe_uid();
        let runtime = std::env::var("XDG_RUNTIME_DIR").unwrap_or_else(|_| format!("/run/user/{uid}"));
        let mut c = Cfg {
            idle: Duration::from_secs(120),
            interval: Duration::from_secs(10),
            keep: 48 * MIB,
            max_step: 128 * MIB,
            max_ratio: 0.85,
            cpu_busy: 3.0,
            refault_pages: 512, // 2 MiB of refaults in one tick = memory is actually in use
            backoff: Duration::from_secs(600),
            psi_limit: 5.0,
            swap_free_min: 0.25,
            dry_run: false,
            once: false,
            exclude: vec![
                "recon-shell".into(), "pipewire".into(), "wireplumber".into(),
                "pulse".into(), "xdg-".into(), "portal".into(), "dbus".into(), "gnome-keyring".into(),
                "at-spi".into(), "a11y".into(), "recon-memd".into(), "polkit".into(),
                "sleep-lock".into(), "dconf".into(),
            ],
            slice: PathBuf::from(format!(
                "/sys/fs/cgroup/user.slice/user-{uid}.slice/user@{uid}.service/app.slice"
            )),
            stats: PathBuf::from(runtime).join("recon-memd.json"),
        };
        let cfg_file = dirs_config().join("recon-memd/exclude");
        if let Ok(text) = fs::read_to_string(&cfg_file) {
            c.exclude.extend(text.lines().map(str::trim).filter(|l| !l.is_empty() && !l.starts_with('#')).map(String::from));
        }
        let mut args = std::env::args().skip(1);
        while let Some(a) = args.next() {
            let mut num = |name: &str| -> u64 {
                args.next().and_then(|v| v.parse().ok()).unwrap_or_else(|| die(&format!("{name} needs a number")))
            };
            match a.as_str() {
                "--dry-run" => c.dry_run = true,
                "--once" => c.once = true,
                "--idle" => c.idle = Duration::from_secs(num("--idle")),
                "--interval" => c.interval = Duration::from_secs(num("--interval").max(2)),
                "--max-step-mib" => c.max_step = num("--max-step-mib") * MIB,
                "-h" | "--help" => {
                    println!("recon-memd [--dry-run] [--once] [--idle SECS] [--interval SECS] [--max-step-mib N]\n\
                              Exclude extra scopes (substring per line): {}", cfg_file.display());
                    std::process::exit(0);
                }
                other => die(&format!("unknown argument: {other}")),
            }
        }
        c
    }
}

// ---------------------------------------------------------------- soft caps (memory.high)

const DEFAULT_CAPS: &str = "# recon-memd soft caps: <app name, matched case-insensitively as a substring> <size>\n\
# Above its cap an app is NOT killed: the kernel slows its allocations and moves the excess\n\
# into zram. Remove a line (or use `max`) to lift the cap. Edits are picked up within a minute.\n\
firefox 8G\n\
opencode 6G\n\
cline 6G\n";

fn parse_size(s: &str) -> Option<u64> {
    let s = s.trim().to_ascii_uppercase();
    if s == "MAX" { return Some(u64::MAX); }
    let (num, mul) = match s.chars().last()? {
        'K' => (&s[..s.len() - 1], 1024u64), 'M' => (&s[..s.len() - 1], MIB),
        'G' => (&s[..s.len() - 1], 1024 * MIB), 'T' => (&s[..s.len() - 1], 1024 * 1024 * MIB),
        _ => (&s[..], 1),
    };
    num.parse::<f64>().ok().map(|n| (n * mul as f64) as u64)
}

fn load_caps(path: &Path) -> Vec<(String, u64)> {
    if !path.exists() {
        if let Some(d) = path.parent() { let _ = fs::create_dir_all(d); }
        let _ = fs::write(path, DEFAULT_CAPS);
    }
    fs::read_to_string(path).unwrap_or_else(|_| DEFAULT_CAPS.to_string()).lines()
        .map(str::trim).filter(|l| !l.is_empty() && !l.starts_with('#'))
        .filter_map(|l| { let mut it = l.split_whitespace(); Some((it.next()?.to_lowercase(), parse_size(it.next()?)?)) })
        .collect()
}

fn die(msg: &str) -> ! { eprintln!("recon-memd: {msg}"); std::process::exit(2) }

fn unsafe_uid() -> u32 {
    // /proc/self/status "Uid:" avoids a libc dependency.
    fs::read_to_string("/proc/self/status").ok()
        .and_then(|s| s.lines().find(|l| l.starts_with("Uid:")).and_then(|l| l.split_whitespace().nth(1)).and_then(|v| v.parse().ok()))
        .unwrap_or(1000)
}

fn dirs_state() -> PathBuf {
    std::env::var("XDG_STATE_HOME").map(PathBuf::from)
        .unwrap_or_else(|_| PathBuf::from(std::env::var("HOME").unwrap_or_default()).join(".local/state"))
}

fn dirs_config() -> PathBuf {
    std::env::var("XDG_CONFIG_HOME").map(PathBuf::from)
        .unwrap_or_else(|_| PathBuf::from(std::env::var("HOME").unwrap_or_default()).join(".config"))
}

// ---------------------------------------------------------------- focus tracking (niri IPC)

#[derive(Default)]
struct Focus {
    pids: HashMap<u64, u32>,          // window id → pid
    focused: Option<u64>,
    last_active: HashMap<String, Instant>, // scope name → last time it had focus
}

impl Focus {
    fn touch_focused(&mut self) {
        if let Some(pid) = self.focused.and_then(|id| self.pids.get(&id)) {
            if let Some(scope) = scope_of(*pid) { self.last_active.insert(scope, Instant::now()); }
        }
    }
    fn focused_scope(&self) -> Option<String> {
        self.focused.and_then(|id| self.pids.get(&id)).and_then(|pid| scope_of(*pid))
    }
    fn apply(&mut self, ev: &Value) {
        let win = |w: &Value| -> Option<(u64, u32, bool)> {
            Some((w.get("id")?.as_u64()?, w.get("pid")?.as_u64()? as u32, w.get("is_focused").and_then(Value::as_bool).unwrap_or(false)))
        };
        if let Some(ws) = ev.pointer("/WindowsChanged/windows").and_then(Value::as_array) {
            self.pids.clear();
            for w in ws {
                if let Some((id, pid, f)) = win(w) { self.pids.insert(id, pid); if f { self.focused = Some(id); } }
            }
        } else if let Some(w) = ev.pointer("/WindowOpenedOrChanged/window") {
            if let Some((id, pid, f)) = win(w) { self.pids.insert(id, pid); if f { self.focused = Some(id); } }
        } else if let Some(id) = ev.pointer("/WindowClosed/id").and_then(Value::as_u64) {
            self.pids.remove(&id);
            if self.focused == Some(id) { self.focused = None; }
        } else if let Some(f) = ev.get("WindowFocusChanged") {
            self.focused = f.get("id").and_then(Value::as_u64);
        } else {
            return;
        }
        self.touch_focused();
    }
}

fn scope_of(pid: u32) -> Option<String> {
    let s = fs::read_to_string(format!("/proc/{pid}/cgroup")).ok()?;
    let path = s.lines().find(|l| l.starts_with("0::"))?.trim_start_matches("0::");
    path.rsplit('/').next().map(String::from)
}

/// $NIRI_SOCKET, or the newest niri.*.sock in $XDG_RUNTIME_DIR (systemd user units may not inherit it).
fn niri_socket() -> Option<PathBuf> {
    if let Ok(s) = std::env::var("NIRI_SOCKET") { if Path::new(&s).exists() { return Some(PathBuf::from(s)); } }
    let dir = std::env::var("XDG_RUNTIME_DIR").unwrap_or_else(|_| format!("/run/user/{}", unsafe_uid()));
    fs::read_dir(dir).ok()?.flatten()
        .filter(|e| { let n = e.file_name().to_string_lossy().to_string(); n.starts_with("niri.") && n.ends_with(".sock") })
        .max_by_key(|e| e.metadata().and_then(|m| m.modified()).ok())
        .map(|e| e.path())
}

fn niri_request(req: &str) -> std::io::Result<(UnixStream, BufReader<UnixStream>)> {
    let sock = niri_socket().ok_or_else(|| std::io::Error::new(ErrorKind::NotFound, "niri socket not found"))?;
    let mut s = UnixStream::connect(sock)?;
    s.write_all(req.as_bytes())?;
    s.write_all(b"\n")?;
    let r = BufReader::new(s.try_clone()?);
    Ok((s, r))
}

fn spawn_focus_thread(focus: Arc<Mutex<Focus>>) {
    thread::spawn(move || loop {
        match niri_request("\"EventStream\"") {
            Ok((_s, mut r)) => {
                let mut line = String::new();
                let _ = r.read_line(&mut line); // {"Ok":"Handled"}
                for line in r.lines() {
                    let Ok(line) = line else { break };
                    if let Ok(ev) = serde_json::from_str::<Value>(&line) {
                        focus.lock().unwrap().apply(&ev);
                    }
                }
                eprintln!("recon-memd: niri event stream closed, reconnecting");
            }
            Err(e) => eprintln!("recon-memd: niri IPC unavailable ({e}); retrying"),
        }
        thread::sleep(Duration::from_secs(3));
    });
}

// ---------------------------------------------------------------- cgroup + system readers

fn read_u64(p: &Path) -> Option<u64> { fs::read_to_string(p).ok()?.trim().parse().ok() }

fn stat_field(text: &str, key: &str) -> u64 {
    text.lines().find_map(|l| { let mut it = l.split_whitespace(); (it.next()? == key).then(|| it.next()?.parse().ok())? }).unwrap_or(0)
}

fn psi_some_avg10() -> f64 {
    fs::read_to_string("/proc/pressure/memory").ok()
        .and_then(|s| s.lines().find(|l| l.starts_with("some")).and_then(|l| l.split_whitespace().find_map(|f| f.strip_prefix("avg10=")).and_then(|v| v.parse().ok())))
        .unwrap_or(0.0)
}

fn swap_free_ratio() -> f64 {
    let s = fs::read_to_string("/proc/meminfo").unwrap_or_default();
    let kb = |k: &str| s.lines().find(|l| l.starts_with(k)).and_then(|l| l.split_whitespace().nth(1)).and_then(|v| v.parse::<f64>().ok()).unwrap_or(0.0);
    let total = kb("SwapTotal:");
    if total <= 0.0 { 0.0 } else { kb("SwapFree:") / total }
}

/// (used bytes, total bytes): used = MemTotal − MemAvailable, like `free`/the widget.
fn mem_used() -> (u64, u64) {
    let s = fs::read_to_string("/proc/meminfo").unwrap_or_default();
    let kb = |k: &str| s.lines().find(|l| l.starts_with(k)).and_then(|l| l.split_whitespace().nth(1)).and_then(|v| v.parse::<u64>().ok()).unwrap_or(0) * 1024;
    let total = kb("MemTotal:");
    (total.saturating_sub(kb("MemAvailable:")), total)
}

/// Biggest cgroups right now across apps, user services and system services.
fn top_cgroups(uid: u32, n: usize) -> Vec<(u64, u64, String)> {
    let mut out = Vec::new();
    let bases = [
        format!("/sys/fs/cgroup/user.slice/user-{uid}.slice/user@{uid}.service/app.slice"),
        format!("/sys/fs/cgroup/user.slice/user-{uid}.slice/user@{uid}.service/session.slice"),
        "/sys/fs/cgroup/system.slice".to_string(),
    ];
    for base in bases {
        for e in fs::read_dir(&base).map(|d| d.flatten().collect::<Vec<_>>()).unwrap_or_default() {
            let p = e.path();
            let Some(cur) = read_u64(&p.join("memory.current")) else { continue };
            let anon = stat_field(&fs::read_to_string(p.join("memory.stat")).unwrap_or_default(), "anon");
            let name = e.file_name().to_string_lossy().to_string();
            out.push((anon, cur, display_name(&name, &p)));
        }
    }
    out.sort_by(|a, b| b.0.cmp(&a.0));
    out.truncate(n);
    out
}

fn zram() -> (u64, u64) {
    // mm_stat: orig_data_size compr_data_size mem_used_total ...
    let s = fs::read_to_string("/sys/block/zram0/mm_stat").unwrap_or_default();
    let v: Vec<u64> = s.split_whitespace().filter_map(|x| x.parse().ok()).collect();
    (v.first().copied().unwrap_or(0), v.get(2).copied().unwrap_or(0))
}

/// "app-niri-ghostty-762950.scope" → "ghostty", "app-z4u10-host-notch@autostart.service" → "z4u10-host-notch"
fn pretty(name: &str) -> String {
    let n = name.trim_end_matches(".scope").trim_end_matches(".service").trim_end_matches("@autostart");
    let n = n.strip_prefix("app-").unwrap_or(n);
    let n = n.strip_prefix("niri-").unwrap_or(n);
    let n = n.strip_prefix("sh-").unwrap_or(n);
    let parts: Vec<&str> = n.split('-').collect();
    let n = if parts.len() > 1 && parts.last().map_or(false, |p| p.chars().all(|c| c.is_ascii_digit())) { parts[..parts.len() - 1].join("-") } else { n.to_string() };
    n.replace("\\x2d", "-")
}

/// Display name: pretty() of the scope, or the main process name when that is only a PID
/// (apps niri launches through `sh -c` get scopes like app-niri-sh-696763.scope).
fn display_name(name: &str, path: &Path) -> String {
    let p = pretty(name);
    if !p.chars().all(|c| c.is_ascii_digit()) { return p; }
    fs::read_to_string(path.join("cgroup.procs")).ok()
        .and_then(|s| s.lines().filter_map(|l| l.trim().parse::<u32>().ok())
            .filter_map(|pid| fs::read_to_string(format!("/proc/{pid}/comm")).ok().map(|c| c.trim().to_string()))
            .find(|c| c != "sh" && c != "bash"))
        .unwrap_or(p)
}

// ---------------------------------------------------------------- reclaim loop

struct ScopeState { first_seen: Instant, cpu_usec: u64, refaults: u64, backoff_until: Option<Instant>, reclaimed: u64 }

/// Reclaim mode, best first: "swappiness=max" (anonymous memory only → zram, kernel ≥6.15),
/// then "swappiness=200" (mostly anon), then plain (kernel picks; may drop page cache).
fn reclaim(path: &Path, bytes: u64, mode: &mut u8) -> std::io::Result<()> {
    let file = path.join("memory.reclaim");
    loop {
        let req = match *mode { 0 => format!("{bytes} swappiness=max"), 1 => format!("{bytes} swappiness=200"), _ => format!("{bytes}") };
        match fs::write(&file, req) {
            Err(e) if e.raw_os_error() == Some(22) && *mode < 2 => *mode += 1, // EINVAL: try the next form
            other => return other,
        }
    }
}

fn main() {
    let cfg = Cfg::from_args();
    if !cfg.slice.join("memory.reclaim").exists() {
        die(&format!("{} has no memory.reclaim (cgroup v2 + kernel ≥5.19 required)", cfg.slice.display()));
    }
    let focus = Arc::new(Mutex::new(Focus::default()));
    if cfg.once {
        // One-shot: learn the focused window directly instead of following the stream.
        if let Ok((_s, mut r)) = niri_request("\"FocusedWindow\"") {
            let mut line = String::new();
            if r.read_line(&mut line).is_ok() {
                if let Ok(v) = serde_json::from_str::<Value>(&line) {
                    if let Some(w) = v.pointer("/Ok/FocusedWindow") {
                        if let (Some(id), Some(pid)) = (w.get("id").and_then(Value::as_u64), w.get("pid").and_then(Value::as_u64)) {
                            let mut f = focus.lock().unwrap();
                            f.pids.insert(id, pid as u32); f.focused = Some(id); f.touch_focused();
                        }
                    }
                }
            }
        }
    } else {
        spawn_focus_thread(focus.clone());
    }

    eprintln!(
        "recon-memd: watching {} · idle {}s · every {}s{}",
        cfg.slice.display(), cfg.idle.as_secs(), cfg.interval.as_secs(), if cfg.dry_run { " · DRY RUN" } else { "" }
    );
    let started = Instant::now();
    let mut states: HashMap<String, ScopeState> = HashMap::new();
    let mut mode: u8 = 0;
    let mut total_reclaimed: u64 = 0;
    let mut last_spike: Option<Instant> = None;
    let caps_file = dirs_config().join("recon-memd/caps");
    let mut caps = load_caps(&caps_file);
    let mut caps_mtime = fs::metadata(&caps_file).and_then(|m| m.modified()).ok();
    let mut capped: HashMap<String, u64> = HashMap::new(); // scope → cap we applied
    let mut peak_used: u64 = 0;
    let peaks_file = dirs_state().join("recon-memd/peaks.jsonl");
    // RECON_MEMD_SPIKE_PCT overrides the 70 % spike threshold (handy for testing).
    let spike_ratio = std::env::var("RECON_MEMD_SPIKE_PCT").ok().and_then(|v| v.parse::<f64>().ok()).unwrap_or(70.0) / 100.0;

    loop {
        let tick = Instant::now();
        let psi = psi_some_avg10();
        let swap_free = swap_free_ratio();
        let gate = if psi > cfg.psi_limit { "pressure" } else if swap_free < cfg.swap_free_min { "swap-low" } else { "ok" };
        // Reload caps when the file changes.
        let mt = fs::metadata(&caps_file).and_then(|m| m.modified()).ok();
        if mt != caps_mtime { caps = load_caps(&caps_file); caps_mtime = mt; eprintln!("recon-memd: caps reloaded ({} rules)", caps.len()); }

        // Spike recorder: when RAM use crosses 70 %, note the biggest programs (≤ once / 5 min).
        let (used, total) = mem_used();
        peak_used = peak_used.max(used);
        if total > 0 && used as f64 / total as f64 > spike_ratio && last_spike.map_or(true, |t| tick.duration_since(t) > Duration::from_secs(300)) {
            last_spike = Some(tick);
            let top = top_cgroups(unsafe_uid(), 6);
            let summary: Vec<String> = top.iter().map(|(a, _, n)| format!("{n} {:.1}G", *a as f64 / 1073741824.0)).collect();
            eprintln!("recon-memd: spike {:.1}G/{:.1}G used: {}", used as f64 / 1073741824.0, total as f64 / 1073741824.0, summary.join(", "));
            let line = json!({
                "ts": SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_secs()).unwrap_or(0),
                "used": used, "total": total, "psi": psi, "swap_free": swap_free,
                "top": top.iter().map(|(a, c, n)| json!({"name": n, "anon": a, "mem": c})).collect::<Vec<_>>(),
            });
            if let Some(dir) = peaks_file.parent() { let _ = fs::create_dir_all(dir); }
            if let Ok(mut f) = fs::OpenOptions::new().create(true).append(true).open(&peaks_file) { let _ = writeln!(f, "{line}"); }
        }
        let (focused_scope, last_active) = {
            let mut f = focus.lock().unwrap();
            f.touch_focused();
            (f.focused_scope(), f.last_active.clone())
        };

        let mut report = Vec::new();
        let mut swapped_total = 0u64;
        let entries = fs::read_dir(&cfg.slice).map(|d| d.flatten().collect::<Vec<_>>()).unwrap_or_default();
        let mut alive = Vec::new();
        for e in entries {
            let name = e.file_name().to_string_lossy().to_string();
            // Apps (scopes), autostart entries and user services in app.slice. session.slice
            // (niri, pipewire, wireplumber…) is a different directory and never scanned.
            if !(name.ends_with(".scope") || name.ends_with(".service")) { continue; }
            alive.push(name.clone());
            let path = e.path();
            let label = display_name(&name, &path);
            let excluded = cfg.exclude.iter().any(|x| label.to_lowercase().contains(&x.to_lowercase()));
            // Soft cap: keep memory.high in sync with the caps file (applies even while focused).
            let lower = label.to_lowercase();
            let cap = caps.iter().find(|(p, _)| lower.contains(p.as_str())).map(|(_, b)| *b).filter(|b| *b != u64::MAX);
            let high_now = fs::read_to_string(path.join("memory.high")).unwrap_or_default();
            let high_now = high_now.trim();
            match cap {
                Some(b) if high_now != b.to_string() => {
                    if cfg.dry_run { println!("[dry] {label}: would set soft cap {} MiB", b / MIB); }
                    else if fs::write(path.join("memory.high"), b.to_string()).is_ok() {
                        capped.insert(name.clone(), b);
                        println!("{label}: soft cap {} MiB", b / MIB);
                    }
                }
                Some(b) => { capped.insert(name.clone(), b); }
                None if capped.contains_key(&name) => {
                    if !cfg.dry_run && fs::write(path.join("memory.high"), "max").is_ok() { println!("{label}: soft cap lifted"); }
                    capped.remove(&name);
                }
                None => {}
            }
            let high_events = fs::read_to_string(path.join("memory.events")).ok()
                .map(|t| stat_field(&t, "high")).unwrap_or(0);
            let stat = fs::read_to_string(path.join("memory.stat")).unwrap_or_default();
            let anon = stat_field(&stat, "anon");
            let refaults = stat_field(&stat, "workingset_refault_anon");
            let swap = read_u64(&path.join("memory.swap.current")).unwrap_or(0);
            let current = read_u64(&path.join("memory.current")).unwrap_or(0);
            let cpu = stat_field(&fs::read_to_string(path.join("cpu.stat")).unwrap_or_default(), "usage_usec");
            swapped_total += swap;

            let st = states.entry(name.clone()).or_insert(ScopeState { first_seen: started, cpu_usec: cpu, refaults, backoff_until: None, reclaimed: 0 });
            let cpu_pct = (cpu.saturating_sub(st.cpu_usec)) as f64 / cfg.interval.as_micros() as f64 * 100.0;
            let refault_pages = refaults.saturating_sub(st.refaults); // workingset_refault_anon counts pages
            st.cpu_usec = cpu; st.refaults = refaults;
            if refault_pages > cfg.refault_pages && st.reclaimed > 0 {
                st.backoff_until = Some(tick + cfg.backoff);
            }
            let since = last_active.get(&name).copied().unwrap_or(st.first_seen);
            let idle = tick.saturating_duration_since(since);
            let ratio = if anon + swap > 0 { swap as f64 / (anon + swap) as f64 } else { 0.0 };

            let status = if excluded { "dikecualikan" }
                else if focused_scope.as_deref() == Some(name.as_str()) { "aktif" }
                else if idle < cfg.idle { "baru dipakai" }
                else if st.backoff_until.map_or(false, |t| t > tick) { "jeda (dipakai lagi)" }
                else if cpu_pct > cfg.cpu_busy { "sibuk" }
                else if anon <= cfg.keep || ratio >= cfg.max_ratio { "sudah ringan" }
                else if gate != "ok" { gate }
                else { "dirampingkan" };

            if status == "dirampingkan" {
                let step = (anon / 8).clamp(8 * MIB, cfg.max_step).min(anon.saturating_sub(cfg.keep));
                if cfg.dry_run {
                    println!("[dry] {} would reclaim {} MiB (anon {} MiB, swap {} MiB, idle {}s)", label, step / MIB, anon / MIB, swap / MIB, idle.as_secs());
                } else if step >= MIB {
                    // EAGAIN just means the kernel reclaimed less than asked; that's fine.
                    let _ = reclaim(&path, step, &mut mode);
                    // Count what actually moved to swap, not page cache that was merely dropped.
                    let got = read_u64(&path.join("memory.swap.current")).unwrap_or(swap).saturating_sub(swap);
                    st.reclaimed += got; total_reclaimed += got;
                    if got >= MIB { println!("{} −{} MiB (anon {} → swap {} MiB)", label, got / MIB, anon / MIB, (swap + got) / MIB); }
                }
            }
            report.push(json!({
                "name": label, "scope": name, "mem": current, "anon": anon, "swap": swap,
                "idle": idle.as_secs(), "cpu": (cpu_pct * 10.0).round() / 10.0, "status": status,
                "cap": cap.unwrap_or(0), "cap_hits": high_events,
            }));
        }
        states.retain(|k, _| alive.contains(k));
        capped.retain(|k, _| alive.contains(k));

        let (zorig, zused) = zram();
        let mode_name = match mode { 0 => "swappiness=max", 1 => "swappiness=200", _ => "plain" };
        let stats = json!({
            "ts": SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_secs()).unwrap_or(0),
            "state": if cfg.dry_run { "dry-run" } else { gate },
            "psi": psi, "swap_free": (swap_free * 1000.0).round() / 1000.0,
            "swapped": swapped_total, "reclaimed_total": total_reclaimed,
            "zram_orig": zorig, "zram_used": zused,
            "mode": mode_name,
            "saved": zorig.saturating_sub(zused),
            "used": used, "total": total, "peak_used": peak_used,
            "scopes": report,
        });
        let tmp = cfg.stats.with_extension("tmp");
        if fs::write(&tmp, stats.to_string()).is_ok() { let _ = fs::rename(&tmp, &cfg.stats); }

        if cfg.once { println!("{}", serde_json::to_string_pretty(&stats).unwrap_or_default()); break; }
        thread::sleep(cfg.interval.saturating_sub(tick.elapsed()));
    }
}
