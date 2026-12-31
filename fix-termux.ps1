$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'
try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch {}

$Root = Join-Path $env:LOCALAPPDATA 'AI-Monitor-Kit'
if (-not $env:LOCALAPPDATA) { $Root = Join-Path $HOME 'AI-Monitor-Kit' }
$Adb = Join-Path $Root 'cache\platform-tools\adb.exe'
if (-not (Test-Path $Adb)) { $Adb = 'adb' }
$utf8 = [System.Text.UTF8Encoding]::new($false)
$LogFile = Join-Path $env:USERPROFILE 'Desktop\AI-Monitor-termux.log'
if (-not (Test-Path (Join-Path $env:USERPROFILE 'Desktop'))) { $LogFile = Join-Path $Root 'AI-Monitor-termux.log' }
$Script:ExitCode = 0

function Say($msg, $color = 'Gray') {
  $line = '[{0}] {1}' -f (Get-Date -Format 'HH:mm:ss'), $msg
  Write-Host $line -ForegroundColor $color
  try { [IO.File]::AppendAllText($LogFile, $line + "`r`n", [Text.Encoding]::UTF8) } catch {}
}

function Test-Health([string]$BaseUrl, [string]$Token) {
  try {
    $r = Invoke-RestMethod -UseBasicParsing -Uri ($BaseUrl + '/health') -Headers @{Authorization = "Bearer $Token"} -TimeoutSec 3 -ErrorAction Stop
    return ($r.id -eq 'phone-main' -or $r.id -eq 'phone')
  } catch { return $false }
}

function Start-HiddenProc([string]$FilePath, [string]$ArgLine, [string]$WorkDir) {
  $sp = @{ FilePath = $FilePath; ArgumentList = $ArgLine; WorkingDirectory = $WorkDir; PassThru = $true }
  if ($env:OS -eq 'Windows_NT') { $sp.WindowStyle = 'Hidden' }
  return Start-Process @sp
}

try {
  Say '===============================================================' 'Green'
  Say ' FIX TERMUX START (Samsung / USB) - no keyboard typing needed first' 'Green'
  Say (" Log file: " + $LogFile) 'Yellow'
  Say '===============================================================' 'Green'

  if (-not (Test-Path (Join-Path $Root 'agent.py'))) { throw "agent.py not found in $Root" }
  if (-not (Test-Path (Join-Path $Root 'agent-windows.ps1'))) { throw "agent-windows.ps1 not found in $Root" }

  # Screen keep-awake during install
  & $Adb shell settings put system screen_off_timeout 1800000 2>$null | Out-Null
  & $Adb shell svc power stayon true 2>$null | Out-Null
  & $Adb shell input keyevent KEYCODE_WAKEUP 2>$null | Out-Null
  & $Adb shell input keyevent 82 2>$null | Out-Null
  & $Adb shell am start -n com.termux/.app.TermuxActivity 2>$null | Out-Null
  Start-Sleep -Seconds 2

  # Print Termux version info
  $pkgDump = (& $Adb shell dumpsys package com.termux 2>$null | Select-String -Pattern 'versionName=|versionCode=' | Select-Object -First 3) -join ' ; '
  Say ("Termux package info: " + $pkgDump) 'DarkGray'

  $Token = ([guid]::NewGuid().ToString('N') + [guid]::NewGuid().ToString('N')).Substring(0, 40)
  $base64 = [Convert]::ToBase64String([IO.File]::ReadAllBytes((Join-Path $Root 'agent.py')))

  $startShLines = @(
    '#!/usr/bin/env sh',
    'cd "$HOME/ai-monitor-phone"',
    '. ./phone-token.sh',
    'export MONITOR_TOKEN',
    'termux-wake-lock >/dev/null 2>&1 || true',
    'while true; do',
    '  python ./agent.py --device-id phone-main --device-type phone --name "Phone Android" --host 0.0.0.0 --port 8767',
    '  sleep 3',
    'done'
  ) -join "`n"
  $startB64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($startShLines + "`n"))
  $setupLines = @(
    'mkdir -p "$HOME/ai-monitor-phone"',
    '/system/bin/log -p i -t AIMON "STEP1: writing agent.py"',
    "echo '$base64' | base64 -d > `"`$HOME/ai-monitor-phone/agent.py`"",
    "echo '$startB64' | base64 -d > `"`$HOME/ai-monitor-phone/start-phone.sh`"",
    ('umask 077; echo "MONITOR_TOKEN=''' + $Token + '''" > "$HOME/ai-monitor-phone/phone-token.sh"; chmod 600 "$HOME/ai-monitor-phone/phone-token.sh"'),
    'chmod 700 "$HOME/ai-monitor-phone/start-phone.sh"',
    '/system/bin/log -p i -t AIMON "STEP2: checking python"',
    'export DEBIAN_FRONTEND=noninteractive',
    'if ! command -v python >/dev/null 2>&1; then',
    '  pkg update -y </dev/null || true',
    '  pkg install -y python </dev/null || { sleep 5; pkg update -y </dev/null || true; pkg install -y python </dev/null; }',
    'fi',
    'if ! command -v python >/dev/null 2>&1; then /system/bin/log -p i -t AIMON "FAIL: python install failed"; exit 1; fi',
    '/system/bin/log -p i -t AIMON "STEP3: starting agent loop"',
    'exec sh "$HOME/ai-monitor-phone/start-phone.sh"'
  ) -join "`n"

  $setupB64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($setupLines))
  $stdinCmd = 'echo ' + $setupB64 + '|base64 -d|sh'

  & $Adb logcat -c 2>$null | Out-Null

  # Method A1: RUN_COMMAND intent via background service with stdin script
  Say 'Method A: trying direct RUN_COMMAND intent in Termux (no typing, works with screen off)...' 'Cyan'
  & $Adb shell am startservice --user 0 -n com.termux/com.termux.app.RunCommandService -a com.termux.RUN_COMMAND --es com.termux.RUN_COMMAND_PATH /data/data/com.termux/files/usr/bin/sh --es com.termux.RUN_COMMAND_STDIN $stdinCmd --ez com.termux.RUN_COMMAND_BACKGROUND true 2>&1 | ForEach-Object { Say ([string]$_) 'DarkGray' }

  $started = $false
  $phoneOk = $false
  $lastCount = 0
  $p1Deadline = (Get-Date).AddSeconds(25)
  while ((Get-Date) -lt $p1Deadline) {
    & $Adb forward tcp:8767 tcp:8767 2>$null | Out-Null
    if (Test-Health 'http://127.0.0.1:8767' $Token) { $phoneOk = $true; break }
    $logs = (& $Adb logcat -d -s AIMON 2>$null) -join "`n"
    $cnt = ([regex]::Matches($logs, 'STEP|FAIL')).Count
    if ($cnt -gt $lastCount) {
      $lines = $logs -split "`n" | Where-Object { $_ -match 'AIMON' } | Select-Object -Last 4
      foreach ($l in $lines) { Say ('  phone logcat: ' + $l) 'DarkGray' }
      $lastCount = $cnt
      if ($logs -match 'STEP1') { $started = $true }
      if ($logs -match 'FAIL:') { break }
    }
    Start-Sleep -Seconds 2
  }

  # Method A2 fallback: foreground service start (am start-foreground-service)
  if (-not $started -and -not $phoneOk) {
    Say 'RUN_COMMAND via startservice gave no signal, trying start-foreground-service...' 'Yellow'
    & $Adb shell am start-foreground-service --user 0 -n com.termux/com.termux.app.RunCommandService -a com.termux.RUN_COMMAND --es com.termux.RUN_COMMAND_PATH /data/data/com.termux/files/usr/bin/sh --es com.termux.RUN_COMMAND_STDIN $stdinCmd --ez com.termux.RUN_COMMAND_BACKGROUND true 2>&1 | ForEach-Object { Say ([string]$_) 'DarkGray' }
    $p2Deadline = (Get-Date).AddSeconds(20)
    while ((Get-Date) -lt $p2Deadline -and -not $started) {
      $logs = (& $Adb logcat -d -s AIMON 2>$null) -join "`n"
      if ($logs -match 'STEP1') { $started = $true }
      Start-Sleep -Seconds 2
    }
  }

  # Method B fallback: keyboard typing with keep-awake screen (works even without allow-external-apps)
  if (-not $started -and -not $phoneOk) {
    Say 'Method B: RUN_COMMAND blocked (allow-external-apps / permission). Using screen-awake keyboard input...' 'Yellow'
    # Also write files via /sdcard so original s.sh can read them if storage is granted
    & $Adb push (Join-Path $Root 'agent.py') /sdcard/Download/agent.py 2>$null | Out-Null
    & $Adb push (Join-Path $Root 'setup-phone-usb.sh') /sdcard/Download/s.sh 2>$null | Out-Null
    $tmpT = Join-Path $Root 'cache\t.txt'; [IO.File]::WriteAllText($tmpT, $Token + "`n", $utf8)
    & $Adb push $tmpT /sdcard/Download/t.txt 2>$null | Out-Null
    Remove-Item $tmpT -Force -ErrorAction SilentlyContinue

    $bDeadline = (Get-Date).AddMinutes(7)
    $nextType = Get-Date
    while ((Get-Date) -lt $bDeadline) {
      & $Adb forward tcp:8767 tcp:8767 2>$null | Out-Null
      & $Adb shell settings put system screen_off_timeout 1800000 2>$null | Out-Null
      if (Test-Health 'http://127.0.0.1:8767' $Token) { $phoneOk = $true; break }
      $tcheck = ((& $Adb shell 'if [ -f /sdcard/Download/t.txt ]; then echo YES; else echo NO; fi' 2>$null) -join '').Trim()
      if ($tcheck -eq 'NO') { $started = $true }
      if ($tcheck -eq 'YES' -and (Get-Date) -ge $nextType) {
        & $Adb shell am start -n com.termux/.app.TermuxActivity 2>$null | Out-Null
        Start-Sleep -Seconds 2
        & $Adb shell input keyevent KEYCODE_MOVE_END 2>$null | Out-Null
        # Send DEL one by one (safe on Samsung input binary)
        for ($i = 0; $i -lt 15; $i++) { & $Adb shell input keyevent 67 2>$null | Out-Null }
        & $Adb shell input text 'sh%s/sdcard/Download/s.sh' 2>$null | Out-Null
        & $Adb shell input keyevent 66 2>$null | Out-Null
        Say 'Typed command into Termux via ADB input (watch Termux screen on phone)...' 'Cyan'
        $nextType = (Get-Date).AddSeconds(30)
      } elseif ($tcheck -eq 'NO' -and ((Get-Date) - $nextType).TotalSeconds -gt 10) {
        Say 'Script on phone started. Installing Python / running agent...' 'Cyan'
        $nextType = (Get-Date).AddSeconds(25)
      }
      Start-Sleep -Seconds 4
    }
  }

  # If Method A started script, wait for health up to 6 minutes and stream AIMON logs
  if ($started -and -not $phoneOk) {
    Say 'Script is running inside Termux. Streaming progress logs...' 'Green'
    $hDeadline = (Get-Date).AddMinutes(6)
    while ((Get-Date) -lt $hDeadline -and -not $phoneOk) {
      & $Adb forward tcp:8767 tcp:8767 2>$null | Out-Null
      if (Test-Health 'http://127.0.0.1:8767' $Token) { $phoneOk = $true; break }
      $logs = (& $Adb logcat -d -s AIMON 2>$null) -join "`n"
      $cnt = ([regex]::Matches($logs, 'AIMON')).Count
      if ($cnt -gt $lastCount) {
        $lines = $logs -split "`n" | Where-Object { $_ -match 'AIMON' } | Select-Object -Last ([Math]::Min(4, $cnt - $lastCount))
        foreach ($l in $lines) { Say ('  phone logcat: ' + $l.Trim()) 'Cyan' }
        $lastCount = $cnt
      }
      if ($logs -match 'FAIL:') { Say 'Termux reported Python install failure (check internet on phone / Termux repositories).' 'Red'; break }
      Start-Sleep -Seconds 4
    }
  }

  if (-not $phoneOk) {
    Say 'Agent on phone did not answer yet. Recent Android logs mentioning termux:' 'Yellow'
    $tl = (& $Adb logcat -d -t 120 2>$null | Select-String -Pattern 'termux|AIMON' | Select-Object -Last 15) -join "`n"
    Say $tl 'DarkGray'
    throw 'Phone agent not reachable on 127.0.0.1:8767 within time limit. Send photo of this screen.'
  }

  Say 'PHONE AGENT IS ONLINE! Configuring laptop agent and dashboard...' 'Green'
  & $Adb forward tcp:8767 tcp:8767 2>$null | Out-Null

  # Keepalive
  $cacheDir = Join-Path $Root 'cache'
  New-Item -ItemType Directory -Force $cacheDir | Out-Null
  $stopFlag = Join-Path $cacheDir 'keepalive.stop'
  Remove-Item $stopFlag -Force -ErrorAction SilentlyContinue
  $hostExe = (Get-Process -Id $PID).Path
  $kaScript = Join-Path $Root 'usb-keepalive.ps1'
  if (Test-Path $kaScript) {
    $kaArgs = '-NoProfile -ExecutionPolicy Bypass -File "' + $kaScript + '" -AdbPath "' + $Adb + '" -Port 8767 -FlagFile "' + $stopFlag + '"'
    $kaProc = Start-HiddenProc $hostExe $kaArgs $Root
    [IO.File]::WriteAllText((Join-Path $cacheDir 'keepalive.pid'), [string]$kaProc.Id, $utf8)
  }

  # Laptop agent (no admin needed, TcpListener on 8766)
  $laptopPidFile = Join-Path $cacheDir 'laptop-agent.pid'
  if (Test-Path $laptopPidFile) { try { Stop-Process -Id ([int](Get-Content $laptopPidFile -Raw).Trim()) -Force -ErrorAction Stop } catch {} }
  $laptopConnFile = Join-Path $Root 'connection-laptop-win.json'
  Remove-Item $laptopConnFile -Force -ErrorAction SilentlyContinue
  $laptopScript = Join-Path $Root 'agent-windows.ps1'
  $laArgs = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $laptopScript + '" -DeviceId laptop-win -Port 8766 -OutputDir "' + $Root + '"'
  $laProc = Start-HiddenProc $hostExe $laArgs $Root
  [IO.File]::WriteAllText($laptopPidFile, [string]$laProc.Id, $utf8)

  $laptopToken = ''; $laptopUrl = ''; $laptopOk = $false
  $lDeadline = (Get-Date).AddSeconds(30)
  while ((Get-Date) -lt $lDeadline) {
    if (Test-Path $laptopConnFile) {
      try {
        $lc = Get-Content $laptopConnFile -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($lc.tokens.'laptop-win') { $laptopToken = [string]$lc.tokens.'laptop-win'; $laptopUrl = [string]$lc.urls.'laptop-win' }
      } catch {}
    }
    if ($laptopUrl -and $laptopToken) {
      try {
        $lh = Invoke-RestMethod -UseBasicParsing -Uri ($laptopUrl + '/health') -Headers @{Authorization = "Bearer $laptopToken"} -TimeoutSec 3
        if ($lh.id -eq 'laptop-win') { $laptopOk = $true; break }
      } catch {}
    }
    Start-Sleep -Seconds 1
  }

  $phonePart = Join-Path $cacheDir 'phone-part.json'
  $cfgPhone = @{ version = 1; urls = @{ 'phone-main' = 'http://127.0.0.1:8767' }; altUrls = @{}; tokens = @{ 'phone-main' = $Token } }
  [IO.File]::WriteAllText($phonePart, ($cfgPhone | ConvertTo-Json -Depth 5), $utf8)
  $openUrl = (& (Join-Path $Root 'update-connection.ps1') -InputFiles @($phonePart, $laptopConnFile) -OutputDir $Root -DashboardFile 'dashboard.html' | Select-Object -Last 1)
  $openUrl = ([string]$openUrl).Trim()

  $launcher = Join-Path $Root 'AI-Monitor-Dashboard.html'
  [IO.File]::WriteAllText($launcher, ('<!doctype html><meta charset="utf-8"><script>location.replace(' + (ConvertTo-Json $openUrl) + ');</script>'), $utf8)
  try {
    $desk = [Environment]::GetFolderPath('Desktop')
    $ws = New-Object -ComObject WScript.Shell
    $lnk = $ws.CreateShortcut((Join-Path $desk 'AI-Monitor.lnk'))
    $lnk.TargetPath = $launcher
    $lnk.WorkingDirectory = $Root
    $lnk.Save()
  } catch {}

  Say '===============================================================' 'Green'
  Say ' SUCCESS: Phone and laptop are connected! Opening graph...' 'Green'
  Say (" Phone: http://127.0.0.1:8767 | Laptop OK: " + $laptopOk) 'Green'
  Say ' Keep Termux open on the phone. Desktop shortcut created.' 'Yellow'
  Say '===============================================================' 'Green'
  try { Start-Process $openUrl } catch { Say ('Open manually: ' + $launcher) 'Yellow' }
} catch {
  $Script:ExitCode = 1
  Say ('ERROR: ' + $_.Exception.Message) 'Red'
  Say 'Window stays open. Take a photo of this window and send it to chat.' 'Cyan'
}

if ($env:OS -eq 'Windows_NT') {
  try { Read-Host "`nPress Enter to close this window" } catch {}
}
exit $Script:ExitCode
