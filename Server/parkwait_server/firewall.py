"""Keeps the Windows Firewall rule for the server right, from the server itself (it runs as SYSTEM), so an update
or a changed network type never leaves phones on the home network shut out.

The rule allows the installed ParkWaitServer.exe on the server's TCP port on every network type (Domain, Private,
Public). Block rules Windows made for that same .exe (when its "allow access" prompt was closed) are removed, because
a block rule wins over an allow rule. What it found is written to data\\firewall.json for the window.
"""
import json
import os
import subprocess

RULE = "ParkWait Server"
NO_WINDOW = 0x08000000 if os.name == "nt" else 0


def script(exe, port):
    q = str(exe).replace("'", "''")
    return f"""
$ErrorActionPreference = 'Stop'
$exe = '{q}'; $port = '{int(port)}'; $name = '{RULE}'
$fixed = $false
$r = @(Get-NetFirewallRule -DisplayName $name -ErrorAction SilentlyContinue)
$good = $false
if ($r.Count -eq 1) {{
  $app = $r[0] | Get-NetFirewallApplicationFilter
  $pf = $r[0] | Get-NetFirewallPortFilter
  $good = ("$($r[0].Enabled)" -eq 'True') -and ("$($r[0].Action)" -eq 'Allow') -and ("$($r[0].Direction)" -eq 'Inbound') -and
          ("$($r[0].Profile)" -eq 'Any') -and ($app.Program -eq $exe) -and ("$($pf.Protocol)" -eq 'TCP') -and ("$($pf.LocalPort)" -eq $port)
}}
if (-not $good) {{
  $r | Remove-NetFirewallRule -ErrorAction SilentlyContinue
  New-NetFirewallRule -DisplayName $name -Direction Inbound -Program $exe -Protocol TCP -LocalPort $port -Action Allow -Profile Any | Out-Null
  $fixed = $true
}}
$blocks = @(Get-NetFirewallApplicationFilter -Program $exe -ErrorAction SilentlyContinue | Get-NetFirewallRule -ErrorAction SilentlyContinue |
  Where-Object {{ "$($_.Direction)" -eq 'Inbound' -and "$($_.Action)" -eq 'Block' }})
$removed = $blocks.Count
if ($removed) {{ $blocks | Remove-NetFirewallRule }}
$shut = @(Get-NetFirewallProfile | Where-Object {{ "$($_.Enabled)" -eq 'True' -and "$($_.AllowInboundRules)" -eq 'False' }} | ForEach-Object {{ "$($_.Name)" }})
$nets = @(Get-NetConnectionProfile -ErrorAction SilentlyContinue | ForEach-Object {{ "$($_.InterfaceAlias): $($_.NetworkCategory)" }})
[pscustomobject]@{{ ok = $true; fixed = $fixed; removed_blocks = $removed; shut_profiles = $shut; networks = $nets }} | ConvertTo-Json -Compress
"""


def ensure(exe, port):
    """Runs the check. Returns what it found and writes it to data\\firewall.json."""
    import time
    from .config import data_dir
    out = {"ok": False, "ts": int(time.time())}
    try:
        r = subprocess.run(["powershell.exe", "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass",
                            "-Command", script(exe, port)],
                           stdin=subprocess.DEVNULL, capture_output=True, text=True, creationflags=NO_WINDOW,
                           timeout=120)
        text = (r.stdout or "").strip().splitlines()
        if r.returncode == 0 and text:
            out.update(json.loads(text[-1]))
            out["ts"] = int(time.time())
        else:
            out["error"] = ((r.stderr or r.stdout) or f"exit {r.returncode}").strip()[:300]
    except Exception as e:  # noqa: BLE001 - shown in the window
        out["error"] = str(e)[:300]
    try:
        (data_dir() / "firewall.json").write_text(json.dumps(out), encoding="utf-8")
    except OSError:
        pass
    return out


def read():
    from .config import data_dir
    try:
        return json.loads((data_dir() / "firewall.json").read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return None


def describe(st, port):
    """One line for the window."""
    if not st:
        return "Not checked yet", False
    if not st.get("ok"):
        return f"Couldn't check: {st.get('error')}", False
    shut = st.get("shut_profiles") or []
    nets = st.get("networks") or []
    if shut:
        return (f"Windows is set to block all incoming connections on {', '.join(shut)} networks, which overrides "
                f"ParkWait's rule. This PC's networks: {', '.join(nets) or 'unknown'}."), False
    text = f"Port {port} open for ParkWait on every network type"
    if st.get("removed_blocks"):
        text += f"; removed {st['removed_blocks']} Windows block rule(s) for ParkWait"
    return text + (f". Networks: {', '.join(nets)}" if nets else ""), True
