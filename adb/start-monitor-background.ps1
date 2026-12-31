# Starts phone bridge and laptop agent silently (used by Startup folder shortcut and installer).
param(
  [string]$Root = (Join-Path $env:LOCALAPPDATA 'AI-Monitor-Kit')
)
$ErrorActionPreference = 'SilentlyContinue'
$cacheDir = Join-Path $Root 'cache'
New-Item -ItemType Directory -Force -Path $cacheDir | Out-Null

$adb = Join-Path $cacheDir 'platform-tools\adb.exe'
if (-not (Test-Path $adb)) {
  $found = Get-ChildItem -Path $cacheDir -Recurse -Filter adb.exe -ErrorAction SilentlyContinue | Select-Object -First 1
  if ($found) { $adb = $found.FullName } else { $adb = 'adb' }
}
try { & $adb forward --remove tcp:8767 2>$null | Out-Null } catch {}

$tokenFile = Join-Path $cacheDir 'phone-token.txt'
$token = ''
if (Test-Path $tokenFile) { $token = (Get-Content $tokenFile -Raw).Trim() }
$hostExe = (Get-Process -Id $PID).Path
if (-not $hostExe) { $hostExe = 'powershell.exe' }

function Test-PortOpen([int]$p) {
  $c = New-Object System.Net.Sockets.TcpClient
  try {
    $r = $c.BeginConnect('127.0.0.1', $p, $null, $null)
    $ok = $r.AsyncWaitHandle.WaitOne(600)
    if ($ok) { $c.EndConnect($r); return $true }
    return $false
  } catch { return $false } finally { $c.Close() }
}

if (-not (Test-PortOpen 8767)) {
  $bp = Join-Path $Root 'phone-bridge.ps1'
  if (Test-Path $bp) {
    $a = '-NoProfile -ExecutionPolicy Bypass -File "' + $bp + '" -AdbPath "' + $adb + '" -Port 8767 -Token ' + $token + ' -OutputDir "' + $Root + '"'
    $p = Start-Process -FilePath $hostExe -ArgumentList $a -WorkingDirectory $Root -WindowStyle Hidden -RedirectStandardOutput (Join-Path $cacheDir 'bg-8767.out.log') -RedirectStandardError (Join-Path $cacheDir 'bg-8767.err.log') -PassThru
    if ($p) { [IO.File]::WriteAllText((Join-Path $cacheDir 'phone-bridge.pid'), [string]$p.Id) }
  }
}

$la = Join-Path $Root 'agent-windows.ps1'
if ($la -and (Test-Path $la) -and -not (Test-PortOpen 8766)) {
  $a2 = '-NoProfile -ExecutionPolicy Bypass -File "' + $la + '" -DeviceId laptop-win -Port 8766 -OutputDir "' + $Root + '"'
  $p2 = Start-Process -FilePath $hostExe -ArgumentList $a2 -WorkingDirectory $Root -WindowStyle Hidden -RedirectStandardOutput (Join-Path $cacheDir 'bg-8766.out.log') -RedirectStandardError (Join-Path $cacheDir 'bg-8766.err.log') -PassThru
  if ($p2) { [IO.File]::WriteAllText((Join-Path $cacheDir 'laptop-agent.pid'), [string]$p2.Id) }
}
