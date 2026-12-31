param(
  [string]$DeviceId = 'laptop-win',
  [string]$DeviceType = 'laptop',
  [string]$Name = 'Ноутбук Windows',
  [int]$Port = 8766,
  [string]$OutputDir = ''
)
# Runs WITHOUT administrator rights (TcpListener on raw sockets, state in LOCALAPPDATA).
$ErrorActionPreference = 'Continue'

if (-not $OutputDir) { $OutputDir = Split-Path -Parent $MyInvocation.MyCommand.Path }
if (-not $OutputDir) { $OutputDir = (Get-Location).Path }

$stateDir = if ($env:LOCALAPPDATA) { Join-Path $env:LOCALAPPDATA 'AI-Monitor' } else { Join-Path $HOME '.ai-monitor' }
New-Item -ItemType Directory -Force -Path $stateDir | Out-Null
[IO.File]::WriteAllText((Join-Path $stateDir ("pid-" + $DeviceId + ".txt")), [string]$PID)

$logPath = Join-Path $stateDir ("agent-" + $DeviceId + ".log")
function Log-Agent([string]$msg) {
  try { [IO.File]::AppendAllText($logPath, ("[{0}] {1}`r`n" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $msg), [Text.Encoding]::UTF8) } catch {}
}
Log-Agent "Starting agent $DeviceId on port $Port (PID $PID), output $OutputDir"

$tokenFile = Join-Path $stateDir ("token-" + $DeviceId + ".txt")
if (Test-Path $tokenFile) {
  $Token = (Get-Content $tokenFile -Raw).Trim()
}
if (-not $Token -or $Token.Length -lt 16) {
  $Token = ([guid]::NewGuid().ToString('N') + [guid]::NewGuid().ToString('N')).Substring(0, 40)
  [IO.File]::WriteAllText($tokenFile, $Token, [Text.Encoding]::ASCII)
}

function Get-LanIp {
  if ($env:OS -eq 'Windows_NT') {
    try {
      $ip = Get-NetIPAddress -AddressFamily IPv4 -ErrorAction Stop | Where-Object { $_.IPAddress -notlike '127.*' -and $_.IPAddress -notlike '169.254.*' -and $_.PrefixOrigin -ne 'WellKnown' } | Select-Object -First 1 -ExpandProperty IPAddress
      if ($ip) { return $ip }
    } catch {}
  }
  return '127.0.0.1'
}
$LanIp = Get-LanIp

function Get-MetricsPayload {
  $cpuLoad = 0.0
  if ($env:OS -eq 'Windows_NT') {
    try { $cpuLoad = [double]((Get-CimInstance Win32_Processor -ErrorAction Stop | Measure-Object -Property LoadPercentage -Average).Average) } catch {}
  }
  $totalBytes = 0.0; $freeBytes = 0.0; $bootTime = $null
  if ($env:OS -eq 'Windows_NT') {
    try {
      $os = Get-CimInstance Win32_OperatingSystem -ErrorAction Stop
      $totalBytes = [double]$os.TotalVisibleMemorySize * 1024
      $freeBytes = [double]$os.FreePhysicalMemory * 1024
      $bootTime = $os.LastBootUpTime
    } catch {}
  } elseif (Test-Path '/proc/meminfo') {
    try {
      $mi = Get-Content '/proc/meminfo' -Raw
      if ($mi -match 'MemTotal:\s+(\d+)') { $totalBytes = [double]$Matches[1] * 1024 }
      if ($mi -match 'MemAvailable:\s+(\d+)') { $freeBytes = [double]$Matches[1] * 1024 }
      $up = [int]([double]((Get-Content '/proc/uptime' -Raw).Split(' ')[0]))
      $bootTime = (Get-Date).AddSeconds(-$up)
    } catch {}
  }
  $usedBytes = [Math]::Max(0, $totalBytes - $freeBytes)
  $memPct = $null
  if ($totalBytes -gt 0) { $memPct = [Math]::Round($usedBytes / $totalBytes * 100, 1) }

  $diskPct = $null; $diskFree = $null
  try {
    $di = [IO.DriveInfo]::new($(if ($env:SystemDrive) { $env:SystemDrive } else { '/' }))
    if ($di.TotalSize -gt 0) {
      $diskPct = [Math]::Round(($di.TotalSize - $di.AvailableFreeSpace) / $di.TotalSize * 100, 1)
      $diskFree = [Math]::Round($di.AvailableFreeSpace / 1GB, 1)
    }
  } catch {}

  $battery = $null
  if ($env:OS -eq 'Windows_NT') {
    try {
      $b = Get-CimInstance Win32_Battery -ErrorAction Stop | Select-Object -First 1
      if ($b) {
        $charging = ($b.BatteryStatus -eq 2 -or $b.BatteryStatus -eq 6 -or $b.BatteryStatus -eq 7 -or $b.BatteryStatus -eq 9)
        $battery = @{ percent = [double]$b.EstimatedChargeRemaining; charging = [bool]$charging }
      }
    } catch {}
  }

  $gpu = $null
  try {
    $nvsmi = Get-Command nvidia-smi -ErrorAction SilentlyContinue
    if ($nvsmi) {
      $lines = & $nvsmi.Source --query-gpu=utilization.gpu,memory.used,memory.total,temperature.gpu --format=csv,noheader,nounits 2>$null
      $rows = @($lines | Where-Object { $_ -match ',' })
      if ($rows.Count -gt 0) {
        $us = @(); $mu = 0.0; $mt = 0.0; $tm = 0.0
        foreach ($r in $rows) {
          $p = $r.Split(',')
          $us += [double]$p[0]; $mu += [double]$p[1]; $mt += [double]$p[2]
          if ([double]$p[3] -gt $tm) { $tm = [double]$p[3] }
        }
        $vramPct = 0.0
        if ($mt -gt 0) { $vramPct = [Math]::Round($mu / $mt * 100, 1) }
        $gpu = @{ count = $rows.Count; percent = [Math]::Round((($us | Measure-Object -Average).Average), 1); memory_percent = $vramPct; temperature = $tm }
      }
    }
  } catch {}

  $uptime = $null
  if ($bootTime) { try { $uptime = [int]((Get-Date) - $bootTime).TotalSeconds } catch {} }
  return @{
    id = $DeviceId
    name = $Name
    type = $DeviceType
    hostname = $(if ($env:COMPUTERNAME) { $env:COMPUTERNAME } else { [Environment]::MachineName })
    os = $(if ($env:OS -eq 'Windows_NT') { 'Windows' } else { [Environment]::OSVersion.Platform.ToString() })
    os_version = [Environment]::OSVersion.Version.ToString()
    status = 'healthy'
    timestamp = (Get-Date).ToUniversalTime().ToString('o')
    cpu = @{ percent = [Math]::Round($cpuLoad, 1); cores = [Environment]::ProcessorCount }
    memory = @{ percent = $memPct; used_gb = [Math]::Round($usedBytes / 1GB, 2); total_gb = [Math]::Round($totalBytes / 1GB, 2) }
    disk = @{ percent = $diskPct; free_gb = $diskFree }
    battery = $battery
    gpu = $gpu
    network = @{ ip = $LanIp }
    uptime_seconds = $uptime
  }
}

$localUrl = "http://127.0.0.1:$Port"
$urls = @{}; $tokens = @{}; $altUrls = @{}
$urls[$DeviceId] = $localUrl
if ($LanIp -ne '127.0.0.1') { $altUrls[$DeviceId] = "http://${LanIp}:$Port" }
$tokens[$DeviceId] = $Token
$cfg = @{ version = 1; urls = $urls; altUrls = $altUrls; tokens = $tokens }
$utf8 = [System.Text.UTF8Encoding]::new($false)
$jsonText = $cfg | ConvertTo-Json -Depth 5
try { [IO.File]::WriteAllText((Join-Path $OutputDir ("connection-" + $DeviceId + ".json")), $jsonText, $utf8) } catch { Log-Agent ("Cannot write connection json: " + $_.Exception.Message) }

$listener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Any, $Port)
$listener.Server.SetSocketOption([System.Net.Sockets.SocketOptionLevel]::Socket, [System.Net.Sockets.SocketOptionName]::ReuseAddress, $true)
try {
  $listener.Start(64)
} catch {
  Log-Agent ("Listener start failed: " + $_.Exception.Message)
  try { [IO.File]::WriteAllText((Join-Path $stateDir ("error-" + $DeviceId + ".log")), $_.Exception.Message, $utf8) } catch {}
  exit 1
}
Log-Agent "Listening on $localUrl (LAN $LanIp)"

$pattern = [byte[]]@(13,10,13,10)
while ($true) {
  $client = $null
  try {
    $client = $listener.AcceptTcpClient()
    $client.ReceiveTimeout = 3000
    $client.SendTimeout = 3000
    $client.NoDelay = $true
    $stream = $client.GetStream()
    $buf = New-Object byte[] 4096
    $ms = New-Object System.IO.MemoryStream
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $idx = 0
    while ($sw.ElapsedMilliseconds -lt 3000 -and $ms.Length -lt 32768 -and $idx -lt 4) {
      $n = $stream.Read($buf, 0, $buf.Length)
      if ($n -le 0) { break }
      $ms.Write($buf, 0, $n)
      for ($i = 0; $i -lt $n; $i++) {
        $b = $buf[$i]
        if ($b -eq $pattern[$idx]) { $idx++ } elseif ($b -eq 13) { $idx = 1 } else { $idx = 0 }
        if ($idx -ge 4) { break }
      }
    }
    $reqText = [Text.Encoding]::UTF8.GetString($ms.ToArray())
    $lines = $reqText -split "`r`n"
    $method = ''; $rawPath = ''
    if ($lines.Count -gt 0) {
      $parts = $lines[0] -split ' '
      if ($parts.Count -ge 2) { $method = $parts[0].ToUpperInvariant(); $rawPath = $parts[1] }
    }
    $auth = ''
    for ($li = 1; $li -lt $lines.Count; $li++) {
      if ($lines[$li] -match '(?i)^Authorization:\s*(.+)$') { $auth = $Matches[1].Trim(); break }
    }
    $path = $rawPath.Split('?')[0].TrimEnd('/').ToLowerInvariant()
    $statusCode = 200; $reason = 'OK'
    if ($method -eq 'OPTIONS') {
      $statusCode = 204; $reason = 'No Content'; $bodyText = ''
    } elseif ($auth -ne ('Bearer ' + $Token)) {
      $statusCode = 401; $reason = 'Unauthorized'; $bodyText = '{"error":"unauthorized"}'
    } elseif ($path -eq '/health') {
      $bodyText = (@{ status = 'ok'; id = $DeviceId; timestamp = (Get-Date).ToUniversalTime().ToString('o') } | ConvertTo-Json -Depth 4 -Compress)
    } elseif ($path -eq '/metrics') {
      $bodyText = (Get-MetricsPayload | ConvertTo-Json -Depth 6 -Compress)
    } else {
      $statusCode = 404; $reason = 'Not Found'; $bodyText = '{"error":"not found"}'
    }
    $bodyBytes = if ($bodyText) { [Text.Encoding]::UTF8.GetBytes($bodyText) } else { New-Object byte[] 0 }
    $head = "HTTP/1.1 $statusCode $reason`r`n" +
      "Content-Type: application/json; charset=utf-8`r`n" +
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
    # Per-connection errors must never kill the listener
  } finally {
    if ($client) { try { $client.Close() } catch {} }
  }
}
