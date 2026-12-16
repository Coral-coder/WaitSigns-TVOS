"""ParkWait Server for Windows: the window that runs the home server and pairs phones by QR code.

Opening ParkWaitServer.exe shows the window. The first time (and whenever a newer copy is opened) it puts itself in
%ProgramData%\\ParkWaitServer, replaces the older install.ps1 setup (stops it, removes its Python copy and its
start-up task, keeps the data folder), sets the server to start with Windows in the background, opens the port in
Windows Firewall and adds Start menu and desktop shortcuts. The server keeps running after the window is closed.
"""
import hashlib
import ipaddress
import json
import os
import shutil
import ssl
import subprocess
import sys
import threading
import time
import urllib.request
from pathlib import Path
from urllib.parse import urlencode

from . import __version__
from .clients import doing

TASK = "ParkWait Server"
NO_WINDOW = 0x08000000 if os.name == "nt" else 0


def root():
    return Path(os.environ.get("ProgramData", r"C:\ProgramData")) / "ParkWaitServer"


def target():
    return root() / "ParkWaitServer.exe"


def _run(args):
    return subprocess.run(args, capture_output=True, text=True, stdin=subprocess.DEVNULL, creationflags=NO_WINDOW)


def _ps(script):
    r = _run(["powershell.exe", "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-Command", script])
    if r.returncode != 0:
        raise RuntimeError((r.stderr or r.stdout).strip()[:400])
    return r.stdout.strip()


def _q(s):
    return str(s).replace("'", "''")


def _sha(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


# MARK: - Windows side: install, replace the old setup, start and stop

def setup_state():
    """The start-up task and its firewall rule, as Windows has them now."""
    out = _ps(f"""
$t = Get-ScheduledTask -TaskName '{TASK}' -ErrorAction SilentlyContinue
$r = Get-NetFirewallRule -DisplayName '{TASK}' -ErrorAction SilentlyContinue | Select-Object -First 1
$f = if ($r) {{ $r | Get-NetFirewallApplicationFilter -ErrorAction SilentlyContinue }} else {{ $null }}
[pscustomobject]@{{
  exe = if ($t) {{ $t.Actions[0].Execute }} else {{ $null }}
  args = if ($t) {{ $t.Actions[0].Arguments }} else {{ $null }}
  fw = if ($f) {{ $f.Program }} else {{ $null }}
  fw_profile = if ($r) {{ "$($r.Profile)" }} else {{ $null }}
}} | ConvertTo-Json -Compress
""")
    return json.loads(out) if out else {}


def kill_servers():
    """Ends every running copy of the server: the old Python one and the .exe one. Leaves this window alone."""
    _run(["schtasks", "/End", "/TN", TASK])
    _ps(f"""
Get-CimInstance Win32_Process | Where-Object {{
  $_.ProcessId -ne {os.getpid()} -and $_.CommandLine -and (
    $_.CommandLine -like '*parkwait_server*' -or ($_.Name -eq 'ParkWaitServer.exe' -and $_.CommandLine -like '*--serve*'))
}} | ForEach-Object {{ Invoke-CimMethod -InputObject $_ -MethodName Terminate | Out-Null }}
""")


def installed_version():
    from .config import data_dir
    try:
        return json.loads((data_dir() / "installed.json").read_text(encoding="utf-8")).get("version") or "0"
    except (OSError, ValueError):
        return "0"


def note_installed(version):
    from .config import data_dir
    (data_dir() / "installed.json").write_text(json.dumps({"version": version}), encoding="utf-8")


class NewerInstalled(Exception):
    """A newer ParkWait Server is already installed than the copy that was opened."""


def install(log):
    """Puts this copy in place and sets everything up. Returns True if it changed anything."""
    from . import keys, tls
    from .config import Config, data_dir

    me = Path(sys.executable).resolve()
    tgt = target()
    root().mkdir(parents=True, exist_ok=True)
    state = setup_state()
    legacy = [p for p in (root() / "venv", root() / "app", root() / "requirements.txt") if p.exists()]
    old_task = (state.get("exe") or "").lower().endswith("cmd.exe")
    same_file = tgt.exists() and me == tgt.resolve()
    stale = not tgt.exists() or (not same_file and _sha(me) != _sha(tgt))
    from .updater import vtuple
    if stale and tgt.exists() and vtuple(installed_version()) > vtuple(__version__):
        # An older download was opened after the server updated itself: open the installed one instead.
        raise NewerInstalled(installed_version())
    task_ok = (state.get("exe") or "").lower() == str(tgt).lower() and (state.get("args") or "") == "--serve"
    fw_ok = (state.get("fw") or "").lower() == str(tgt).lower() and (state.get("fw_profile") or "") == "Any"
    changed = False

    if legacy or old_task:
        log("Found the older setup (install.ps1). Stopping it.")
        kill_servers()
        time.sleep(2)
        for p in legacy:
            log(f"Removing {p.name}")
            for _ in range(5):
                try:
                    if p.is_dir():
                        shutil.rmtree(p)
                    else:
                        p.unlink()
                    break
                except OSError:
                    time.sleep(1)
            else:
                log(f"Couldn't remove {p}. It's no longer used.")
        changed = True

    if stale:
        log("Stopping the server to put this version in place")
        kill_servers()
        time.sleep(2)
        for _ in range(15):
            try:
                shutil.copy2(me, tgt)
                break
            except PermissionError:
                time.sleep(1)
        else:
            raise RuntimeError(f"Couldn't replace {tgt}. Close any other ParkWait Server window and open this one again.")
        log(f"Installed version {__version__}")
        note_installed(__version__)
        changed = True

    cfg = Config.load()
    keys.ensure("owner", cfg.token)
    if "partner" not in keys.load():
        keys.add("partner")
        log("Made a key for your partner")
    tls.ensure()

    if not task_ok or changed:
        log("Setting the server to start with Windows")
        _ps(f"""
$a = New-ScheduledTaskAction -Execute '{_q(tgt)}' -Argument '--serve' -WorkingDirectory '{_q(data_dir())}'
$t = New-ScheduledTaskTrigger -AtStartup
$s = New-ScheduledTaskSettingsSet -RestartCount 999 -RestartInterval (New-TimeSpan -Minutes 1) -ExecutionTimeLimit ([TimeSpan]::Zero) -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
$p = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -RunLevel Highest
Register-ScheduledTask -TaskName '{TASK}' -Action $a -Trigger $t -Settings $s -Principal $p -Force | Out-Null
""")
    if not fw_ok or changed:
        log(f"Opening port {cfg.port} in Windows Firewall")
        _ps(f"""
Get-NetFirewallRule -DisplayName '{TASK}' -ErrorAction SilentlyContinue | Remove-NetFirewallRule
New-NetFirewallRule -DisplayName '{TASK}' -Direction Inbound -Program '{_q(tgt)}' -Protocol TCP -LocalPort {cfg.port} -Action Allow -Profile Any | Out-Null
""")
    _ps(f"""
$w = New-Object -ComObject WScript.Shell
foreach ($d in @("$env:ProgramData\\Microsoft\\Windows\\Start Menu\\Programs", "$env:PUBLIC\\Desktop")) {{
  $l = Join-Path $d 'ParkWait Server.lnk'
  if (-not (Test-Path $l)) {{ $s = $w.CreateShortcut($l); $s.TargetPath = '{_q(tgt)}'; $s.WorkingDirectory = '{_q(root())}'; $s.Save() }}
}}
""")
    if changed or not health():
        log("Starting the server")
        start()
    return changed


def start():
    r = _run(["schtasks", "/Run", "/TN", TASK])
    if r.returncode != 0:
        raise RuntimeError((r.stderr or r.stdout).strip()[:300])


def stop():
    kill_servers()


def task_state():
    r = _run(["schtasks", "/Query", "/TN", TASK, "/FO", "CSV", "/NH"])
    if r.returncode != 0 or not r.stdout.strip():
        return "missing"
    cols = r.stdout.strip().splitlines()[-1].split('","')
    return cols[-1].strip().strip('"')


# MARK: - Reading the server

def _ctx():
    # This PC talking to itself; which certificate is served is checked separately (live_fingerprint).
    ctx = ssl.create_default_context()
    ctx.check_hostname = False
    ctx.verify_mode = ssl.CERT_NONE
    return ctx


def _port():
    from .config import data_dir
    try:
        return int(json.loads((data_dir() / "config.json").read_text(encoding="utf-8")).get("port") or 58737)
    except (OSError, ValueError):
        return 58737


def _get(path, token=None, timeout=4):
    req = urllib.request.Request(f"https://127.0.0.1:{_port()}{path}")
    if token:
        req.add_header("Authorization", f"Bearer {token}")
    req.add_header("X-ParkWait-Device", "Windows app on this PC")
    with urllib.request.urlopen(req, timeout=timeout, context=_ctx()) as r:
        return json.loads(r.read())


def health():
    try:
        return bool(_get("/health", timeout=3).get("ok"))
    except Exception:  # noqa: BLE001 - not running yet
        return False


def live_fingerprint():
    """SHA-256 of the certificate the running server actually presents: what a paired device checks."""
    import socket
    ctx = ssl.create_default_context()
    ctx.check_hostname = False
    ctx.verify_mode = ssl.CERT_NONE
    try:
        with socket.create_connection(("127.0.0.1", _port()), timeout=3) as raw:
            with ctx.wrap_socket(raw, server_hostname="127.0.0.1") as t:
                der = t.getpeercert(binary_form=True)
        return hashlib.sha256(der).hexdigest() if der else None
    except OSError:
        return None


def is_private(ip):
    try:
        a = ipaddress.ip_address(ip)
        return a.is_private or a in ipaddress.ip_network("100.64.0.0/10")
    except ValueError:
        return False


def snapshot():
    """Everything the window shows, read in one go off the UI thread."""
    from . import clients, keys, tls  # noqa: F401
    from .config import data_dir
    from . import firewall
    from .upnp import home_addresses

    snap = {"port": _port(), "running": health(), "task": task_state() if os.name == "nt" else "n/a",
            "installed_version": installed_version(), "firewall": firewall.read()}
    try:
        snap["network"] = json.loads((data_dir() / "network.json").read_text(encoding="utf-8"))
    except (OSError, ValueError):
        snap["network"] = None
    net = snap["network"] or {}
    snap["external_ip"] = net.get("external_ip")
    # Every address a phone at home might reach this PC on, the one facing the router first.
    snap["lan_ips"] = home_addresses(net.get("internal") if net.get("ok") else None)
    snap["lan_ip"] = snap["lan_ips"][0] if snap["lan_ips"] else None
    people = keys.load()
    snap["people"] = people
    file_fp = tls.fingerprint() if (data_dir() / "tls" / "cert.pem").exists() else None
    live_fp = live_fingerprint()
    # The code always carries the certificate the server is really using.
    snap["fingerprint"] = live_fp or file_fp
    snap["cert_mismatch"] = bool(live_fp and file_fp and live_fp != file_fp)
    from . import updater
    snap["update"] = updater.read_state()
    snap["clients"] = clients.load()
    snap["status"] = None
    if snap["running"] and "owner" in people:
        try:
            snap["status"] = _get("/v1/status", people["owner"]["token"], timeout=20)
        except Exception as e:  # noqa: BLE001
            snap["status_error"] = str(e)
    return snap


def pairing_link(name, token, fingerprint, host, lan, port):
    """What the QR code holds. ParkWait opens it and fills in the address and key.

    `lan` is one home address or a list of them, best first; each goes in as its own lan= so the app tries them
    all (older app builds read the first one)."""
    from . import keys
    q = [("key", keys.pairing(token, fingerprint)), ("port", port), ("name", name)]
    if host and not is_private(host):
        q.append(("host", host))
    for ip in ([lan] if isinstance(lan, str) else list(lan or [])):
        if ip:
            q.append(("lan", ip))
    return "parkwait://pair?" + urlencode(q)


def ago(ts):
    if not ts:
        return "never"
    s = int(time.time() - ts)
    if s < 60:
        return "just now"
    if s < 3600:
        return f"{s // 60} min ago"
    if s < 86400:
        return f"{s // 3600} h ago"
    return time.strftime("%b %d", time.localtime(ts))


def _day(v):
    if isinstance(v, (int, float)):
        return time.strftime("%Y-%m-%d", time.localtime(v))
    return str(v) if v else ""


# MARK: - The window

GOLD, ROSE, MINT, DIM = "#E8B84A", "#E5677A", "#5BD69A", "#9AA0A6"


class Window:
    def __init__(self, selftest=None):
        import tkinter as tk
        from tkinter import ttk
        self.tk, self.ttk = tk, ttk
        self.selftest = selftest
        self.snap = {}
        self.busy = True
        self.qr_payload = ""
        self.setup_error = None
        self.installed = None
        self.root = tk.Tk()
        self.root.title("Park Pulse Server")
        self.root.geometry("1120x740")
        self.root.minsize(980, 640)
        try:
            import sv_ttk
            sv_ttk.set_theme("dark")
        except Exception:  # noqa: BLE001 - plain theme if the dark one can't load
            ttk.Style().theme_use("clam")
        self.bg = ttk.Style().lookup("TFrame", "background") or "#1c1c1c"
        self._build()
        self.log(f"ParkWait Server {__version__}")
        threading.Thread(target=self._setup, daemon=True).start()
        self.root.after(500, self._tick)
        if selftest:
            self.root.after(300_000, self._finish_selftest)

    # Layout

    def _build(self):
        tk, ttk = self.tk, self.ttk
        r = self.root
        r.columnconfigure(0, weight=1)
        r.rowconfigure(2, weight=1)

        top = ttk.Frame(r, padding=(18, 14, 18, 6))
        top.grid(row=0, column=0, sticky="ew")
        top.columnconfigure(1, weight=1)
        ttk.Label(top, text="Park Pulse Server", font=("Segoe UI Semibold", 20)).grid(row=0, column=0, sticky="w")
        self.pill = tk.Label(top, text="  Checking…  ", font=("Segoe UI Semibold", 11), fg="#111", bg=DIM, padx=6, pady=3)
        self.pill.grid(row=0, column=1, sticky="w", padx=14)
        btns = ttk.Frame(top)
        btns.grid(row=0, column=2, sticky="e")
        self.serving = ttk.Label(top, text="", font=("Segoe UI", 12))
        self.serving.grid(row=1, column=0, columnspan=3, sticky="w", pady=(8, 0))
        self.b_start = ttk.Button(btns, text="Start", command=lambda: self._act("start"))
        self.b_stop = ttk.Button(btns, text="Stop", command=lambda: self._act("stop"))
        self.b_restart = ttk.Button(btns, text="Restart", command=lambda: self._act("restart"))
        self.b_update = ttk.Button(btns, text="Update now", command=self._update_now)
        for i, b in enumerate((self.b_update, self.b_start, self.b_stop, self.b_restart)):
            b.grid(row=0, column=i, padx=4)

        mid = ttk.Frame(r, padding=(18, 6))
        mid.grid(row=1, column=0, sticky="nsew")
        mid.columnconfigure(0, weight=3)
        mid.columnconfigure(1, weight=2)

        info = ttk.LabelFrame(mid, text="Server", padding=12)
        info.grid(row=0, column=0, sticky="nsew", padx=(0, 10))
        info.columnconfigure(1, weight=1)
        self.rows = {}
        for i, (key, label) in enumerate([
                ("internet", "Internet address"), ("home", "Home address"), ("router", "Router"), ("firewall", "Firewall"),
                ("readings", "Waits stored"), ("history", "History"), ("model", "Forecast model"),
                ("updated", "Last update"), ("version", "Version"), ("updates", "Updates")]):
            ttk.Label(info, text=label, foreground=DIM).grid(row=i, column=0, sticky="nw", pady=3, padx=(0, 14))
            v = ttk.Label(info, text="…", wraplength=540, justify="left")
            v.grid(row=i, column=1, sticky="w", pady=3)
            self.rows[key] = v

        pair = ttk.LabelFrame(mid, text="Pair a device", padding=12)
        pair.grid(row=0, column=1, sticky="nsew")
        pair.columnconfigure(0, weight=1)
        self.person = tk.StringVar()
        self.pick = ttk.Combobox(pair, textvariable=self.person, state="readonly", width=18)
        self.pick.grid(row=0, column=0)
        self.pick.bind("<<ComboboxSelected>>", lambda e: self._draw_qr())
        self.canvas = tk.Canvas(pair, width=300, height=300, highlightthickness=0, bg="white")
        self.canvas.grid(row=1, column=0, pady=10)
        self.qr_note = ttk.Label(pair, text="", foreground=DIM, wraplength=300, justify="center")
        self.qr_note.grid(row=2, column=0)
        pb = ttk.Frame(pair)
        pb.grid(row=3, column=0, pady=(8, 0))
        ttk.Button(pb, text="Copy link", command=self._copy).grid(row=0, column=0, padx=3)
        ttk.Button(pb, text="Add person", command=self._add).grid(row=0, column=1, padx=3)
        ttk.Button(pb, text="New key", command=self._rekey).grid(row=0, column=2, padx=3)
        ttk.Button(pb, text="Remove", command=self._remove).grid(row=0, column=3, padx=3)

        low = ttk.Frame(r, padding=(18, 6, 18, 14))
        low.grid(row=2, column=0, sticky="nsew")
        low.columnconfigure(0, weight=3)
        low.columnconfigure(1, weight=2)
        low.rowconfigure(0, weight=1)
        dev = ttk.LabelFrame(low, text="Devices", padding=8)
        dev.grid(row=0, column=0, sticky="nsew", padx=(0, 10))
        dev.columnconfigure(0, weight=1)
        dev.rowconfigure(0, weight=1)
        cols = ("person", "device", "state", "doing", "address", "seen", "calls")
        self.devices = ttk.Treeview(dev, columns=cols, show="headings", height=6)
        for c, w, t in zip(cols, (80, 130, 90, 130, 120, 90, 50),
                           ("Person", "Device", "Status", "Last asked for", "Address", "Last seen", "Calls")):
            self.devices.heading(c, text=t)
            self.devices.column(c, width=w, anchor="w")
        self.devices.grid(row=0, column=0, sticky="nsew")
        act = ttk.LabelFrame(low, text="Activity", padding=8)
        act.grid(row=0, column=1, sticky="nsew")
        act.columnconfigure(0, weight=1)
        act.rowconfigure(0, weight=1)
        self.text = tk.Text(act, height=8, wrap="word", relief="flat", bg=self.bg, fg="#dddddd",
                            font=("Consolas", 9), state="disabled", borderwidth=0)
        self.text.grid(row=0, column=0, sticky="nsew")

    # Activity log

    def log(self, msg):
        line = time.strftime("%H:%M  ") + msg + "\n"
        print(line, end="", flush=True)

        def put():
            self.text.configure(state="normal")
            self.text.insert("end", line)
            self.text.see("end")
            self.text.configure(state="disabled")
        try:
            self.root.after(0, put)
        except RuntimeError:
            pass

    # Background work

    def _setup(self):
        try:
            if os.name == "nt" and getattr(sys, "frozen", False):
                self.installed = install(self.log)
                self.log("Ready. The server keeps running when this window is closed.")
        except NewerInstalled as e:
            self.log(f"Version {e} is already installed. Opening it instead of this older copy.")
            subprocess.Popen([str(target())], creationflags=NO_WINDOW, close_fds=True)
            self.root.after(1500, self.root.destroy)
        except Exception as e:  # noqa: BLE001 - shown in the window
            self.setup_error = str(e)
            self.log(f"Setup stopped: {e}")
        finally:
            self.busy = False

    def _act(self, what):
        if self.busy:
            return
        self.busy = True

        def work():
            try:
                if what in ("stop", "restart"):
                    self.log("Stopping the server")
                    stop()
                    time.sleep(2)
                if what in ("start", "restart"):
                    self.log("Starting the server")
                    start()
            except Exception as e:  # noqa: BLE001
                self.log(f"{what.capitalize()} didn't work: {e}")
            finally:
                self.busy = False
        threading.Thread(target=work, daemon=True).start()

    def _update_now(self):
        """Asks the running server to check GitHub now; it installs a newer release at once and restarts."""
        from . import updater
        try:
            updater.ask_now()
            self.asked_update = time.time()
            self.log("Asked the server to check for an update now")
            self.rows["updates"].configure(text="Checking GitHub now…", foreground=GOLD)
        except OSError as e:
            self.log(f"Update now didn't work: {e}")

    def _tick(self):
        self._refresh()
        self.root.after(4000, self._tick)

    def _reopen_if_newer(self, s):
        """The server updates itself in place; this window was opened from the older copy, so it reopens
        from the installed one instead of showing the old version."""
        from .updater import vtuple
        if self.selftest or getattr(self, "_reopening", False) or self.busy:
            return
        if not (os.name == "nt" and getattr(sys, "frozen", False)):
            return
        newer = s.get("installed_version") or "0"
        if vtuple(newer) <= vtuple(__version__) or not target().exists():
            return
        self._reopening = True
        self.log(f"The server updated itself to {newer}. Reopening this window from it.")
        try:
            subprocess.Popen([str(target())], creationflags=NO_WINDOW, close_fds=True)
            self.root.after(1500, self.root.destroy)
        except OSError as e:
            self.log(f"Couldn't reopen: {e}")

    def _refresh(self):
        def work():
            try:
                s = snapshot()
            except Exception as e:  # noqa: BLE001
                s = {"error": str(e)}
            self.root.after(0, lambda: self._show(s))
        threading.Thread(target=work, daemon=True).start()

    # Showing

    def _show(self, s):
        if "error" in s:
            self.rows["router"].configure(text=s["error"], foreground=ROSE)
            return
        self.snap = s
        self._reopen_if_newer(s)
        running = s["running"]
        if running:
            self.pill.configure(text="  Running  ", bg=MINT)
        elif self.busy or s.get("task") == "Running":
            self.pill.configure(text="  Starting…  ", bg=GOLD)
        else:
            self.pill.configure(text="  Stopped  ", bg=ROSE)
        self.b_start.state(["disabled"] if running or self.busy else ["!disabled"])
        self.b_stop.state(["!disabled"] if running and not self.busy else ["disabled"])
        self.b_restart.state(["disabled"] if self.busy else ["!disabled"])
        self.b_update.state(["!disabled"] if running and not self.busy else ["disabled"])

        port, net = s["port"], s.get("network") or {}
        ext = s.get("external_ip")
        open_ext = bool(ext and net.get("ok") and not is_private(ext))
        if running:
            where = f"at home on {s.get('lan_ip') or '?'}:{port}"
            if open_ext:
                where += f" and from anywhere on {ext}:{port}"
            n_now = sum(1 for c in s.get("clients") or [] if time.time() - (c.get("last") or 0) < 120)
            self.serving.configure(text=f"Serving {where}. {n_now} device{'s' if n_now != 1 else ''} connected now.",
                                   foreground=MINT)
        elif self.busy or s.get("task") == "Running":
            self.serving.configure(text="Starting the server…", foreground=GOLD)
        else:
            self.serving.configure(text="Stopped. Devices can't connect until you press Start.", foreground=ROSE)
        if s.get("cert_mismatch") and not self.busy and not getattr(self, "_cert_fix", False):
            self._cert_fix = True
            self.log("The running server had an older certificate than the one on disk. Restarting it.")
            self._act("restart")
        up = s.get("update") or {}
        ustate = up.get("state")
        asked = getattr(self, "asked_update", 0)
        if asked and (up.get("ts") or 0) < asked and time.time() - asked < 120:
            utext, ucol = "Checking GitHub now…", GOLD
        elif ustate == "checking":
            utext, ucol = "Checking GitHub now…", GOLD
        elif ustate == "current":
            utext, ucol = f"Up to date. Checks GitHub every 10 min (last {ago(up.get('ts'))}).", ""
        elif ustate in ("downloading", "installed"):
            utext, ucol = f"Updating to {up.get('latest')}…", GOLD
        elif ustate == "available":
            utext, ucol = f"Version {up.get('latest')} is out; the installed server picks it up.", GOLD
        elif ustate == "error":
            utext, ucol = f"Last check didn't work ({ago(up.get('ts'))}): {up.get('error')}", ROSE
        else:
            utext, ucol = "Checks GitHub for new versions a minute after the server starts, then every 10 min.", ""
        self.rows["updates"].configure(text=utext, foreground=ucol)
        if open_ext:
            self.rows["internet"].configure(text=f"{ext}:{port}", foreground="")
        elif ext and is_private(ext):
            self.rows["internet"].configure(
                text=f"The router's own internet address is private ({ext}), so it can't be reached from outside.",
                foreground=ROSE)
        else:
            self.rows["internet"].configure(text="Not open yet", foreground=ROSE)
        ips = s.get("lan_ips") or ([s["lan_ip"]] if s.get("lan_ip") else [])
        home = f"{ips[0]}:{port}" if ips else f"?:{port}"
        if len(ips) > 1:
            home += f"  (the code also gives {', '.join(ips[1:])}; ParkWait tries each)"
        self.rows["home"].configure(text=home)
        from . import firewall
        ftext, fok = firewall.describe(s.get("firewall"), port)
        self.rows["firewall"].configure(text=ftext, foreground="" if fok else ROSE)
        rtext = net.get("message") or "No answer from the router yet"
        if net and not net.get("ok") and running:
            tries = net.get("fails")
            nxt = net.get("next")
            left = int(nxt - time.time()) if nxt else None
            rtext += (f"\nTried {tries} time{'s' if tries != 1 else ''}" if tries else "\nTried") + f", last {ago(net.get('ts'))}"
            rtext += f"; trying again in {left} s." if left and left > 0 else "; trying again now."
        self.rows["router"].configure(text=rtext, foreground="" if net.get("ok") else ROSE)
        st = s.get("status") or {}
        if st:
            n = (st.get("readings") or {}).get("n") or 0
            by = ", ".join(f"{b['source']} {b['n']:,}" for b in st.get("by_source") or [])
            self.rows["readings"].configure(text=f"{n:,}" + (f"  ({by})" if by else ""))
            hist = [f"{h['what']}: {h['rows']:,}  {_day(h.get('first'))} to {_day(h.get('last'))}"
                    for h in st.get("history") or []]
            jobs_ = st.get("jobs") or {}
            if (jobs_.get("history") or {}).get("result") == "running":
                done = sum(1 for i in st.get("imports") or [] if i.get("status") == "ok")
                hist.append(f"Downloading history now: {done} of 16 TouringPlans files stored so far, then weather. "
                            "It's kept here, so later starts and updates skip what's stored.")
            elif not hist and not st.get("counted"):
                hist.append("Counting what's stored…")
            self.rows["history"].configure(text="\n".join(hist) or "None yet")
            m = st.get("model") or {}
            mae = m.get("holdout_mae")
            hour = ((st.get("model_info") or {}).get("same_day_miss") or {}).get("60") or {}
            self.rows["model"].configure(
                text=(f"{m.get('device', '')}" + (f", today's forecast misses by {mae:.1f} min on average" if mae else "")
                      + (f", an hour ahead from the live wait {hour['miss']:.1f} min" if hour.get("miss") else ""))
                if m else "Not trained yet")
            jobs = st.get("jobs") or {}
            last = max((j.get("ts") or 0 for j in jobs.values()), default=0)
            bad = sorted(k for k, j in jobs.items() if not j.get("ok"))
            self.rows["updated"].configure(text=ago(last) + (f"  (not working: {', '.join(bad)})" if bad else ""),
                                           foreground=ROSE if bad else "")
            server_v = st.get("version", __version__)
            self.rows["version"].configure(text=server_v)
            self.root.title(f"Park Pulse Server {server_v}")
        else:
            for k in ("readings", "history", "model", "updated"):
                self.rows[k].configure(text="Waiting for the server" if not running else "…", foreground="")
            running_v = (s.get("update") or {}).get("running") if running else None
            self.rows["version"].configure(text=running_v or __version__)

        names = list((s.get("people") or {}).keys())
        if list(self.pick["values"]) != names:
            self.pick["values"] = names
        if self.person.get() not in names:
            self.person.set(names[0] if names else "")
        self._draw_qr()

        self.devices.delete(*self.devices.get_children())
        for c in sorted(s.get("clients") or [], key=lambda c: -(c.get("last") or 0)):
            if c.get("person") in names:
                recent = time.time() - (c.get("last") or 0) < 120
                self.devices.insert("", "end", values=(c["person"], c.get("device") or "",
                                                        "Connected" if recent else "Idle", doing(c.get("path")),
                                                        c.get("ip"), ago(c.get("last")), c.get("count", 0)))
        if self.selftest and running and st and self.qr_payload and not getattr(self, "_tested", False):
            self._tested = True
            self.root.after(8000, self._finish_selftest)

    def _draw_qr(self):
        s = self.snap
        name = self.person.get()
        people = s.get("people") or {}
        if not name or name not in people or not s.get("fingerprint"):
            return
        payload = pairing_link(name, people[name]["token"], s["fingerprint"], s.get("external_ip"),
                               s.get("lan_ips") or s.get("lan_ip"), s.get("port"))
        if payload == self.qr_payload:
            return
        self.qr_payload = payload
        import segno
        m = segno.make(payload, error="m").matrix
        cell = 300 / (len(m) + 8)
        c = self.canvas
        c.delete("all")
        for y, row in enumerate(m):
            for x, on in enumerate(row):
                if on:
                    c.create_rectangle((x + 4) * cell, (y + 4) * cell, (x + 5) * cell, (y + 5) * cell,
                                       fill="black", outline="black")
        where = "anywhere" if "host=" in payload else "on your home network only, until the router opens the port"
        self.qr_note.configure(text=f"Scan with the iPhone Camera or in Park Pulse's settings. {name}'s key, works {where}."
                                    f"\nCertificate ID {s['fingerprint'][:8]}")

    # Buttons

    def _copy(self):
        if self.qr_payload:
            self.root.clipboard_clear()
            self.root.clipboard_append(self.qr_payload)
            self.log(f"Copied {self.person.get()}'s pairing link")

    def _add(self):
        from tkinter import simpledialog
        from . import keys
        name = (simpledialog.askstring("Add person", "Name", parent=self.root) or "").strip()
        if not name:
            return
        if name in keys.load():
            self.log(f"{name} already has a key")
            return
        keys.add(name)
        self.person.set(name)
        self.log(f"Made a key for {name}")
        self._refresh()

    def _rekey(self):
        from tkinter import messagebox
        from . import keys
        name = self.person.get()
        if not name or not messagebox.askyesno(
                "New key", f"Make a new key for {name}? Their devices stop working until they scan the new code.",
                parent=self.root):
            return
        keys.add(name)
        self.log(f"New key for {name}. The old one stopped working.")
        self._refresh()

    def _remove(self):
        from tkinter import messagebox
        from . import keys
        name = self.person.get()
        if not name:
            return
        if name == "owner":
            messagebox.showinfo("Remove", "Your own key can't be removed. New key replaces it.", parent=self.root)
            return
        if messagebox.askyesno("Remove", f"Remove {name}'s key? Their devices stop working at once.", parent=self.root):
            keys.revoke(name)
            self.log(f"Removed {name}'s key")
            self.person.set("")
            self._refresh()

    # Check run on GitHub's Windows machine: records what the window shows, then closes.

    def _finish_selftest(self):
        if getattr(self, "_done", False):
            return
        self._done = True
        s = self.snap or {}
        out = {
            "running": s.get("running"), "task": s.get("task"), "people": sorted((s.get("people") or {}).keys()),
            "qr_start": self.qr_payload.split("key=")[0], "qr_has_lan": "lan=" in self.qr_payload,
            "qr_lans": self.qr_payload.count("lan="), "home": self.rows["home"].cget("text"),
            "firewall": self.rows["firewall"].cget("text"), "version_row": self.rows["version"].cget("text"),
            "update_button": str(self.b_update.cget("text")),
            "readings": ((s.get("status") or {}).get("readings") or {}).get("n"),
            "setup_error": self.setup_error, "installed_changed": self.installed,
            "cert_mismatch": s.get("cert_mismatch"), "qr_cert": (s.get("fingerprint") or "")[:8],
            "serving": self.serving.cget("text"), "updates": self.rows["updates"].cget("text"),
            "log": self.text.get("1.0", "end").strip().splitlines(),
        }
        Path(self.selftest).write_text(json.dumps(out, indent=2), encoding="utf-8")
        self.root.after(20_000, self.root.destroy)

    def run(self):
        self.root.mainloop()


def gui():
    Window(selftest=os.environ.get("PARKWAIT_SELFTEST")).run()


def _streams(serve):
    """A windowed .exe has no console: its output goes to a file in the data folder."""
    if sys.stdout is not None and sys.stderr is not None:
        return
    path = os.environ.get("PARKWAIT_STDOUT")
    if not path:
        from .config import data_dir
        p = data_dir() / ("server.log" if serve else "app.log")
        try:
            if p.exists() and p.stat().st_size > 10 << 20:
                p.replace(p.with_suffix(".old.log"))
        except OSError:
            pass
        path = str(p)
    f = open(path, "a", encoding="utf-8", buffering=1)  # noqa: SIM115 - lives as long as the process
    sys.stdout = sys.stdout or f
    sys.stderr = sys.stderr or f


def run():
    """Entry point for the .exe: no arguments opens the window; --serve runs the server (the start-up task)."""
    args = sys.argv[1:]
    _streams(args[:1] == ["--serve"])
    if not args:
        gui()
        return
    if args[:1] == ["--serve"]:
        sys.argv = [sys.argv[0]]
    from .__main__ import main
    main()
