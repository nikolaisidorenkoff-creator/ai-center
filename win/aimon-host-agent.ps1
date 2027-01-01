param(
  [string]$DeviceId = 'laptop-win',
  [int]$Port = 8766,
  [string]$Token = '',
  [string]$StateDir = ''
)
# Lightweight AI-Monitor host agent (laptop-win / ai-center). Exclusive TCP bind, cached fast metrics. Pure ASCII.
$ErrorActionPreference = 'Continue'
if (-not $StateDir) { $StateDir = $(if ($env:LOCALAPPDATA) { Join-Path $env:LOCALAPPDATA 'AI-Monitor' } else { Join-Path $HOME '.ai-monitor' }) }
New-Item -ItemType Directory -Force -Path $StateDir | Out-Null
$utf8 = New-Object System.Text.UTF8Encoding($false)
$logFile = Join-Path $StateDir ('host-agent-' + $DeviceId + '.log')
function HLog([string]$m) { try { [IO.File]::AppendAllText($logFile, ('[' + (Get-Date -Format 'HH:mm:ss') + '] ' + $m + "`r`n"), $utf8) } catch {} }
try { [IO.File]::WriteAllText((Join-Path $StateDir ('host-pid-' + $DeviceId + '.txt')), [string]$PID, $utf8) } catch {}
$tf = Join-Path $StateDir ('token-' + $DeviceId + '.txt')
if (-not $Token) { $Token = $(if (Test-Path $tf) { (Get-Content $tf -Raw).Trim() } else { '' }) }
if (-not $Token) { $Token = ([guid]::NewGuid().ToString('N') + [guid]::NewGuid().ToString('N')).Substring(0,40) }
try { [IO.File]::WriteAllText($tf, $Token, $utf8) } catch {}
$DeviceType = $(if ($DeviceId -eq 'ai-center') { 'ai' } else { 'laptop' })

$listener = $null
try {
  $listener = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Any, $Port)
  try { $listener.Server.ExclusiveAddressUse = $true } catch {}
  $listener.Start(64)
  HLog ('LISTENING on ' + $Port + ' pid=' + $PID)
} catch {
  HLog ('BIND FAILED on ' + $Port + ': ' + $_.Exception.Message)
  try { [IO.File]::WriteAllText((Join-Path $StateDir ('host-error-' + $DeviceId + '.txt')), $_.Exception.Message, $utf8) } catch {}
  exit 2
}

$cpuCounter = $null; $memCounter = $null
if ($env:OS -eq 'Windows_NT') {
  try { $cpuCounter = New-Object System.Diagnostics.PerformanceCounter('Processor', '% Processor Time', '_Total'); [void]$cpuCounter.NextValue() } catch {}
  try { $memCounter = New-Object System.Diagnostics.PerformanceCounter('Memory', 'Available MBytes'); [void]$memCounter.NextValue() } catch {}
}
$totalMemBytes = 0.0; $totalAt = [datetime]::MinValue
$batCache = $null; $batAt = [datetime]::MinValue
$gpuCache = $null; $gpuAt = [datetime]::MinValue
$bodyCache = ''; $bodyAt = [datetime]::MinValue
$lanIp = '127.0.0.1'
try {
  foreach ($ni in [System.Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()) {
    if ($ni.OperationalStatus -ne [System.Net.NetworkInformation.OperationalStatus]::Up) { continue }
    foreach ($ua in $ni.GetIPProperties().UnicastAddresses) { if ($ua.Address.AddressFamily -eq [System.Net.Sockets.AddressFamily]::InterNetwork) { $s = $ua.Address.ToString(); if ($s -notlike '127.*' -and $s -notlike '169.254.*') { $lanIp = $s; break } } }
  }
} catch {}

function Build-MetricsJson {
  $now = Get-Date
  if ($script:bodyCache -and (($now - $script:bodyAt).TotalMilliseconds -lt 1200)) { return $script:bodyCache }
  $cpuPct = 0.0
  if ($script:cpuCounter) { try { $cpuPct = [Math]::Round([double]$script:cpuCounter.NextValue(), 1) } catch {} }
  elseif (Test-Path '/proc/loadavg') {
    try { $l = [double]((Get-Content '/proc/loadavg' -Raw).Split(' ')[0]); $cpuPct = [Math]::Min(100.0, [Math]::Round($l * 100.0 / [Math]::Max(1, [Environment]::ProcessorCount), 1)) } catch {}
  }
  $totalMb = 0.0; $freeMb = 0.0
  if ($script:memCounter) { try { $freeMb = [double]$script:memCounter.NextValue() } catch {} }
  if (($now - $script:totalAt).TotalSeconds -gt 60 -or $script:totalMemBytes -le 0) {
    try { $os = Get-CimInstance Win32_OperatingSystem -ErrorAction Stop; $script:totalMemBytes = [double]$os.TotalVisibleMemorySize * 1024 } catch {}
    $script:totalAt = $now
  }
  if ($env:OS -ne 'Windows_NT') {
    try { $mi = Get-Content '/proc/meminfo' -Raw; if ($mi -match 'MemTotal:\s+(\d+)') { $script:totalMemBytes = [double]$Matches[1] * 1024 }; if ($mi -match 'MemAvailable:\s+(\d+)') { $freeMb = [double]$Matches[1] } } catch {}
  }
  $totalMb = $script:totalMemBytes / 1MB
  if (-not $freeMb -and $totalMb -gt 0) { $freeMb = $totalMb * 0.5 }
  $memPct = $(if ($totalMb -gt 0 -and $freeMb -ge 0) { [Math]::Round(($totalMb - $freeMb) / $totalMb * 100, 1) } else { 0 })
  $usedGb = [Math]::Round((($totalMb - $freeMb) * 1MB) / 1GB, 2); $totGb = [Math]::Round(($totalMb * 1MB) / 1GB, 2)
  $diskPct = 0; $diskFree = 0.0
  try { $drv = $(if ($env:SystemDrive) { $env:SystemDrive } else { '/' }); $di = New-Object System.IO.DriveInfo($drv); if ($di.TotalSize -gt 0) { $diskPct = [Math]::Round(($di.TotalSize - $di.AvailableFreeSpace) / $di.TotalSize * 100, 1); $diskFree = [Math]::Round($di.AvailableFreeSpace / 1GB, 1) } } catch {}
  if (($now - $script:batAt).TotalSeconds -gt 30) {
    $script:batCache = $null
    try { $b = Get-CimInstance Win32_Battery -ErrorAction Stop | Select-Object -First 1; if ($b) { $script:batCache = @{ percent = [double]$b.EstimatedChargeRemaining; charging = ($b.BatteryStatus -eq 2 -or $b.BatteryStatus -eq 6) } } } catch {}
    $script:batAt = $now
  }
  if (($now - $script:gpuAt).TotalSeconds -gt 20) {
    $script:gpuCache = $null
    try {
      $nv = Get-Command nvidia-smi -ErrorAction SilentlyContinue
      if ($nv) {
        $psi = New-Object System.Diagnostics.ProcessStartInfo($nv.Source, '--query-gpu=utilization.gpu,memory.used,memory.total,temperature.gpu --format=csv,noheader,nounits')
        $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardOutput = $true
        $p = [System.Diagnostics.Process]::Start($psi)
        $ot = $p.StandardOutput.ReadToEndAsync()
        if ($p.WaitForExit(1200)) {
          $rows = @($ot.Result -split "`r?`n" | Where-Object { $_ -match ',' })
          if ($rows.Count -gt 0) {
            $uSum = 0.0; $mSum = 0.0; $tSum = 0.0; $tMax = 0.0
            foreach ($r in $rows) { $c = $r.Split(','); $uSum += [double]$c[0]; $mSum += [double]$c[1]; $tSum += [double]$c[2]; if ([double]$c[3] -gt $tMax) { $tMax = [double]$c[3] } }
            $vPct = $(if ($tSum -gt 0) { [Math]::Round($mSum / $tSum * 100, 1) } else { 0 })
            $script:gpuCache = @{ percent = [Math]::Round($uSum / $rows.Count, 1); memory_percent = $vPct; temperature = $tMax }
          }
        } else { try { $p.Kill() } catch {} }
      }
    } catch {}
    $script:gpuAt = $now
  }
  $upt = $null
  try { $os2 = Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue; if ($os2 -and $os2.LastBootUpTime) { $upt = [int]((Get-Date) - $os2.LastBootUpTime).TotalSeconds } } catch {}
  $hname = $(if ($env:COMPUTERNAME) { $env:COMPUTERNAME } else { [Environment]::MachineName })
  $obj = @{
    id = $DeviceId; name = $(if ($DeviceId -eq 'ai-center') { 'AI-Center' } else { 'Windows Laptop' }); type = $DeviceType
    hostname = $hname; os = $(if ($env:OS -eq 'Windows_NT') { 'Windows' } else { 'Linux' }); os_version = [Environment]::OSVersion.Version.ToString()
    status = $(if ($cpuPct -ge 95 -or $memPct -ge 95) { 'warning' } else { 'healthy' })
    timestamp = (Get-Date).ToUniversalTime().ToString('o')
    cpu = @{ percent = $cpuPct; cores = [Environment]::ProcessorCount }
    memory = @{ percent = $memPct; used_gb = $usedGb; total_gb = $totGb }
    disk = @{ percent = $diskPct; free_gb = $diskFree }
    battery = $(if ($script:batCache) { $script:batCache } else { $null })
    gpu = $(if ($script:gpuCache) { $script:gpuCache } else { $null })
    network = @{ ip = $lanIp }; uptime_seconds = $upt
  }
  $script:bodyCache = ($obj | ConvertTo-Json -Depth 5 -Compress)
  $script:bodyAt = $now
  return $script:bodyCache
}

$pat = [byte[]]@(13,10,13,10)
while ($true) {
  $client = $null
  try {
    $client = $listener.AcceptTcpClient()
    $client.ReceiveTimeout = 2000; $client.SendTimeout = 2000; $client.NoDelay = $true
    $st = $client.GetStream(); $buf = New-Object byte[] 2048; $ms = New-Object System.IO.MemoryStream
    $sw = [Diagnostics.Stopwatch]::StartNew(); $idx = 0
    while ($sw.ElapsedMilliseconds -lt 2000 -and $ms.Length -lt 16384 -and $idx -lt 4) {
      $n = $st.Read($buf, 0, $buf.Length); if ($n -le 0) { break }; $ms.Write($buf, 0, $n)
      for ($i = 0; $i -lt $n; $i++) { $b = $buf[$i]; if ($b -eq $pat[$idx]) { $idx++ } elseif ($b -eq 13) { $idx = 1 } else { $idx = 0 }; if ($idx -ge 4) { break } }
    }
    $lines = ([Text.Encoding]::UTF8.GetString($ms.ToArray())) -split "`r`n"
    $method = 'GET'; $rawPath = '/'
    if ($lines.Count -gt 0 -and $lines[0]) { $pp = $lines[0] -split ' '; if ($pp.Count -ge 2) { $method = $pp[0].ToUpperInvariant(); $rawPath = $pp[1] } }
    $auth = ''
    for ($li = 1; $li -lt $lines.Count; $li++) { if ($lines[$li] -match '(?i)^Authorization:\s*(.+)$') { $auth = $Matches[1].Trim(); break } }
    $path = $rawPath.Split('?')[0].TrimEnd('/').ToLowerInvariant()
    $code = 200; $reason = 'OK'; $body = ''; $ct = 'application/json; charset=utf-8'
    if ($method -eq 'OPTIONS') { $code = 204; $reason = 'No Content' }
    elseif ($path -eq '/health') { $body = (@{ status = 'ok'; id = $DeviceId } | ConvertTo-Json -Compress) }
    elseif ($auth -ne ('Bearer ' + $Token)) { $code = 401; $reason = 'Unauthorized'; $body = '{"error":"unauthorized"}' }
    elseif ($path -eq '/metrics') { $body = Build-MetricsJson }
    else { $code = 404; $reason = 'Not Found'; $body = '{"error":"not found"}' }
    $bb = [Text.Encoding]::UTF8.GetBytes($body)
    $head = "HTTP/1.1 $code $reason`r`nContent-Type: $ct`r`nContent-Length: $($bb.Length)`r`nAccess-Control-Allow-Origin: *`r`nAccess-Control-Allow-Methods: GET, OPTIONS`r`nAccess-Control-Allow-Headers: Authorization, Content-Type`r`nAccess-Control-Allow-Private-Network: true`r`nCache-Control: no-store`r`nConnection: close`r`n`r`n"
    $hb = [Text.Encoding]::ASCII.GetBytes($head)
    $st.Write($hb, 0, $hb.Length); if ($method -ne 'HEAD' -and $bb.Length -gt 0) { $st.Write($bb, 0, $bb.Length) }; $st.Flush()
  } catch { HLog ('conn err: ' + $_.Exception.Message) } finally { if ($client) { try { $client.Close() } catch {} } }
}
