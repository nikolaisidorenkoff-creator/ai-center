# Launch monitor on BOTH laptop (graph in browser) and phone (green live status page in phone browser).
# Pure ADB + PowerShell, no Termux, no UAC. Run: irm <raw-url>/launch-both.ps1 | iex
$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'
try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch {}

$BridgeUrl = 'https://raw.githubusercontent.com/nikolaisidorenkoff-creator/ai-center/c1bfda8486595938fb9f49c0e193b6103d342c3a/adb/phone-bridge.ps1'
$StatusHtmlUrl = 'https://raw.githubusercontent.com/nikolaisidorenkoff-creator/ai-center/c1bfda8486595938fb9f49c0e193b6103d342c3a/adb/phone-status.html'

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
  Say '=== Launching monitor on laptop and phone ===' 'Green'

  $adb = Join-Path $cacheDir 'platform-tools\adb.exe'
  if (-not (Test-Path $adb)) {
    $f = Get-ChildItem -Path $cacheDir -Recurse -Filter adb.exe -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($f) { $adb = $f.FullName } else { $adb = 'adb' }
  }

  # Token saved by fix-adb.ps1 (or read from connection.json)
  $token = ''
  $tokenFile = Join-Path $cacheDir 'phone-token.txt'
  if (Test-Path $tokenFile) { $token = (Get-Content $tokenFile -Raw).Trim() }
  if (-not $token) {
    $conn = Join-Path $Root 'connection.json'
    if (Test-Path $conn) { try { $token = [string]((Get-Content $conn -Raw -Encoding UTF8 | ConvertFrom-Json).tokens.'phone-main') } catch {} }
  }
  if (-not $token) { throw 'Token not found. Run fix-adb.ps1 first.' }

  # 1. Download updated bridge with phone status page
  $bridgePath = Join-Path $Root 'phone-bridge.ps1'
  $curl = Get-Command curl.exe -ErrorAction SilentlyContinue
  $dlOk = $false
  if ($curl) {
    & $curl.Source '-fL' '-sS' '--max-time' '60' '-o' $bridgePath $BridgeUrl 2>$null | Out-Null
    if ($LASTEXITCODE -eq 0 -and (Test-Path $bridgePath) -and (Get-Item $bridgePath).Length -gt 5000) { $dlOk = $true }
  }
  if (-not $dlOk) { Invoke-WebRequest -UseBasicParsing -Uri $BridgeUrl -OutFile $bridgePath -TimeoutSec 60 -ErrorAction Stop }
  Say ("Bridge downloaded (" + (Get-Item $bridgePath).Length + " bytes)") 'DarkGray'
  $htmlDest = Join-Path $cacheDir 'phone-status.html'
  if ($curl) { & $curl.Source '-fL' '-sS' '--max-time' '60' '-o' $htmlDest $StatusHtmlUrl 2>$null | Out-Null }
  if (-not (Test-Path $htmlDest) -or (Get-Item $htmlDest).Length -lt 500) {
    Invoke-WebRequest -UseBasicParsing -Uri $StatusHtmlUrl -OutFile $htmlDest -TimeoutSec 60 -ErrorAction Stop
  }

  # 2. Restart phone bridge cleanly (laptop agent on 8766 is left running untouched if healthy)
  Say 'Restarting phone bridge with status page...' 'Cyan'
  $oldPidFile = Join-Path $cacheDir 'phone-bridge.pid'
  if (Test-Path $oldPidFile) {
    try { $op = [int](Get-Content $oldPidFile -Raw).Trim(); Stop-Process -Id $op -Force -ErrorAction SilentlyContinue } catch {}
  }
  try {
    $others = Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue | Where-Object {
      $_.ProcessId -ne $PID -and $_.CommandLine -and $_.CommandLine -match 'phone-bridge\.ps1'
    }
    foreach ($pr in $others) { Stop-Process -Id $pr.ProcessId -Force -ErrorAction SilentlyContinue }
  } catch {}
  Start-Sleep -Seconds 2
  & $adb forward --remove tcp:8767 2>$null | Out-Null
  & $adb reverse --remove tcp:8767 2>$null | Out-Null
  & $adb reverse tcp:8767 tcp:8767 2>$null | Out-Null

  $hostExe = (Get-Process -Id $PID).Path
  if (-not $hostExe) { $hostExe = 'powershell.exe' }
  $bArgs = '-NoProfile -ExecutionPolicy Bypass -File "' + $bridgePath + '" -AdbPath "' + $adb + '" -Port 8767 -Token ' + $token + ' -OutputDir "' + $Root + '"'
  $bProc = Start-HiddenProc $hostExe $bArgs $Root
  if ($bProc) { [IO.File]::WriteAllText($oldPidFile, [string]$bProc.Id) }

  # 3. Verify bridge online
  $ok = $false
  $deadline = (Get-Date).AddSeconds(35)
  while ((Get-Date) -lt $deadline -and -not $ok) {
    try {
      $h = Invoke-RestMethod -UseBasicParsing -Uri 'http://127.0.0.1:8767/health' -Headers @{ Authorization = "Bearer $token" } -TimeoutSec 3
      if ($h.status -eq 'ok') { $ok = $true; break }
    } catch {}
    Start-Sleep -Seconds 1
  }
  if (-not $ok) { throw 'Bridge did not answer on 127.0.0.1:8767. Is phone connected by USB?' }
  Say 'Phone bridge is ONLINE.' 'Green'

  # 4. Open green status page on the PHONE screen (via reverse tunnel + browser intent)
  & $adb reverse tcp:8767 tcp:8767 2>$null | Out-Null
  & $adb shell input keyevent KEYCODE_WAKEUP 2>$null | Out-Null
  & $adb shell input keyevent 82 2>$null | Out-Null
  & $adb shell am start -a android.intent.action.VIEW -d 'http://127.0.0.1:8767/' 2>&1 | Out-Null
  Say 'Opened green status page on PHONE browser (http://127.0.0.1:8767/).' 'Green'

  # 5. Open graph on LAPTOP browser
  $openUrl = ''
  $urlFile = Join-Path $Root 'open-dashboard-url.txt'
  if (Test-Path $urlFile) { $openUrl = (Get-Content $urlFile -Raw -Encoding UTF8).Trim() }
  if (-not $openUrl) {
    $launcher = Join-Path $Root 'AI-Monitor-Dashboard.html'
    if (Test-Path $launcher) { $openUrl = $launcher }
  }
  if ($openUrl) {
    try { Start-Process $openUrl } catch { Say ('Open manually on laptop: ' + $openUrl) 'Yellow' }
    Say 'Opened monitoring graph on LAPTOP browser.' 'Green'
  }

  Say '===============================================================' 'Green'
  Say ' DONE: laptop shows graph, phone shows green live status card.' 'Green'
  Say ' Keep USB connected. Phone screen can be locked.' 'Yellow'
  Say '===============================================================' 'Green'
} catch {
  Say ('ERROR: ' + $_.Exception.Message) 'Red'
  Say 'Send a photo of this window to chat.' 'Cyan'
}
if ($env:OS -eq 'Windows_NT') { try { Read-Host "`nPress Enter to close" } catch {} }
