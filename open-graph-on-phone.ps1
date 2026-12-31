# Open the FULL dashboard graph (map) on the PHONE browser and refresh graph on the laptop browser.
# Uses ADB reverse tunnels only - no Termux, no UAC. Run: irm <raw-url> | iex
$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'
try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch {}

$BridgeUrl = 'https://raw.githubusercontent.com/nikolaisidorenkoff-creator/ai-center/ad93c198f945a1a4a7939c806e36518212bbebcb/adb/phone-bridge.ps1'
$StatusHtmlUrl = 'https://raw.githubusercontent.com/nikolaisidorenkoff-creator/ai-center/c1bfda8486595938fb9f49c0e193b6103d342c3a/adb/phone-status.html'

$Root = Join-Path $env:LOCALAPPDATA 'AI-Monitor-Kit'
if (-not $env:LOCALAPPDATA) { $Root = Join-Path $HOME 'AI-Monitor-Kit' }
$cacheDir = Join-Path $Root 'cache'
New-Item -ItemType Directory -Force -Path $cacheDir | Out-Null
$utf8 = New-Object System.Text.UTF8Encoding($false)

function Say($m, $c = 'Gray') { Write-Host $m -ForegroundColor $c }

function Start-HiddenProc([string]$FilePath, [string]$ArgLine, [string]$WorkDir) {
  $tag = [guid]::NewGuid().ToString('N').Substring(0, 8)
  $sp = @{
    FilePath = $FilePath; ArgumentList = $ArgLine; WorkingDirectory = $WorkDir; PassThru = $true
    RedirectStandardOutput = (Join-Path $cacheDir ('bg-' + $tag + '.out.log'))
    RedirectStandardError = (Join-Path $cacheDir ('bg-' + $tag + '.err.log'))
  }
  if ($env:OS -eq 'Windows_NT') { $sp.WindowStyle = 'Hidden' }
  return Start-Process @sp
}

function Test-HealthTok([string]$Url, [string]$Tok) {
  if (-not $Tok) { return $false }
  try {
    $h = Invoke-RestMethod -UseBasicParsing -Uri ($Url + '/health') -Headers @{ Authorization = "Bearer $Tok" } -TimeoutSec 3 -ErrorAction Stop
    return ($h.status -eq 'ok')
  } catch { return $false }
}

function Get-B64Url($obj) {
  $compact = $obj | ConvertTo-Json -Depth 6 -Compress
  return [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($compact)).TrimEnd('=').Replace('+', '-').Replace('/', '_')
}

try {
  Say '=== Opening FULL graph on phone and laptop (no Termux) ===' 'Green'

  $adb = Join-Path $cacheDir 'platform-tools\adb.exe'
  if (-not (Test-Path $adb)) {
    $f = Get-ChildItem -Path $cacheDir -Recurse -Filter adb.exe -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($f) { $adb = $f.FullName } else { $adb = 'adb' }
  }
  & $adb start-server 2>$null | Out-Null
  $serLine = (& $adb devices 2>$null | Where-Object { $_ -match '\s+device$' } | Select-Object -First 1)
  if (-not $serLine) { throw 'Phone not found in ADB. Connect USB cable and unlock phone.' }

  # Stop Termux so it never shows red text or binds phone ports
  & $adb shell am force-stop com.termux 2>$null | Out-Null

  # Phone token
  $token = ''
  $tokenFile = Join-Path $cacheDir 'phone-token.txt'
  if (Test-Path $tokenFile) { $token = (Get-Content $tokenFile -Raw).Trim() }
  if (-not $token) {
    $connF = Join-Path $Root 'connection.json'
    if (Test-Path $connF) { try { $token = [string]((Get-Content $connF -Raw -Encoding UTF8 | ConvertFrom-Json).tokens.'phone-main') } catch {} }
  }
  if (-not $token) { throw 'Phone token not found. Run fix-adb.ps1 once first.' }

  # Download updated bridge (serves /graph) + status html
  $bridgePath = Join-Path $Root 'phone-bridge.ps1'
  $htmlDest = Join-Path $cacheDir 'phone-status.html'
  $curl = Get-Command curl.exe -ErrorAction SilentlyContinue
  if ($curl) {
    & $curl.Source '-fL' '-sS' '--max-time' '60' '-o' $bridgePath $BridgeUrl 2>$null | Out-Null
    & $curl.Source '-fL' '-sS' '--max-time' '60' '-o' $htmlDest $StatusHtmlUrl 2>$null | Out-Null
  }
  if (-not (Test-Path $bridgePath) -or (Get-Item $bridgePath).Length -lt 8000) {
    Invoke-WebRequest -UseBasicParsing -Uri $BridgeUrl -OutFile $bridgePath -TimeoutSec 60 -ErrorAction Stop
  }
  if (-not (Test-Path $htmlDest) -or (Get-Item $htmlDest).Length -lt 500) {
    Invoke-WebRequest -UseBasicParsing -Uri $StatusHtmlUrl -OutFile $htmlDest -TimeoutSec 60 -ErrorAction Stop
  }

  # Ensure dashboard auto-connect opens clean graph without modal (same patch as fix-adb.ps1)
  $dashFile = Join-Path $Root 'dashboard.html'
  if (Test-Path $dashFile) {
    try {
      $bakDash = Join-Path $Root 'dashboard-original.html'
      if (-not (Test-Path $bakDash)) { Copy-Item $dashFile $bakDash -Force }
      $dh = [IO.File]::ReadAllText($dashFile)
      $oldLine = 'if(hashAutoOpen){openDevices();'
      $idxOld = $dh.IndexOf($oldLine)
      if ($idxOld -ge 0 -and $dh.IndexOf('/*adb-auto*/') -lt 0) {
        $endBrace = $dh.IndexOf('}', $idxOld)
        if ($endBrace -gt $idxOld) {
          $dh = $dh.Remove($idxOld, ($endBrace - $idxOld + 1)).Insert($idxOld, '/*adb-auto*/if(hashAutoOpen){pollDevices();setTimeout(pollDevices,2500);}')
          [IO.File]::WriteAllText($dashFile, $dh, $utf8)
          Say 'Dashboard auto-connect patched for clean graph view.' 'DarkGray'
        }
      }
    } catch {}
  }

  # Restart phone bridge cleanly
  Say 'Restarting bridge with graph hosting on 127.0.0.1:8767...' 'Cyan'
  $pidFile = Join-Path $cacheDir 'phone-bridge.pid'
  if (Test-Path $pidFile) {
    try { $op = [int](Get-Content $pidFile -Raw).Trim(); Stop-Process -Id $op -Force -ErrorAction SilentlyContinue } catch {}
  }
  try {
    $others = Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue | Where-Object {
      $_.ProcessId -ne $PID -and $_.CommandLine -and $_.CommandLine -match 'phone-bridge\.ps1'
    }
    foreach ($pr in $others) { Stop-Process -Id $pr.ProcessId -Force -ErrorAction SilentlyContinue }
  } catch {}
  Start-Sleep -Seconds 2
  & $adb forward --remove tcp:8767 2>$null | Out-Null

  $hostExe = (Get-Process -Id $PID).Path
  if (-not $hostExe) { $hostExe = 'powershell.exe' }
  $bArgs = '-NoProfile -ExecutionPolicy Bypass -File "' + $bridgePath + '" -AdbPath "' + $adb + '" -Port 8767 -Token ' + $token + ' -OutputDir "' + $Root + '"'
  $bProc = Start-HiddenProc $hostExe $bArgs $Root
  if ($bProc) { [IO.File]::WriteAllText($pidFile, [string]$bProc.Id, $utf8) }

  $phoneOk = $false
  $deadline = (Get-Date).AddSeconds(35)
  while ((Get-Date) -lt $deadline -and -not $phoneOk) {
    if (Test-HealthTok 'http://127.0.0.1:8767' $token) { $phoneOk = $true; break }
    Start-Sleep -Seconds 1
  }
  if (-not $phoneOk) { throw 'Phone bridge did not answer on laptop 8767.' }
  Say 'Phone bridge OK (phone data live).' 'Green'

  # Ensure laptop agent on 8766 is running and healthy
  $laptopToken = ''
  foreach ($cand in @(
      (Join-Path $Root 'connection-laptop-win.json'),
      (Join-Path $Root 'connection.json')
    )) {
    if (Test-Path $cand) { try { $t = [string]((Get-Content $cand -Raw -Encoding UTF8 | ConvertFrom-Json).tokens.'laptop-win'); if ($t) { $laptopToken = $t; break } } catch {} }
  }
  if (-not $laptopToken) {
    $ltf = Join-Path $env:LOCALAPPDATA 'AI-Monitor\token-laptop-win.txt'
    if ($env:LOCALAPPDATA -and (Test-Path $ltf)) { $laptopToken = (Get-Content $ltf -Raw).Trim() }
  }
  $laptopOk = Test-HealthTok 'http://127.0.0.1:8766' $laptopToken
  if (-not $laptopOk) {
    Say 'Laptop agent not answering on 8766 - restarting it...' 'Yellow'
    $laScript = Join-Path $Root 'agent-windows.ps1'
    if (Test-Path $laScript) {
      $laArgs = '-NoProfile -ExecutionPolicy Bypass -File "' + $laScript + '" -DeviceId laptop-win -Port 8766 -OutputDir "' + $Root + '"'
      $laProc = Start-HiddenProc $hostExe $laArgs $Root
      if ($laProc) { [IO.File]::WriteAllText((Join-Path $cacheDir 'laptop-agent.pid'), [string]$laProc.Id, $utf8) }
      $ld = (Get-Date).AddSeconds(25)
      while ((Get-Date) -lt $ld -and -not $laptopOk) {
        $lcf = Join-Path $Root 'connection-laptop-win.json'
        if (Test-Path $lcf) {
          try { $nt = [string]((Get-Content $lcf -Raw -Encoding UTF8 | ConvertFrom-Json).tokens.'laptop-win'); if ($nt) { $laptopToken = $nt } } catch {}
        }
        if (Test-HealthTok 'http://127.0.0.1:8766' $laptopToken) { $laptopOk = $true; break }
        Start-Sleep -Seconds 1
      }
    }
  }
  Say ("Laptop agent OK: " + $laptopOk) 'Green'

  # Reverse tunnels from PHONE ports to laptop services
  & $adb reverse --remove-all 2>$null | Out-Null
  & $adb reverse tcp:18767 tcp:8767 2>$null | Out-Null
  if ($laptopOk) { & $adb reverse tcp:18766 tcp:8766 2>$null | Out-Null }
  $revList = ((& $adb reverse --list 2>&1) -join "`n").Trim()
  Say ("Reverse tunnels: " + $revList) 'DarkGray'

  # Verify from inside phone that graph URL serves HTML
  $gCheck = ((& $adb shell "curl -s -m 5 http://127.0.0.1:18767/graph" 2>$null) -join '')
  if ($gCheck -match '<html' -and $gCheck.Length -gt 50000) { Say 'Phone fetched graph HTML OK through USB tunnel.' 'DarkGray' }

  # Build config for PHONE (uses phone-side reverse ports 18767 / 18766)
  $pUrls = @{ 'phone-main' = 'http://127.0.0.1:18767' }
  $pToks = @{ 'phone-main' = $token }
  if ($laptopOk -and $laptopToken) {
    $pUrls['laptop-win'] = 'http://127.0.0.1:18766'
    $pToks['laptop-win'] = $laptopToken
  }
  $pB64 = Get-B64Url @{ version = 1; urls = $pUrls; altUrls = @{}; tokens = $pToks }
  $phoneGraphUrl = 'http://127.0.0.1:18767/graph#c=' + $pB64

  # Build config for LAPTOP (local ports 8767 / 8766) and update connection.json + desktop launcher
  $lUrls = @{ 'phone-main' = 'http://127.0.0.1:8767' }
  $lToks = @{ 'phone-main' = $token }
  if ($laptopOk -and $laptopToken) { $lUrls['laptop-win'] = 'http://127.0.0.1:8766'; $lToks['laptop-win'] = $laptopToken }
  $connPath = Join-Path $Root 'connection.json'
  $urls = @{}; $altUrls = @{}; $tokens = @{}
  if (Test-Path $connPath) {
    try {
      $old = Get-Content $connPath -Raw -Encoding UTF8 | ConvertFrom-Json
      foreach ($pr in $old.urls.PSObject.Properties) { $urls[[string]$pr.Name] = $pr.Value }
      foreach ($pr in $old.tokens.PSObject.Properties) { $tokens[[string]$pr.Name] = $pr.Value }
    } catch {}
  }
  foreach ($k in $lUrls.Keys) { $urls[$k] = $lUrls[$k]; $tokens[$k] = $lToks[$k] }
  [IO.File]::WriteAllText($connPath, (@{ version = 1; urls = $urls; altUrls = @{}; tokens = $tokens } | ConvertTo-Json -Depth 6), $utf8)
  $lB64 = Get-B64Url @{ version = 1; urls = $lUrls; altUrls = @{}; tokens = $lToks }
  $dashPath = Join-Path $Root 'dashboard.html'
  $laptopUrl = [System.Uri]::new($dashPath).AbsoluteUri + '#c=' + $lB64
  [IO.File]::WriteAllText((Join-Path $Root 'open-dashboard-url.txt'), $laptopUrl, $utf8)
  [IO.File]::WriteAllText((Join-Path $Root 'AI-Monitor-Dashboard.html'), ('<!doctype html><meta charset="utf-8"><script>location.replace(' + (ConvertTo-Json $laptopUrl) + ');</script>'), $utf8)

  # Open phone graph in Chrome (or default browser)
  & $adb shell input keyevent KEYCODE_WAKEUP 2>$null | Out-Null
  & $adb shell input keyevent 82 2>$null | Out-Null
  $chromeCheck = ((& $adb shell pm path com.android.chrome 2>$null) -join '')
  if ($chromeCheck -match 'package:') {
    $amCmd = "am start -a android.intent.action.VIEW -c android.intent.category.BROWSABLE -p com.android.chrome -d '$phoneGraphUrl'"
    & $adb shell $amCmd 2>&1 | Out-Null
    Say 'Opened full graph in Chrome on phone.' 'Green'
  } else {
    $amCmd = "am start -a android.intent.action.VIEW -d '$phoneGraphUrl'"
    & $adb shell $amCmd 2>&1 | Out-Null
    Say 'Opened full graph in default browser on phone.' 'Green'
  }

  # Open laptop graph too
  try { Start-Process $laptopUrl } catch {}
  Say '===============================================================' 'Green'
  Say ' DONE: full interactive graph is open on BOTH phone and laptop.' 'Green'
  Say ' If phone asks about browser choice - pick Chrome / Always.' 'Yellow'
  Say ' Keep USB cable connected. Zoom with two fingers on phone.' 'Yellow'
  Say '===============================================================' 'Green'
} catch {
  Say ('ERROR: ' + $_.Exception.Message) 'Red'
  Say 'Send a photo of PowerShell window to chat.' 'Cyan'
}
if ($env:OS -eq 'Windows_NT') { try { Read-Host "`nPress Enter to close" } catch {} }
