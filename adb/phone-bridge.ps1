param(
  [string]$AdbPath = 'adb',
  [int]$Port = 8767,
  [string]$Token = '',
  [string]$OutputDir = '',
  [string]$DeviceId = 'phone-main',
  [double]$PollSeconds = 2.5,
  [string]$TargetSerial = ''
)
# Phone HTTP bridge: serves /health and /metrics on 127.0.0.1 by polling phone over ADB shell.
# No Termux, no Python on phone, no admin rights needed on Windows.
$ErrorActionPreference = 'Continue'
if (-not $OutputDir) { $OutputDir = $env:LOCALAPPDATA }
if (-not $OutputDir) { $OutputDir = $HOME }
$cacheDir = Join-Path $OutputDir 'cache'
New-Item -ItemType Directory -Force -Path $cacheDir -ErrorAction SilentlyContinue | Out-Null
$logFile = Join-Path $cacheDir 'phone-bridge.log'
$statusFile = Join-Path $cacheDir 'phone-bridge-status.txt'
$utf8 = New-Object System.Text.UTF8Encoding($false)

function Bridge-Log([string]$msg) {
  try {
    if (Test-Path $logFile) {
      $fi = Get-Item $logFile
      if ($fi.Length -gt 262144) { [IO.File]::WriteAllText($logFile, '', $utf8) }
    }
    [IO.File]::AppendAllText($logFile, ('[{0}] {1}' -f (Get-Date -Format 'HH:mm:ss'), $msg) + "`r`n", $utf8)
  } catch {}
}

# Single-instance guard via named mutex (abandoned mutex on process exit is fine: we exit immediately if not created new)
$createdNew = $false
$mutex = New-Object System.Threading.Mutex($true, ('Local\AIMonitorPhoneBridge_' + $Port), ([ref]$createdNew))
if (-not $createdNew) {
  Bridge-Log 'Another bridge instance is already running on this port. Exiting duplicate.'
  exit 0
}

# Remove stale ADB port forward on our port (from older installers) so our TcpListener can bind 127.0.0.1:Port
try { & $AdbPath forward --remove ("tcp:" + $Port) 2>$null | Out-Null } catch {}
$isNetTarget = ($TargetSerial -match '^\d+\.\d+\.\d+\.\d+:\d+$')
if ($isNetTarget) { try { & $AdbPath connect $TargetSerial 2>$null | Out-Null } catch {} }

function Invoke-PhoneShell([string]$Cmd) {
  if ($script:TargetSerial) { return ((& $script:AdbPath -s $script:TargetSerial shell $Cmd 2>$null) -join '') }
  return ((& $script:AdbPath shell $Cmd 2>$null) -join '')
}
function Ensure-AdbReverse {
  $revArgs = @()
  if ($script:TargetSerial) { $revArgs = @('-s', $script:TargetSerial) }
  foreach ($m in @(@('tcp:18767', ("tcp:" + $script:Port)), @('tcp:18766', 'tcp:8766'), @('tcp:18765', 'tcp:8765'))) {
    try { & $script:AdbPath @revArgs reverse $m[0] $m[1] 2>$null | Out-Null } catch {}
  }
}
$remoteCmd = 'sh /data/local/tmp/aimon_collect.sh'
$statusHtmlFile = Join-Path $cacheDir 'phone-status.html'
$statusHtml = ''
try { if (Test-Path $statusHtmlFile) { $statusHtml = [IO.File]::ReadAllText($statusHtmlFile, [Text.Encoding]::UTF8) } } catch {}
$graphHtmlFile = Join-Path $OutputDir 'dashboard.html'
$graphHtml = ''
try { if (Test-Path $graphHtmlFile) { $graphHtml = [IO.File]::ReadAllText($graphHtmlFile, [Text.Encoding]::UTF8) } } catch {}
$lastReverseMs = [long]-100000
$metricsBody = $null
$metricsTime = $null

function Update-PhoneCache {
  $raw = $null
  try { $raw = Invoke-PhoneShell $remoteCmd } catch { $raw = '' }
  if (-not $raw -and $script:isNetTarget) {
    try { & $script:AdbPath connect $script:TargetSerial 2>$null | Out-Null; Start-Sleep -Milliseconds 600; $raw = Invoke-PhoneShell $remoteCmd } catch {}
  }
  if ($raw) { $raw = ($raw -join '') }
  if (-not $raw) { return $false }
  $i = $raw.IndexOf('{')
  $j = $raw.LastIndexOf('}')
  if ($i -lt 0 -or $j -le $i) { return $false }
  $json = $raw.Substring($i, $j - $i + 1).Trim()
  try {
    $obj = $json | ConvertFrom-Json -ErrorAction Stop
    if ($obj.id -ne 'phone-main') { return $false }
    $script:metricsBody = $json
    $script:metricsTime = Get-Date
    [IO.File]::WriteAllText($statusFile, ('OK ' + $metricsTime.ToString('o')) , $utf8)
    [IO.File]::WriteAllText((Join-Path $cacheDir 'phone-metrics-latest.json'), $json, $utf8)
    return $true
  } catch {
    Bridge-Log ('Parse error: ' + $_.Exception.Message)
    return $false
  }
}

# Initial collection (try up to 15s so bridge always starts with data)
$initDeadline = (Get-Date).AddSeconds(15)
while ((Get-Date) -lt $initDeadline) {
  if (Update-PhoneCache) { break }
  Start-Sleep -Milliseconds 800
}
Bridge-Log ('Bridge starting. Initial phone data ready: ' + [bool]$metricsBody)

$listener = $null
function Ensure-Listener {
  if ($script:listener -ne $null) { return $true }
  try {
    $l = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Loopback, $Port)
    $l.Server.SetSocketOption([System.Net.Sockets.SocketOptionLevel]::Socket, [System.Net.Sockets.SocketOptionName]::ReuseAddress, $true)
    $l.Start(64)
    $script:listener = $l
    Bridge-Log ("Listening on http://127.0.0.1:$Port")
    return $true
  } catch {
    Bridge-Log ('Bind failed on port ' + $Port + ': ' + $_.Exception.Message)
    return $false
  }
}

$sw = [Diagnostics.Stopwatch]::StartNew()
$lastPollMs = [long]-100000
$reqPattern = [byte[]]@(13,10,13,10)

while ($true) {
  if (-not (Ensure-Listener)) { Start-Sleep -Seconds 3; continue }
  try {
    if (($sw.ElapsedMilliseconds - $lastPollMs) -ge [int]($PollSeconds * 1000)) {
      $lastPollMs = $sw.ElapsedMilliseconds
      Update-PhoneCache | Out-Null
      if (($sw.ElapsedMilliseconds - $lastReverseMs) -ge 15000) {
        $lastReverseMs = $sw.ElapsedMilliseconds
        Ensure-AdbReverse
      }
    }
    while ($listener.Pending()) {
      $client = $null
      try {
        $client = $listener.AcceptTcpClient()
        $client.ReceiveTimeout = 2000
        $client.SendTimeout = 2000
        $client.NoDelay = $true
        $stream = $client.GetStream()
        $buf = New-Object byte[] 2048
        $ms = New-Object System.IO.MemoryStream
        $reqSw = [Diagnostics.Stopwatch]::StartNew()
        $idx = 0
        while ($reqSw.ElapsedMilliseconds -lt 2000 -and $ms.Length -lt 16384 -and $idx -lt 4) {
          $n = $stream.Read($buf, 0, $buf.Length)
          if ($n -le 0) { break }
          $ms.Write($buf, 0, $n)
          $start = [Math]::Max(0, [int]($ms.Length - $n - 3))
          for ($k = $start; $k -lt $ms.Length; $k++) {
            $b = $ms.GetBuffer()[$k]
            if ($b -eq $reqPattern[$idx]) { $idx++ } elseif ($b -eq 13) { $idx = 1 } else { $idx = 0 }
            if ($idx -ge 4) { break }
          }
        }
        $reqText = [Text.Encoding]::UTF8.GetString($ms.ToArray())
        $lines = $reqText -split "`r`n"
        $method = ''; $rawPath = ''
        if ($lines.Count -gt 0 -and $lines[0]) {
          $parts = $lines[0] -split ' '
          if ($parts.Count -ge 2) { $method = $parts[0].ToUpperInvariant(); $rawPath = $parts[1] }
        }
        $auth = ''
        for ($li = 1; $li -lt $lines.Count; $li++) {
          if ($lines[$li] -match '(?i)^Authorization:\s*(.+)$') { $auth = $Matches[1].Trim(); break }
        }
        $path = $rawPath.Split('?')[0].TrimEnd('/').ToLowerInvariant()
        $statusCode = 200; $reason = 'OK'; $bodyText = ''; $contentType = 'application/json; charset=utf-8'
        if ($path -eq '/graph' -or $path -eq '/dashboard' -or $path -eq '/dashboard.html') {
          try { if (Test-Path $graphHtmlFile) { $fresh = [IO.File]::ReadAllText($graphHtmlFile, [Text.Encoding]::UTF8); if ($fresh) { $graphHtml = $fresh } } } catch {}
          if ($graphHtml) { $bodyText = $graphHtml; $contentType = 'text/html; charset=utf-8' }
          else { $statusCode = 404; $reason = 'Not Found'; $bodyText = '{"error":"graph html missing"}' }
        } elseif ($path -eq '' -or $path -eq '/' -or $path -eq '/status' -or $path -eq '/status.html') {
          $bodyText = $statusHtml.Replace('__TOKEN__', $Token)
          $contentType = 'text/html; charset=utf-8'
        } elseif ($method -eq 'OPTIONS') {
          $statusCode = 204; $reason = 'No Content'; $bodyText = ''
        } elseif ($Token -and $auth -ne ('Bearer ' + $Token)) {
          $statusCode = 401; $reason = 'Unauthorized'; $bodyText = '{"error":"unauthorized"}'
        } elseif ($path -eq '/health') {
          if ($metricsBody) {
            $bodyText = (@{ status = 'ok'; id = $DeviceId; timestamp = (Get-Date).ToUniversalTime().ToString('o') } | ConvertTo-Json -Compress)
          } else {
            $statusCode = 503; $reason = 'Service Unavailable'; $bodyText = '{"status":"starting"}'
          }
        } elseif ($path -eq '/metrics') {
          if ($metricsBody) { $bodyText = $metricsBody }
          else { $statusCode = 503; $reason = 'Service Unavailable'; $bodyText = '{"error":"collecting"}' }
        } else {
          $statusCode = 404; $reason = 'Not Found'; $bodyText = '{"error":"not found"}'
        }
        $bodyBytes = [Text.Encoding]::UTF8.GetBytes($bodyText)
        $head = "HTTP/1.1 $statusCode $reason`r`n" +
          "Content-Type: $contentType`r`n" +
          "Content-Length: $($bodyBytes.Length)`r`n" +
          "Access-Control-Allow-Origin: *`r`n" +
          "Access-Control-Allow-Methods: GET, OPTIONS`r`n" +
          "Access-Control-Allow-Headers: Authorization, Content-Type`r`n" +
          "Access-Control-Allow-Private-Network: true`r`n" +
          "Cache-Control: no-store`r`n" +
          "Connection: close`r`n`r`n"
        $headBytes = [Text.Encoding]::ASCII.GetBytes($head)
        $stream.Write($headBytes, 0, $headBytes.Length)
        if ($bodyBytes.Length -gt 0 -and $method -ne 'HEAD') { $stream.Write($bodyBytes, 0, $bodyBytes.Length) }
        $stream.Flush()
      } catch {
      } finally {
        if ($client -ne $null) { try { $client.Close() } catch {} }
      }
    }
  } catch {
    Bridge-Log ('Loop error: ' + $_.Exception.Message)
  }
  Start-Sleep -Milliseconds 50
}
