"""Keeps ParkWaitServer.exe current from the repo's GitHub releases (server-v<version> tags).

The running server checks a minute after it starts, then every 10 minutes, and at once when the window's
Update now button leaves data\\update-now.json. When a newer release has ParkWaitServer.exe, it downloads it
next to the installed copy, checks its size and SHA-256 against what GitHub lists, swaps it in (Windows lets a running
.exe be renamed, not overwritten) and restarts the start-up task. Data, keys and the certificate are not touched.
What happened is written to data\\update.json for the window.
"""
import hashlib
import json
import os
import subprocess
import sys
import threading
import time
from pathlib import Path

from . import __version__

REPO = "Coral-coder/WaitSigns-TVOS"
ASSET = "ParkWaitServer.exe"
TASK = "ParkWait Server"
EVERY = 10 * 60
NOW_FILE = "update-now.json"
NO_WINDOW = 0x08000000 if os.name == "nt" else 0


def vtuple(v):
    out = []
    for p in str(v).lstrip("v").split("."):
        digits = "".join(ch for ch in p if ch.isdigit())
        out.append(int(digits) if digits else 0)
    return tuple(out + [0] * (3 - len(out)))


def newest(releases):
    """The newest server release that carries the .exe, as (version, asset dict) or None."""
    best = None
    for r in releases:
        tag = r.get("tag_name") or ""
        if not tag.startswith("server-v") or r.get("draft") or r.get("prerelease"):
            continue
        asset = next((a for a in r.get("assets") or [] if a.get("name") == ASSET), None)
        if not asset:
            continue
        v = tag[len("server-v"):]
        if best is None or vtuple(v) > vtuple(best[0]):
            best = (v, asset)
    return best


def _state_path():
    from .config import data_dir
    return data_dir() / "update.json"


def _write(**kw):
    kw.setdefault("ts", int(time.time()))
    kw.setdefault("running", __version__)
    try:
        p = _state_path()
        tmp = p.with_suffix(".tmp")
        tmp.write_text(json.dumps(kw), encoding="utf-8")
        tmp.replace(p)
    except OSError:
        pass


def read_state():
    try:
        return json.loads(_state_path().read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return None


def _sha(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def installed_exe():
    return Path(os.environ.get("ProgramData", r"C:\ProgramData")) / "ParkWaitServer" / ASSET


def _test_hook():
    """data\\update-test.json: a local feed and short delay, used only by the Windows check on GitHub."""
    from .config import data_dir
    try:
        return json.loads((data_dir() / "update-test.json").read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return {}


def check_once(log=print):
    """One check. Returns the newer version it installed, or None."""
    import requests
    headers = {"Accept": "application/vnd.github+json", "User-Agent": f"ParkWaitServer/{__version__}"}
    feed = (_test_hook().get("feed") or os.environ.get("PARKWAIT_UPDATE_FEED")
            or f"https://api.github.com/repos/{REPO}/releases?per_page=30")
    r = requests.get(feed, headers=headers, timeout=30)
    r.raise_for_status()
    found = newest(r.json())
    if not found or vtuple(found[0]) <= vtuple(__version__):
        _write(state="current", latest=found[0] if found else __version__)
        return None
    v, asset = found
    exe = installed_exe()
    me = Path(sys.executable).resolve()
    if not getattr(sys, "frozen", False) or me != exe.resolve():
        # Only the installed copy updates itself; a copy run from elsewhere just reports.
        _write(state="available", latest=v)
        return None
    log(f"Updating to {v}")
    _write(state="downloading", latest=v)
    part = exe.with_name(ASSET + ".download")
    with requests.get(asset["browser_download_url"], headers={"User-Agent": headers["User-Agent"]},
                      stream=True, timeout=120) as d:
        d.raise_for_status()
        with open(part, "wb") as f:
            for chunk in d.iter_content(1 << 20):
                f.write(chunk)
    size = asset.get("size")
    if size and part.stat().st_size != size:
        part.unlink(missing_ok=True)
        raise RuntimeError(f"download was {part.stat().st_size if part.exists() else 0} bytes, expected {size}")
    digest = (asset.get("digest") or "").lower()
    if digest.startswith("sha256:") and _sha(part) != digest[7:]:
        part.unlink(missing_ok=True)
        raise RuntimeError("download didn't match GitHub's checksum")
    old = exe.with_name("ParkWaitServer.old.exe")
    old.unlink(missing_ok=True)
    os.replace(exe, old)
    try:
        os.replace(part, exe)
    except OSError:
        os.replace(old, exe)
        raise
    from .config import data_dir
    (data_dir() / "installed.json").write_text(json.dumps({"version": v}), encoding="utf-8")
    _write(state="installed", latest=v, previous=__version__)
    log(f"Installed {v}; restarting")
    restart_task()
    return v


RESTART_TASK = TASK + " Restart"


def restart_task():
    """Ends this process and has Windows start the new copy.

    Programs this process starts can end with it, so the restart is a separate one-time
    scheduled task that runs about 15 seconds later and starts the server task again."""
    if os.name == "nt":
        ps = (
            "$a = New-ScheduledTaskAction -Execute 'schtasks.exe' -Argument '/Run /TN \"%s\"';"
            "$t = New-ScheduledTaskTrigger -Once -At (Get-Date).AddSeconds(15);"
            "$p = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -RunLevel Highest;"
            "Register-ScheduledTask -TaskName '%s' -Action $a -Trigger $t -Principal $p -Force | Out-Null"
        ) % (TASK, RESTART_TASK)
        try:
            subprocess.run(["powershell.exe", "-NoProfile", "-NonInteractive", "-Command", ps],
                           stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                           creationflags=NO_WINDOW, timeout=60)
        except Exception:
            pass
    os._exit(0)


def cleanup():
    if os.name == "nt":
        try:
            subprocess.run(["schtasks.exe", "/Delete", "/TN", RESTART_TASK, "/F"],
                           stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                           creationflags=NO_WINDOW, timeout=30)
        except Exception:
            pass
    try:
        installed_exe().with_name("ParkWaitServer.old.exe").unlink(missing_ok=True)
        installed_exe().with_name(ASSET + ".download").unlink(missing_ok=True)
    except OSError:
        pass


def _now_path():
    from .config import data_dir
    return data_dir() / NOW_FILE


def ask_now():
    """What the window's Update now button does: the server checks within a few seconds."""
    _now_path().write_text(json.dumps({"ts": int(time.time())}), encoding="utf-8")


def _wait(seconds):
    """Sleeps up to `seconds`, ending early when Update now was pressed. Returns True if it was."""
    end = time.time() + seconds
    while time.time() < end:
        p = _now_path()
        if p.exists():
            try:
                p.unlink()
            except OSError:
                pass
            return True
        time.sleep(3)
    return False


def loop(log=print):
    asked = _wait(int(_test_hook().get("delay") or os.environ.get("PARKWAIT_UPDATE_DELAY") or 60))
    cleanup()
    while True:
        try:
            if asked:
                prev = read_state() or {}
                _write(state="checking", latest=prev.get("latest"))
            check_once(log)
        except Exception as e:  # noqa: BLE001 - tried again next time
            prev = read_state() or {}
            _write(state="error", error=str(e)[:200], latest=prev.get("latest"))
            log(f"Update check didn't work: {e}")
        asked = _wait(EVERY)


def start(log=print):
    if os.environ.get("PARKWAIT_NO_UPDATE"):
        return
    threading.Thread(target=loop, args=(log,), daemon=True, name="updater").start()
