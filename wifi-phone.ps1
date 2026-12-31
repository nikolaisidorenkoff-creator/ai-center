# Switch phone monitoring from USB to Wi-Fi ADB (tcpip 5555) so phone keeps reporting with USB unplugged.
# Pure ASCII for irm | iex. Run on laptop PowerShell while USB is still connected.
$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'
try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch {}

$BridgeUrl = 'https://raw.githubusercontent.com/nikolaisidorenkoff-creator/ai-center/a5a06e5e8563b62603e59c1b2023c6a8b045036d/adb/phone-bridge.ps1'
$StatusHtmlUrl = 'https://raw.githubusercontent.com/nikolaisidorenkoff-creator/ai-center/c1bfda8486595938fb9f49c0e193b6103d342c3a/adb/phone-status.html'
$CollectorUrl = 'https://raw.githubusercontent.com/nikolaisidorenkoff-creator/ai-center/edb7c26a4ccb588eb766d1fb225bad903f6fadde/adb/aimon_collect.sh'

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

function Get-RemoteFile([string]$Url, [string]$Dest) {
  $curl = Get-Command curl.exe -ErrorAction SilentlyContinue
  if (-not $curl) { $curl = Get-Command curl -ErrorAction SilentlyContinue }
  $ok = $false
  if ($curl -and $curl.CommandType -eq 'Application') {
    & $curl.Source '-fL' '-sS' '--max-time' '60' '-o' $Dest $Url 2>$null | Out-Null
    if ($LASTEXITCODE -eq 0 -and (Test-Path $Dest)) { $ok = $true }
  }
  if (-not $ok) { Invoke-WebRequest -UseBasicParsing -Uri $Url -OutFile $Dest -TimeoutSec 60 -ErrorAction Stop }
}

try {
  Say '=== Switch phone from USB to Wi-Fi monitoring ===' 'Green'

  $adb = Join-Path $cacheDir 'platform-tools\adb.exe'
  if (-not (Test-Path $adb)) {
    $f = Get-ChildItem -Path $cacheDir -Recurse -Filter adb.exe -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($f) { $adb = $f.FullName } else { $adb = 'adb' }
  }
  & $adb start-server 2>$null | Out-Null

  $devLines = (& $adb devices 2>$null) -split "`n"
  $usbSerial = $null
  foreach ($l in $devLines) {
    $t = $l.Trim()
    if ($t -match '\s+device$' -and $t -notmatch ':') { $usbSerial = ($t -split '\s+')[0]; break }
  }

  $target = ''
  $targetFile = Join-Path $cacheDir 'phone-wifi-target.txt'
  if (Test-Path $targetFile) { $target = (Get-Content $targetFile -Raw).Trim() }

  if ($usbSerial) {
    Say ("USB phone found: " + $usbSerial) 'Cyan'
    $wlanOut = ((& $adb -s $usbSerial shell ip -4 addr show wlan0 2>$null) -join "`n")
    $mIp = [regex]::Match($wlanOut, 'inet\s+(\d+\.\d+\.\d+\.\d+)')
    $phoneIp = ''
    if ($mIp.Success) { $phoneIp = $mIp.Groups[1].Value }
    if (-not $phoneIp -or $phoneIp -like '169.254.*') {
      Say 'Phone Wi-Fi IP not found yet - enabling Wi-Fi via ADB...' 'Yellow'
      & $adb -s $usbSerial shell svc wifi enable 2>$null | Out-Null
      Start-Sleep -Seconds 8
      $wlanOut = ((& $adb -s $usbSerial shell ip -4 addr show wlan0 2>$null) -join "`n")
      $mIp = [regex]::Match($wlanOut, 'inet\s+(\d+\.\d+\.\d+\.\d+)')
      if ($mIp.Success) { $phoneIp = $mIp.Groups[1].Value }
    }
    if (-not $phoneIp) {
      throw 'Phone has no Wi-Fi IP. Turn ON Wi-Fi on phone and connect it to the same Wi-Fi network as the laptop, then run this command again.'
    }
    Say ("Phone Wi-Fi IP: " + $phoneIp) 'Cyan'
    $target = $phoneIp + ':5555'

    Say 'Enabling ADB over Wi-Fi (tcpip 5555) via USB...' 'Cyan'
    & $adb -s $usbSerial tcpip 5555 2>&1 | ForEach-Object { Say ([string]$_) 'DarkGray' }
    Start-Sleep -Seconds 4
  } elseif (-not $target) {
    throw 'Phone is already unplugged from USB and Wi-Fi address is unknown. Plug USB once for 20 seconds and run this script again.'
  }

  [IO.File]::WriteAllText($targetFile, $target, $utf8)
  Say ("Connecting laptop to phone over Wi-Fi: " + $target) 'Cyan'
  & $adb connect $target 2>&1 | ForEach-Object { Say ([string]$_) 'DarkGray' }

  $wifiOk = $false
  $deadline = (Get-Date).AddSeconds(25)
  while ((Get-Date) -lt $deadline -and -not $wifiOk) {
    $dl = ((& $adb devices 2>$null) -join "`n")
    if ($dl -match [regex]::Escape($target) + '\s+device') { $wifiOk = $true; break }
    if ($dl -match [regex]::Escape($target) + '\s+unauthorized') {
      Say 'Check phone screen: tap ALLOW on wireless debugging permission dialog!' 'Yellow'
    }
    Start-Sleep -Seconds 2
  }
  if (-not $wifiOk) { throw "Phone did not answer over Wi-Fi at $target. Make sure phone Wi-Fi is ON and on same network as laptop." }
  Say ("Wi-Fi ADB connected: " + $target + " (works without USB)") 'Green'

  # Ensure collector script is present on phone
  $collectorLocal = Join-Path $cacheDir 'aimon_collect.sh'
  Get-RemoteFile $CollectorUrl $collectorLocal
  $shText = [IO.File]::ReadAllText($collectorLocal) -replace "`r`n", "`n"
  [IO.File]::WriteAllText($collectorLocal, $shText, $utf8)
  & $adb -s $target push $collectorLocal /data/local/tmp/aimon_collect.sh 2>$null | Out-Null
  & $adb -s $target shell chmod 755 /data/local/tmp/aimon_collect.sh 2>$null | Out-Null

  # Token
  $token = ''
  $tokenFile = Join-Path $cacheDir 'phone-token.txt'
  if (Test-Path $tokenFile) { $token = (Get-Content $tokenFile -Raw).Trim() }
  if (-not $token) {
    $token = ([guid]::NewGuid().ToString('N') + [guid]::NewGuid().ToString('N')).Substring(0, 40)
    [IO.File]::WriteAllText($tokenFile, $token, $utf8)
  }

  # Updated bridge with TargetSerial
  $bridgePath = Join-Path $Root 'phone-bridge.ps1'
  Get-RemoteFile $BridgeUrl $bridgePath
  try { Get-RemoteFile $StatusHtmlUrl (Join-Path $cacheDir 'phone-status.html') } catch {}

  Say 'Restarting bridge on Wi-Fi target...' 'Cyan'
  $pidFile = Join-Path $cacheDir 'phone-bridge.pid'
  if (Test-Path $pidFile) { try { Stop-Process -Id ([int](Get-Content $pidFile -Raw).Trim()) -Force -ErrorAction SilentlyContinue } catch {} }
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
  $bArgs = '-NoProfile -ExecutionPolicy Bypass -File "' + $bridgePath + '" -AdbPath "' + $adb + '" -Port 8767 -Token ' + $token + ' -OutputDir "' + $Root + '" -TargetSerial "' + $target + '"'
  $bProc = Start-HiddenProc $hostExe $bArgs $Root
  if ($bProc) { [IO.File]::WriteAllText($pidFile, [string]$bProc.Id, $utf8) }

  $bridgeOk = $false
  $bd = (Get-Date).AddSeconds(35)
  while ((Get-Date) -lt $bd -and -not $bridgeOk) {
    try {
      $m = Invoke-RestMethod -UseBasicParsing -Uri 'http://127.0.0.1:8767/metrics' -Headers @{ Authorization = "Bearer $token" } -TimeoutSec 3
      if ($m.id -eq 'phone-main') { $bridgeOk = $true; break }
    } catch {}
    Start-Sleep -Seconds 1
  }
  if (-not $bridgeOk) { throw 'Bridge did not return phone metrics over Wi-Fi. Check Wi-Fi on phone and laptop.' }
  Say 'Bridge verified phone data over Wi-Fi!' 'Green'

  # Update Startup script to include Wi-Fi target for bridge
  $bgScript = Join-Path $Root 'start-monitor-background.ps1'
  $bgContent = @'
param([string]$Root = (Join-Path $env:LOCALAPPDATA 'AI-Monitor-Kit'))
$ErrorActionPreference = 'SilentlyContinue'
$cacheDir = Join-Path $Root 'cache'
New-Item -ItemType Directory -Force -Path $cacheDir | Out-Null
$adb = Join-Path $cacheDir 'platform-tools\adb.exe'
if (-not (Test-Path $adb)) { $adb = 'adb' }
$hostExe = (Get-Process -Id $PID).Path
if (-not $hostExe) { $hostExe = 'powershell.exe' }
function Test-PO([int]$p) {
  $c = New-Object System.Net.Sockets.TcpClient
  try { $r = $c.BeginConnect('127.0.0.1', $p, $null, $null); if ($r.AsyncWaitHandle.WaitOne(500)) { $c.EndConnect($r); return $true }; return $false } catch { return $false } finally { $c.Close() }
}
$target = ''
$tfTarget = Join-Path $cacheDir 'phone-wifi-target.txt'
if (Test-Path $tfTarget) { $target = (Get-Content $tfTarget -Raw).Trim() }
if (-not (Test-PO 8767)) {
  $bp = Join-Path $Root 'phone-bridge.ps1'
  $tf = Join-Path $cacheDir 'phone-token.txt'
  $tk = if (Test-Path $tf) { (Get-Content $tf -Raw).Trim() } else { '' }
  if (Test-Path $bp) {
    $a = '-NoProfile -ExecutionPolicy Bypass -File "' + $bp + '" -AdbPath "' + $adb + '" -Port 8767 -Token ' + $tk + ' -OutputDir "' + $Root + '"'
    if ($target) { $a += ' -TargetSerial "' + $target + '"' }
    Start-Process -FilePath $hostExe -ArgumentList $a -WorkingDirectory $Root -WindowStyle Hidden -RedirectStandardOutput (Join-Path $cacheDir 'bg-8767.out.log') -RedirectStandardError (Join-Path $cacheDir 'bg-8767.err.log')
  }
}
foreach ($la in @(@('laptop-win','laptop',8766), @('ai-center','ai',8765))) {
  if (-not (Test-PO $la[2])) {
    $ls = Join-Path $Root 'agent-windows.ps1'
    if (Test-Path $ls) {
      $a2 = '-NoProfile -ExecutionPolicy Bypass -File "' + $ls + '" -DeviceId ' + $la[0] + ' -DeviceType ' + $la[1] + ' -Port ' + $la[2] + ' -OutputDir "' + $Root + '"'
      Start-Process -FilePath $hostExe -ArgumentList $a2 -WorkingDirectory $Root -WindowStyle Hidden -RedirectStandardOutput (Join-Path $cacheDir ('bg-' + $la[2] + '.out.log')) -RedirectStandardError (Join-Path $cacheDir ('bg-' + $la[2] + '.err.log'))
    }
  }
}
'@
  [IO.File]::WriteAllText($bgScript, $bgContent, $utf8)
  try {
    $ws = New-Object -ComObject WScript.Shell
    $startupDir = [Environment]::GetFolderPath('Startup')
    if ($startupDir) {
      $sl = $ws.CreateShortcut((Join-Path $startupDir 'AI-Monitor.lnk'))
      $sl.TargetPath = $hostExe
      $sl.Arguments = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $bgScript + '"'
      $sl.WorkingDirectory = $Root
      $sl.Save()
    }
  } catch {}

  # Open graph on laptop so user sees phone still online
  $openUrl = ''
  $urlFile = Join-Path $Root 'open-dashboard-url.txt'
  if (Test-Path $urlFile) { $openUrl = (Get-Content $urlFile -Raw -Encoding UTF8).Trim() }
  if ($openUrl) { try { Start-Process $openUrl } catch {} }

  Say '===============================================================' 'Green'
  Say (" SUCCESS! Phone now monitored over Wi-Fi: " + $target) 'Green'
  Say ' YOU CAN UNPLUG THE USB CABLE NOW - data keeps flowing.' 'Green'
  Say ' Condition: phone Wi-Fi ON and same Wi-Fi network as laptop.' 'Yellow'
  Say ' Note: after phone reboot, Wi-Fi ADB may need one USB plug-in' 'Yellow'
  Say ' (run this same command once with USB connected).' 'Yellow'
  Say '===============================================================' 'Green'
} catch {
  Say ('ERROR: ' + $_.Exception.Message) 'Red'
  Say 'Send a photo of PowerShell window to chat.' 'Cyan'
}
if ($env:OS -eq 'Windows_NT') { try { Read-Host "`nPress Enter to close" } catch {} }
