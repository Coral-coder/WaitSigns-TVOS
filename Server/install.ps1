# ParkWait home server for Windows. Run in an admin PowerShell from this folder:
#   powershell -ExecutionPolicy Bypass -File .\install.ps1
$ErrorActionPreference = "Stop"
$root = Join-Path $env:ProgramData "ParkWaitServer"
$app = Join-Path $root "app"
$venv = Join-Path $root "venv"
$data = Join-Path $root "data"
$port = 8737

if (-not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    throw "Run this from an admin PowerShell."
}
New-Item -ItemType Directory -Force -Path $app, $data | Out-Null
Copy-Item -Recurse -Force (Join-Path $PSScriptRoot "parkwait_server") $app
Copy-Item -Force (Join-Path $PSScriptRoot "requirements.txt") $root

$py = (Get-Command py -ErrorAction SilentlyContinue)
if ($py) { & py -3 -m venv $venv } else { & python -m venv $venv }
$vpy = Join-Path $venv "Scripts\python.exe"
& $vpy -m pip install --upgrade pip | Out-Null
& $vpy -m pip install -r (Join-Path $root "requirements.txt")

# PyTorch: a CUDA build when an NVIDIA GPU is present, otherwise the CPU build.
$gpu = $null
try { $gpu = (& nvidia-smi --query-gpu=name --format=csv,noheader 2>$null) } catch {}
$torchOk = $false
if ($gpu) {
    foreach ($cu in "cu130", "cu129", "cu128", "cu126") {
        & $vpy -m pip install torch --index-url "https://download.pytorch.org/whl/$cu" 2>$null
        if ($LASTEXITCODE -eq 0) {
            $cuda = & $vpy -c "import torch;print(torch.cuda.is_available())"
            if ($cuda -eq "True") { $torchOk = $true; Write-Host "PyTorch $cu on $gpu"; break }
            & $vpy -m pip uninstall -y torch | Out-Null
        }
    }
}
if (-not $torchOk) {
    & $vpy -m pip install torch --index-url "https://download.pytorch.org/whl/cpu"
    Write-Host "PyTorch CPU build (no working NVIDIA GPU found)"
}

# Start with Windows and restart if it stops.
$pyw = Join-Path $venv "Scripts\pythonw.exe"
$action = New-ScheduledTaskAction -Execute "cmd.exe" -Argument "/c set PARKWAIT_DATA=$data&& `"$pyw`" -m parkwait_server" -WorkingDirectory $app
$trigger = New-ScheduledTaskTrigger -AtStartup
$settings = New-ScheduledTaskSettingsSet -RestartCount 999 -RestartInterval (New-TimeSpan -Minutes 1) -ExecutionTimeLimit ([TimeSpan]::Zero) -StartWhenAvailable
$principal = New-ScheduledTaskPrincipal -UserId "SYSTEM" -RunLevel Highest
Register-ScheduledTask -TaskName "ParkWait Server" -Action $action -Trigger $trigger -Settings $settings -Principal $principal -Force | Out-Null

# Reachable from Tailscale addresses only.
Get-NetFirewallRule -DisplayName "ParkWait Server" -ErrorAction SilentlyContinue | Remove-NetFirewallRule
New-NetFirewallRule -DisplayName "ParkWait Server" -Direction Inbound -Protocol TCP -LocalPort $port -RemoteAddress 100.64.0.0/10 -Action Allow | Out-Null

Start-ScheduledTask -TaskName "ParkWait Server"
Start-Sleep -Seconds 8
$token = Get-Content (Join-Path $data "token.txt")
$ts = $null
try { $ts = (& tailscale ip -4 2>$null | Select-Object -First 1) } catch {}
Write-Host ""
Write-Host "Server address: http://$(if ($ts) { $ts } else { '<this PC Tailscale address>' }):$port"
Write-Host "Token: $token"
