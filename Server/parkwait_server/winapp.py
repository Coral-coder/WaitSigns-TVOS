"""What ParkWaitServer.exe does when it's double-clicked on Windows.

It copies itself to %ProgramData%\\ParkWaitServer, sets itself to start with Windows (as a background task that
restarts if it stops), opens the port in Windows Firewall, starts the server, then shows the address and keys.
Run again at any time to see them; it updates the installed copy if this one is newer.
"""
import json
import os
import shutil
import subprocess
import sys
import time
from pathlib import Path

from . import __version__

TASK = "ParkWait Server"


def _ps(script):
    r = subprocess.run(["powershell.exe", "-NoProfile", "-ExecutionPolicy", "Bypass", "-Command", script],
                       capture_output=True, text=True)
    if r.returncode != 0:
        raise RuntimeError((r.stderr or r.stdout).strip()[:500])
    return r.stdout


def _step(msg):
    print(f"  {msg}", flush=True)


def install_and_show():
    from . import keys, tls
    from .config import Config, data_dir

    print(f"ParkWait server {__version__}\n", flush=True)
    root = Path(os.environ.get("ProgramData", r"C:\ProgramData")) / "ParkWaitServer"
    root.mkdir(parents=True, exist_ok=True)
    target = root / "ParkWaitServer.exe"
    me = Path(sys.executable).resolve()

    _step("Stopping the running copy, if any")
    subprocess.run(["schtasks", "/End", "/TN", TASK], capture_output=True)
    time.sleep(2)
    if me != target.resolve():
        _step(f"Copying to {target}")
        for _ in range(10):
            try:
                shutil.copy2(me, target)
                break
            except PermissionError:
                time.sleep(1)
        else:
            raise RuntimeError(f"Couldn't replace {target}; it's still in use.")

    _step("Making keys and the certificate")
    cfg = Config.load()
    keys.ensure("owner", cfg.token)
    if "partner" not in keys.load():
        keys.add("partner")
    fp = tls.fingerprint()

    _step("Setting it to start with Windows")
    exe = str(target).replace("'", "''")
    data = str(data_dir()).replace("'", "''")
    _ps(f"""
$a = New-ScheduledTaskAction -Execute '{exe}' -Argument '--serve' -WorkingDirectory '{data}'
$t = New-ScheduledTaskTrigger -AtStartup
$s = New-ScheduledTaskSettingsSet -RestartCount 999 -RestartInterval (New-TimeSpan -Minutes 1) -ExecutionTimeLimit ([TimeSpan]::Zero) -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
$p = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -RunLevel Highest
Register-ScheduledTask -TaskName '{TASK}' -Action $a -Trigger $t -Settings $s -Principal $p -Force | Out-Null
""")

    _step(f"Opening port {cfg.port} in Windows Firewall")
    _ps(f"""
Get-NetFirewallRule -DisplayName '{TASK}' -ErrorAction SilentlyContinue | Remove-NetFirewallRule
New-NetFirewallRule -DisplayName '{TASK}' -Direction Inbound -Program '{exe}' -Protocol TCP -LocalPort {cfg.port} -Action Allow | Out-Null
""")

    _step("Starting the server")
    net_file = data_dir() / "network.json"
    started = time.time()
    if net_file.exists():
        net_file.unlink()
    subprocess.run(["schtasks", "/Run", "/TN", TASK], capture_output=True, check=True)

    _step("Waiting for the router to open the port (up to a minute)")
    net = None
    while time.time() - started < 75:
        if net_file.exists():
            try:
                net = json.loads(net_file.read_text(encoding="utf-8"))
                break
            except ValueError:
                pass
        time.sleep(2)

    print("", flush=True)
    if net and net.get("ok"):
        ip = net.get("external_ip") or "<your public IP>"
        print(f"Router: {net.get('message')}")
        print(f"Address for ParkWait: {ip}:{cfg.port}")
    elif net:
        print(f"Router: {net.get('message')}")
        print(f"Port {cfg.port} isn't open on the router yet. The server keeps trying every 2 minutes.")
    else:
        print("Router: no answer yet. The server keeps trying every 2 minutes.")
    print("")
    for name, k in keys.load().items():
        print(f"Key for {name}: {keys.pairing(k['token'], fp)}")
    print("\nThe server runs in the background and starts with Windows. This window can be closed.")
    input("Press Enter to close.")


def run():
    """Entry point for the .exe."""
    if len(sys.argv) == 1 and os.name == "nt":
        try:
            install_and_show()
        except Exception as e:  # noqa: BLE001 - shown to the person, then the window waits
            print(f"\nStopped: {e}", flush=True)
            input("Press Enter to close.")
        return
    if sys.argv[1:2] == ["--serve"]:
        sys.argv = [sys.argv[0]]
    from .__main__ import main
    main()
