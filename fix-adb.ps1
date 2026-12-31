# AI-Monitor: pure ADB USB phone bridge + laptop agent + graph launcher. No Termux, no UAC, ASCII only.
$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'
try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch {}

$RawBase = 'https://raw.githubusercontent.com/nikolaisidorenkoff-creator/ai-center/edb7c26a4ccb588eb766d1fb225bad903f6fadde/adb'

$Root = Join-Path $env:LOCALAPPDATA 'AI-Monitor-Kit'
if (-not $env:LOCALAPPDATA) { $Root = Join-Path $HOME 'AI-Monitor-Kit' }
$cacheDir = Join-Path $Root 'cache'
New-Item -ItemType Directory -Force -Path $Root, $cacheDir | Out-Null
$utf8 = New-Object System.Text.UTF8Encoding($false)
$LogFile = Join-Path $cacheDir 'fix-adb.log'
try { [IO.File]::WriteAllText($LogFile, '', $utf8) } catch {}

function Say($msg, $color = 'Gray') {
  $line = '[{0}] {1}' -f (Get-Date -Format 'HH:mm:ss'), $msg
  Write-Host $line -ForegroundColor $color
  try { [IO.File]::AppendAllText($LogFile, $line + "`r`n", [Text.Encoding]::UTF8) } catch {}
}

function Start-Hidden([string]$FilePath, [string]$ArgLine, [string]$WorkDir) {
  $tag = [guid]::NewGuid().ToString('N').Substring(0, 8)
  $cDir = Join-Path $WorkDir 'cache'
  $sp = @{
    FilePath = $FilePath; ArgumentList = $ArgLine; WorkingDirectory = $WorkDir; PassThru = $true
    RedirectStandardOutput = (Join-Path $cDir ('bg-' + $tag + '.out.log'))
    RedirectStandardError = (Join-Path $cDir ('bg-' + $tag + '.err.log'))
  }
  if ($env:OS -eq 'Windows_NT') { $sp.WindowStyle = 'Hidden' }
  return Start-Process @sp
}

function Find-Adb {
  $p1 = Join-Path $cacheDir 'platform-tools\adb.exe'
  if (Test-Path $p1) { return $p1 }
  $f = Get-ChildItem -Path $cacheDir -Recurse -Filter adb.exe -ErrorAction SilentlyContinue | Select-Object -First 1
  if ($f) { return $f.FullName }
  $g = Get-Command adb.exe -ErrorAction SilentlyContinue
  if ($g) { return $g.Source }
  return $null
}

function Test-AgentHealth([string]$BaseUrl, [string]$Token) {
  try {
    $r = Invoke-RestMethod -UseBasicParsing -Uri ($BaseUrl + '/health') -Headers @{ Authorization = "Bearer $Token" } -TimeoutSec 3 -ErrorAction Stop
    return ($r.status -eq 'ok' -or $r.id)
  } catch { return $false }
}

function Get-RemoteFile([string]$Name, [string]$Dest) {
  $url = $RawBase + '/' + $Name
  $ok = $false
  $curl = Get-Command curl.exe -ErrorAction SilentlyContinue
  if (-not $curl) { $curl = Get-Command curl -ErrorAction SilentlyContinue }
  if ($curl -and $curl.CommandType -eq 'Application') {
    & $curl.Source '-fL' '-sS' '--max-time' '60' '-o' $Dest $url 2>$null | Out-Null
    if ($LASTEXITCODE -eq 0 -and (Test-Path $Dest) -and (Get-Item $Dest).Length -gt 500) { $ok = $true }
  }
  if (-not $ok) {
    Invoke-WebRequest -UseBasicParsing -Uri $url -OutFile $Dest -TimeoutSec 60 -ErrorAction Stop
  }
  if (-not (Test-Path $Dest)) { throw "Download failed: $url" }
  Say ("Downloaded " + $Name + " (" + (Get-Item $Dest).Length + " bytes)") 'DarkGray'
}

$exitCode = 0
try {
  Say '===============================================================' 'Green'
  Say ' AI-MONITOR USB BRIDGE (no Termux / no typing / no admin rights)' 'Green'
  Say '===============================================================' 'Green'

  $adb = Find-Adb
  if (-not $adb) {
    Say 'ADB not found yet - downloading Google Platform Tools...' 'Yellow'
    $ptZip = Join-Path $cacheDir 'platform-tools.zip'
    try {
      Invoke-WebRequest -UseBasicParsing -Uri 'https://dl.google.com/android/repository/platform-tools-latest-windows.zip' -OutFile $ptZip -TimeoutSec 180
      Expand-Archive -LiteralPath $ptZip -DestinationPath $cacheDir -Force
    } catch { Say ('Platform-tools download error: ' + $_.Exception.Message) 'Red' }
    $adb = Find-Adb
  }
  if (-not $adb) { throw 'adb.exe not found and could not be downloaded.' }
  Say ("ADB: " + $adb) 'DarkGray'

  # 1. Stop old scripts that might fight for port 8767 or type into Termux
  Say 'Stopping old keepalive / old Termux auto-typing loops...' 'Cyan'
  $stopFlag = Join-Path $cacheDir 'keepalive.stop'
  [IO.File]::WriteAllText($stopFlag, 'stop', $utf8)
  foreach ($pfName in @('keepalive.pid', 'phone-bridge.pid', 'laptop-agent.pid')) {
    $pf = Join-Path $cacheDir $pfName
    if (Test-Path $pf) {
      try {
        $oldPid = [int](Get-Content $pf -Raw).Trim()
        if ($oldPid -ne $PID) { Stop-Process -Id $oldPid -Force -ErrorAction SilentlyContinue }
      } catch {}
    }
  }
  $laPidFile = Join-Path $env:LOCALAPPDATA 'AI-Monitor\pid-laptop-win.txt'
  if ($env:LOCALAPPDATA -and (Test-Path $laPidFile)) {
    try { $op = [int](Get-Content $laPidFile -Raw).Trim(); if ($op -ne $PID) { Stop-Process -Id $op -Force -ErrorAction SilentlyContinue } } catch {}
  }
  try {
    $others = Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue | Where-Object {
      $_.ProcessId -ne $PID -and $_.CommandLine -and ($_.CommandLine -match 'install-phone-windows\.ps1' -or $_.CommandLine -match 'usb-keepalive\.ps1' -or $_.CommandLine -match 'phone-bridge\.ps1')
    }
    foreach ($pr in $others) { Stop-Process -Id $pr.ProcessId -Force -ErrorAction SilentlyContinue }
  } catch {}
  Start-Sleep -Seconds 2

  # 2. Ensure phone is connected in ADB
  & $adb start-server 2>$null | Out-Null
  Say 'Checking phone in ADB (up to 3 minutes)...' 'Cyan'
  $phoneSerial = $null
  $adbDeadline = (Get-Date).AddMinutes(3)
  $lastNote = [DateTime]::MinValue
  while ((Get-Date) -lt $adbDeadline) {
    $devOut = (& $adb devices 2>$null) -split "`n"
    foreach ($line in $devOut) {
      $t = $line.Trim()
      if ($t -match '\s+device$') { $phoneSerial = ($t -split '\s+')[0]; break }
    }
    if ($phoneSerial) { break }
    if (((Get-Date) - $lastNote).TotalSeconds -ge 12) {
      $unauth = ($devOut | Where-Object { $_ -match 'unauthorized' }).Count
      if ($unauth -gt 0) {
        Say 'Phone is UNAUTHORIZED: unlock phone and tap ALLOW on "Allow USB debugging?" dialog.' 'Yellow'
      } else {
        Say 'No phone in ADB yet. Check USB cable, USB debugging ON, MTP mode; keep phone unlocked...' 'Yellow'
      }
      $lastNote = Get-Date
    }
    Start-Sleep -Seconds 2
  }
  if (-not $phoneSerial) { throw 'Phone did not appear in ADB within 3 minutes. Send a photo of this window to chat.' }
  $model = ((& $adb -s $phoneSerial shell getprop ro.product.model 2>$null) -join '').Trim()
  Say ("PHONE CONNECTED via ADB: serial=" + $phoneSerial + " model=" + $model) 'Green'

  # Free port 8767 on laptop from any stale ADB port-forward
  & $adb forward --remove tcp:8767 2>$null | Out-Null

  # 3. Push pure-shell collector to /data/local/tmp (no /sdcard permission needed)
  $collectorLocal = Join-Path $cacheDir 'aimon_collect.sh'
  Get-RemoteFile 'aimon_collect.sh' $collectorLocal
  $shText = [IO.File]::ReadAllText($collectorLocal) -replace "`r`n", "`n"
  [IO.File]::WriteAllText($collectorLocal, $shText, $utf8)
  Say 'Pushing shell metrics collector to phone (/data/local/tmp)...' 'Cyan'
  $pushOk = $false
  for ($pTry = 0; $pTry -lt 3 -and -not $pushOk; $pTry++) {
    & $adb -s $phoneSerial push $collectorLocal /data/local/tmp/aimon_collect.sh 2>&1 | ForEach-Object { Say ('  ' + [string]$_) 'DarkGray' }
    if ($LASTEXITCODE -eq 0) { $pushOk = $true } else { Start-Sleep -Seconds 2 }
  }
  if (-not $pushOk) { throw 'Failed to push collector to phone via ADB.' }
  & $adb -s $phoneSerial shell chmod 755 /data/local/tmp/aimon_collect.sh 2>$null | Out-Null

  Say 'Testing collector directly on phone (2 samples)...' 'Cyan'
  & $adb -s $phoneSerial shell sh /data/local/tmp/aimon_collect.sh 2>$null | Out-Null
  Start-Sleep -Seconds 1
  $rawJ = ((& $adb -s $phoneSerial shell sh /data/local/tmp/aimon_collect.sh 2>$null) -join '')
  $ix = $rawJ.IndexOf('{'); $jx = $rawJ.LastIndexOf('}')
  if ($ix -lt 0 -or $jx -le $ix) { throw ('Collector returned unexpected output: ' + $rawJ) }
  $sample = $rawJ.Substring($ix, $jx - $ix + 1) | ConvertFrom-Json
  if ($sample.id -ne 'phone-main') { throw ('Collector returned wrong device id: ' + $sample.id) }
  $batTxt = if ($sample.battery -and $null -ne $sample.battery.percent) { ([string]$sample.battery.percent + '%') } else { 'n/a' }
  Say ("Collector OK! Phone CPU: " + $sample.cpu.percent + "% | RAM: " + $sample.memory.percent + "% | Battery: " + $batTxt + " | Android " + $sample.os_version) 'Green'

  # 4. Token (persisted so desktop shortcut keeps working)
  $tokenFile = Join-Path $cacheDir 'phone-token.txt'
  $token = ''
  if (Test-Path $tokenFile) { $tOld = (Get-Content $tokenFile -Raw).Trim(); if ($tOld -match '^[0-9a-fA-F]{40}$') { $token = $tOld } }
  if (-not $token) {
    $token = ([guid]::NewGuid().ToString('N') + [guid]::NewGuid().ToString('N')).Substring(0, 40)
    [IO.File]::WriteAllText($tokenFile, $token, $utf8)
  }

  # 5. Write and start phone-bridge.ps1 (serves 127.0.0.1:8767 from ADB polling)
  $bridgePath = Join-Path $Root 'phone-bridge.ps1'
  Get-RemoteFile 'phone-bridge.ps1' $bridgePath
  $bgPath = Join-Path $Root 'start-monitor-background.ps1'
  Get-RemoteFile 'start-monitor-background.ps1' $bgPath

  Say 'Starting phone bridge on 127.0.0.1:8767...' 'Cyan'
  $hostExe = (Get-Process -Id $PID).Path
  if (-not $hostExe) { $hostExe = 'powershell.exe' }
  $bArgs = '-NoProfile -ExecutionPolicy Bypass -File "' + $bridgePath + '" -AdbPath "' + $adb + '" -Port 8767 -Token ' + $token + ' -OutputDir "' + $Root + '"'
  $bProc = Start-Hidden $hostExe $bArgs $Root
  if ($bProc) { [IO.File]::WriteAllText((Join-Path $cacheDir 'phone-bridge.pid'), [string]$bProc.Id, $utf8) }

  # 6. Start laptop agent on 8766 (best effort - phone alone must succeed too)
  $laptopToken = ''; $laptopUrl = 'http://127.0.0.1:8766'; $laptopOk = $false
  $laScript = Join-Path $Root 'agent-windows.ps1'
  if (Test-Path $laScript) {
    Say 'Starting laptop agent on 127.0.0.1:8766...' 'Cyan'
    $laArgs = '-NoProfile -ExecutionPolicy Bypass -File "' + $laScript + '" -DeviceId laptop-win -Port 8766 -OutputDir "' + $Root + '"'
    $laProc = Start-Hidden $hostExe $laArgs $Root
    if ($laProc) { [IO.File]::WriteAllText((Join-Path $cacheDir 'laptop-agent.pid'), [string]$laProc.Id, $utf8) }
    $laptopConnFile = Join-Path $Root 'connection-laptop-win.json'
    $lDeadline = (Get-Date).AddSeconds(25)
    while ((Get-Date) -lt $lDeadline -and -not $laptopOk) {
      if (Test-Path $laptopConnFile) {
        try {
          $lc = Get-Content $laptopConnFile -Raw -Encoding UTF8 | ConvertFrom-Json
          if ($lc.tokens.'laptop-win') { $laptopToken = [string]$lc.tokens.'laptop-win' }
          if ($lc.urls.'laptop-win') { $laptopUrl = [string]$lc.urls.'laptop-win' }
        } catch {}
      }
      if ($laptopToken -and (Test-AgentHealth $laptopUrl $laptopToken)) { $laptopOk = $true; break }
      Start-Sleep -Seconds 1
    }
  } else {
    Say 'agent-windows.ps1 not in kit folder - laptop agent skipped (phone still works).' 'Yellow'
  }

  # 7. Verify phone bridge responds over HTTP
  Say 'Verifying phone bridge HTTP response...' 'Cyan'
  $phoneOk = $false
  $pDeadline = (Get-Date).AddSeconds(45)
  while ((Get-Date) -lt $pDeadline -and -not $phoneOk) {
    if (Test-AgentHealth 'http://127.0.0.1:8767' $token) { $phoneOk = $true; break }
    Start-Sleep -Seconds 1
  }
  if (-not $phoneOk) {
    $bLog = Join-Path $cacheDir 'phone-bridge.log'
    if (Test-Path $bLog) { Say ((Get-Content $bLog -Tail 15) -join "`n") 'DarkGray' }
    throw 'Phone bridge did not answer on 127.0.0.1:8767. Send photo of this window.'
  }
  try {
    $m = Invoke-RestMethod -UseBasicParsing -Uri 'http://127.0.0.1:8767/metrics' -Headers @{ Authorization = "Bearer $token" } -TimeoutSec 4
    Say ("HTTP /metrics verified: id=" + $m.id + " battery=" + $m.battery.percent + "%") 'Green'
  } catch {}

  # 8. Merge connection.json and build autoconnect URL (same format as update-connection.ps1)
  $urls = @{}; $altUrls = @{}; $tokens = @{}
  $connPath = Join-Path $Root 'connection.json'
  $sources = @()
  if (Test-Path $connPath) { $sources += $connPath }
  if ($laptopToken) {
    $lcPart = Join-Path $cacheDir 'laptop-part.json'
    @{ version = 1; urls = @{ 'laptop-win' = $laptopUrl }; altUrls = @{}; tokens = @{ 'laptop-win' = $laptopToken } } | ConvertTo-Json -Depth 5 | Set-Content -Path $lcPart -Encoding UTF8
    $sources += $lcPart
  }
  $phonePart = Join-Path $cacheDir 'phone-part.json'
  @{ version = 1; urls = @{ 'phone-main' = 'http://127.0.0.1:8767' }; altUrls = @{}; tokens = @{ 'phone-main' = $token } } | ConvertTo-Json -Depth 5 | Set-Content -Path $phonePart -Encoding UTF8
  $sources += $phonePart

  foreach ($sf in $sources) {
    try {
      $cfg = Get-Content $sf -Raw -Encoding UTF8 | ConvertFrom-Json
      foreach ($mapPair in @(@('urls',$urls), @('altUrls',$altUrls), @('tokens',$tokens))) {
        $srcObj = $cfg.($mapPair[0]); $dstMap = $mapPair[1]
        if ($srcObj) { foreach ($pr in $srcObj.PSObject.Properties) { if ($null -ne $pr.Value) { $dstMap[[string]$pr.Name] = $pr.Value } } }
      }
    } catch {}
  }
  $altUrls.Remove('phone-main')
  $merged = @{ version = 1; urls = $urls; altUrls = $altUrls; tokens = $tokens }
  [IO.File]::WriteAllText($connPath, ($merged | ConvertTo-Json -Depth 6), $utf8)
  $compact = $merged | ConvertTo-Json -Depth 6 -Compress
  $b64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($compact)).TrimEnd('=').Replace('+', '-').Replace('/', '_')
  $dashHtml = Join-Path $Root 'dashboard.html'
  if (-not (Test-Path $dashHtml)) { Say ('WARNING: dashboard.html not found at ' + $dashHtml) 'Yellow' }
  else {
    # Patch once: auto-connect links should open clean graph in background, not popup the modal form
    try {
      $bakDash = Join-Path $Root 'dashboard-original.html'
      if (-not (Test-Path $bakDash)) { Copy-Item $dashHtml $bakDash -Force }
      $dh = [IO.File]::ReadAllText($dashHtml)
      $oldLine = 'if(hashAutoOpen){openDevices();'
      $idxOld = $dh.IndexOf($oldLine)
      if ($idxOld -ge 0 -and $dh.IndexOf('/*adb-auto*/') -lt 0) {
        $endBrace = $dh.IndexOf('}', $idxOld)
        if ($endBrace -gt $idxOld) {
          $dh = $dh.Remove($idxOld, ($endBrace - $idxOld + 1)).Insert($idxOld, '/*adb-auto*/if(hashAutoOpen){pollDevices();setTimeout(pollDevices,2500);}')
          [IO.File]::WriteAllText($dashHtml, $dh, $utf8)
          Say 'Dashboard auto-connect patched to open graph directly (backup: dashboard-original.html).' 'DarkGray'
        }
      }
    } catch { Say ('Dashboard patch note: ' + $_.Exception.Message) 'DarkGray' }
  }
  $openUrl = [System.Uri]::new($dashHtml).AbsoluteUri + '#c=' + $b64
  [IO.File]::WriteAllText((Join-Path $Root 'open-dashboard-url.txt'), $openUrl, $utf8)
  $launcher = Join-Path $Root 'AI-Monitor-Dashboard.html'
  [IO.File]::WriteAllText($launcher, ('<!doctype html><meta charset="utf-8"><script>location.replace(' + (ConvertTo-Json $openUrl) + ');</script>'), $utf8)

  # Desktop shortcut + Startup auto-start
  try {
    $ws = New-Object -ComObject WScript.Shell
    $desk = [Environment]::GetFolderPath('Desktop')
    if (-not $desk) { $desk = Join-Path $env:USERPROFILE 'Desktop' }
    $lnk = $ws.CreateShortcut((Join-Path $desk 'AI-Monitor.lnk'))
    $lnk.TargetPath = $launcher
    $lnk.WorkingDirectory = $Root
    $lnk.Save()
    $startupDir = [Environment]::GetFolderPath('Startup')
    if ($startupDir) {
      $sl = $ws.CreateShortcut((Join-Path $startupDir 'AI-Monitor.lnk'))
      $sl.TargetPath = $hostExe
      $sl.Arguments = '-NoProfile -ExecutionPolicy Bypass -File "' + $bgPath + '"'
      $sl.WorkingDirectory = $Root
      $sl.Save()
    }
  } catch { Say ('Shortcut warning: ' + $_.Exception.Message) 'DarkGray' }

  Say '===============================================================' 'Green'
  Say ' SUCCESS! Phone is ONLINE via USB bridge - Termux NOT needed!' 'Green'
  Say (" Phone  : http://127.0.0.1:8767 (bridge running, PID " + $bProc.Id + ")") 'Green'
  Say (" Laptop : " + $laptopOk + " (http://127.0.0.1:8766)") 'Green'
  Say ' You can close Termux on phone and turn phone screen off.' 'Yellow'
  Say ' Keep USB cable connected. Shortcut AI-Monitor created on Desktop.' 'Yellow'
  Say '===============================================================' 'Green'
  try { Start-Process $openUrl } catch { Say ('Open manually: ' + $launcher) 'Yellow' }
} catch {
  $exitCode = 1
  Say ('ERROR: ' + $_.Exception.Message) 'Red'
  Say ('Full log: ' + $LogFile) 'Yellow'
  Say 'Send a photo of this window to the chat.' 'Cyan'
}
if ($env:OS -eq 'Windows_NT') {
  try { Read-Host "`nPress Enter to close this window" } catch {}
}
