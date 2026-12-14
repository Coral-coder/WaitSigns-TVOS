"""Which devices have used the server lately, for the Windows app's device list (data\\clients.json)."""
import json
import threading
import time

from .config import data_dir

_lock = threading.Lock()
_seen = {}
_written = 0.0


def seen(person, ip, device, path=""):
    global _written
    t = time.time()
    with _lock:
        k = f"{person}|{ip}"
        e = _seen.setdefault(k, {"person": person, "ip": ip, "first": int(t), "count": 0})
        e.update(device=(device or "")[:80], last=int(t), path=(path or "")[:80])
        e["count"] += 1
        if t - _written < 10:
            return
        _written = t
        for key in [k for k, v in _seen.items() if t - v["last"] > 30 * 86400]:
            del _seen[key]
        p = data_dir() / "clients.json"
        tmp = p.with_suffix(".tmp")
        tmp.write_text(json.dumps(list(_seen.values()), indent=1), encoding="utf-8")
        tmp.replace(p)


WHAT = [("/v1/status", "Connection check"), ("/v1/days", "Crowd calendar"), ("/heatmap", "Heat map"),
        ("/flow", "Crowd flow"), ("/typical", "Usual waits"), ("/best", "Best times"), ("/plan", "Day plan"),
        ("/forecast", "Ride forecast"), ("/live", "Live waits"), ("/v1/parks", "Park list")]


def doing(path):
    """What a device was last doing, in words, from the last address it asked for."""
    for part, words in WHAT:
        if part in (path or ""):
            return words
    return "Opened the server page" if path == "/" else ("Reading data" if path else "")


def load():
    try:
        return json.loads((data_dir() / "clients.json").read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return []
