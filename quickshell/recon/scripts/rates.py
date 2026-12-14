#!/usr/bin/env python3
"""Exchange rates for the RECON calculator. Prints one JSON object:
   {"ok": true, "base": "USD", "rates": {...}, "updated": "...", "source": "...", "cached": bool, "age": seconds}

Rates come from open.er-api.com (daily, no key), falling back to frankfurter.app (ECB). They are
cached for 12 h in ~/.cache/recon/rates.json; when offline the last cache is used whatever its age.
Only a plain GET of public rates is made; nothing about the user is sent.
    rates.py           cached if fresh, else fetch
    rates.py --force   always try to fetch
"""
import json, os, sys, time, urllib.request
from pathlib import Path

CACHE = Path(os.environ.get("XDG_CACHE_HOME", Path.home() / ".cache")) / "recon" / "rates.json"
TTL = 12 * 3600
UA = {"User-Agent": "recon-calc/1"}


def get(url):
    with urllib.request.urlopen(urllib.request.Request(url, headers=UA), timeout=8) as r:
        return json.load(r)


def fetch():
    try:
        d = get("https://open.er-api.com/v6/latest/USD")
        if d.get("result") == "success" and d.get("rates"):
            return {"base": "USD", "rates": d["rates"], "updated": d.get("time_last_update_utc", ""), "source": "open.er-api.com"}
    except Exception:
        pass
    d = get("https://api.frankfurter.app/latest?from=USD")
    rates = dict(d["rates"]); rates["USD"] = 1.0
    return {"base": "USD", "rates": rates, "updated": d.get("date", ""), "source": "frankfurter.app (ECB)"}


def main():
    force = "--force" in sys.argv
    cached = None
    if CACHE.exists():
        try: cached = json.loads(CACHE.read_text())
        except Exception: cached = None
    if cached and not force and time.time() - cached.get("fetched", 0) < TTL:
        print(json.dumps(dict(cached, ok=True, cached=True, age=int(time.time() - cached["fetched"])))); return
    try:
        d = fetch(); d["fetched"] = int(time.time())
        CACHE.parent.mkdir(parents=True, exist_ok=True)
        tmp = CACHE.with_suffix(".tmp"); tmp.write_text(json.dumps(d)); tmp.replace(CACHE)
        print(json.dumps(dict(d, ok=True, cached=False, age=0)))
    except Exception as e:
        if cached:
            print(json.dumps(dict(cached, ok=True, cached=True, stale=True, age=int(time.time() - cached.get("fetched", 0)))))
        else:
            print(json.dumps({"ok": False, "error": "kurs tidak bisa diambil (offline?): " + str(e)[:120]}))


if __name__ == "__main__":
    main()
