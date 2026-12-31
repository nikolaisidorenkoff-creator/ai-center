# Fix phone browser "Error response": stop leftover Termux python agent on phone, map clean reverse port, open status card.
$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'
try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch {}

$BridgeUrl = 'https://raw.githubusercontent.com/nikolaisidorenkoff-creator/ai-center/2422f70469ddc6a67e0ba073823e145b928e9622/adb/phone-bridge.ps1'
$StatusHtmlUrl = 'https://raw.githubusercontent.com/nikolaisidorenkoff-creator/ai-center/c1bfda8486595938fb9f49c0e193b6103d342c3a/adb/phone-status.html'
$PhoneViewPort = 18767

$Root = Join-Path $env:LOCALAPPDATA 'AI-Monitor-Kit'
if (-not $env:LOCALAPPDATA) { $Root = Join-Path $HOME 'AI-Monitor-Kit' }
$cacheDir = Join-Path $Root 'cache'
New-Item -ItemType Directory -Force -Path $cacheDir | Out-Null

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

try {
  Say '=== Fix phone screen: removing leftover Termux server and opening clean status ===' 'Green'

  $adb = Join-Path $cacheDir 'platform-tools\adb.exe'
  if (-not (Test-Path $adb)) {
    $f = Get-ChildItem -Path $cacheDir -Recurse -Filter adb.exe -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($f) { $adb = $f.FullName } else { $adb = 'adb' }
  }
  & $adb start-server 2>$null | Out-Null
  $serLine = (& $adb devices 2>$null | Where-Object { $_ -match '\s+device$' } | Select-Object -First 1)
  if (-not $serLine) { throw 'Phone not found in ADB. Connect USB cable and unlock phone.' }

  # 1. Stop Termux completely on phone (kills leftover python agent occupying phone port 8767)
  Say 'Force-stopping Termux on phone (removes leftover Python agent)...' 'Cyan'
  & $adb shell am force-stop com.termux 2>&1 | ForEach-Object { Say ([string]$_) 'DarkGray' }
  Start-Sleep -Seconds 2

  # 2. Token
  $token = ''
  $tokenFile = Join-Path $cacheDir 'phone-token.txt'
  if (Test-Path $tokenFile) { $token = (Get-Content $tokenFile -Raw).Trim() }
  if (-not $token) {
    $conn = Join-Path $Root 'connection.json'
    if (Test-Path $conn) { try { $token = [string]((Get-Content $conn -Raw -Encoding UTF8 | ConvertFrom-Json).tokens.'phone-main') } catch {} }
  }
  if (-not $token) { throw 'Phone token not found. Run fix-adb.ps1 first.' }

  # 3. Download updated bridge + status HTML
  $bridgePath = Join-Path $Root 'phone-bridge.ps1'
  $htmlDest = Join-Path $cacheDir 'phone-status.html'
  $curl = Get-Command curl.exe -ErrorAction SilentlyContinue
  if ($curl) {
    & $curl.Source '-fL' '-sS' '--max-time' '60' '-o' $bridgePath $BridgeUrl 2>$null | Out-Null
    & $curl.Source '-fL' '-sS' '--max-time' '60' '-o' $htmlDest $StatusHtmlUrl 2>$null | Out-Null
  }
  if (-not (Test-Path $bridgePath) -or (Get-Item $bridgePath).Length -lt 5000) {
    Invoke-WebRequest -UseBasicParsing -Uri $BridgeUrl -OutFile $bridgePath -TimeoutSec 60 -ErrorAction Stop
  }
  if (-not (Test-Path $htmlDest) -or (Get-Item $htmlDest).Length -lt 500) {
    Invoke-WebRequest -UseBasicParsing -Uri $StatusHtmlUrl -OutFile $htmlDest -TimeoutSec 60 -ErrorAction Stop
  }

  # 4. Restart bridge on laptop cleanly
  Say 'Restarting phone bridge on laptop...' 'Cyan'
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
  & $adb reverse --remove-all 2>$null | Out-Null

  $hostExe = (Get-Process -Id $PID).Path
  if (-not $hostExe) { $hostExe = 'powershell.exe' }
  $bArgs = '-NoProfile -ExecutionPolicy Bypass -File "' + $bridgePath + '" -AdbPath "' + $adb + '" -Port 8767 -Token ' + $token + ' -OutputDir "' + $Root + '"'
  $bProc = Start-HiddenProc $hostExe $bArgs $Root
  if ($bProc) { [IO.File]::WriteAllText($pidFile, [string]$bProc.Id) }

  $ok = $false
  $deadline = (Get-Date).AddSeconds(35)
  while ((Get-Date) -lt $deadline -and -not $ok) {
    try {
      $h = Invoke-RestMethod -UseBasicParsing -Uri 'http://127.0.0.1:8767/health' -Headers @{ Authorization = "Bearer $token" } -TimeoutSec 3
      if ($h.status -eq 'ok') { $ok = $true; break }
    } catch {}
    Start-Sleep -Seconds 1
  }
  if (-not $ok) { throw 'Bridge not answering on laptop port 8767.' }
  Say 'Laptop bridge OK on 127.0.0.1:8767.' 'Green'

  # 5. Map clean phone port 18767 -> laptop 8767 and show real reverse table
  & $adb reverse ("tcp:" + $PhoneViewPort) tcp:8767 2>&1 | ForEach-Object { Say ([string]$_) 'Yellow' }
  $revList = (& $adb reverse --list 2>&1) -join "`n"
  Say ("Active reverse tunnels: " + $revList.Trim()) 'DarkGray'

  # 6. Verify from INSIDE the phone itself that http://127.0.0.1:18767/metrics returns our phone JSON
  Say 'Testing request FROM the phone itself through reverse tunnel...' 'Cyan'
  $curlCmd = "curl -s -m 5 -H 'Authorization: Bearer $token' http://127.0.0.1:$PhoneViewPort/metrics"
  $phoneFetch = ((& $adb shell $curlCmd 2>$null) -join '')
  if (-not $phoneFetch) {
    $wgetCmd = "wget -q -O - --header='Authorization: Bearer $token' http://127.0.0.1:$PhoneViewPort/metrics"
    $phoneFetch = ((& $adb shell $wgetCmd 2>$null) -join '')
  }
  if ($phoneFetch -match '"id":"phone-main"') {
    Say 'VERIFIED FROM PHONE ITSELF: phone browser will get live data (phone-main JSON received).' 'Green'
  } else {
    Say ('Phone-side test output (fallback still opens): ' + $phoneFetch) 'Yellow'
  }

  # 7. Wake phone and open status page on clean port 18767 (specifically in Chrome if installed, else default browser)
  & $adb shell input keyevent KEYCODE_WAKEUP 2>$null | Out-Null
  & $adb shell input keyevent 82 2>$null | Out-Null
  $viewUrl = "http://127.0.0.1:$PhoneViewPort/"
  $chromeCheck = ((& $adb shell pm path com.android.chrome 2>$null) -join '')
  if ($chromeCheck -match 'package:') {
    & $adb shell am start -a android.intent.action.VIEW -c android.intent.category.BROWSABLE -p com.android.chrome -d $viewUrl 2>&1 | Out-Null
    Say 'Opened http://127.0.0.1:18767/ in Chrome on phone.' 'Green'
  } else {
    & $adb shell am start -a android.intent.action.VIEW -d $viewUrl 2>&1 | Out-Null
    Say "Opened $viewUrl in default phone browser." 'Green'
  }

  # 8. Also bring laptop graph to front
  $openUrl = ''
  $urlFile = Join-Path $Root 'open-dashboard-url.txt'
  if (Test-Path $urlFile) { $openUrl = (Get-Content $urlFile -Raw -Encoding UTF8).Trim() }
  if ($openUrl) { try { Start-Process $openUrl } catch {} }

  Say '===============================================================' 'Green'
  Say ' DONE. Look at the phone screen: green card "Monitoring active".' 'Green'
  Say ' Termux was force-stopped; old Python server on port 8767 killed.' 'Green'
  Say '===============================================================' 'Green'
} catch {
  Say ('ERROR: ' + $_.Exception.Message) 'Red'
  Say 'Send a photo of this window to chat.' 'Cyan'
}
if ($env:OS -eq 'Windows_NT') { try { Read-Host "`nPress Enter to close" } catch {} }
