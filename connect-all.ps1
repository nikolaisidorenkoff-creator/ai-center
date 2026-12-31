# Connect ALL devices, AI-center and agents to dashboard automatically.
# Pure PowerShell 5.1 + ADB, no UAC. ASCII only for irm | iex.
$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'
try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch {}

$BridgeUrl = 'https://raw.githubusercontent.com/nikolaisidorenkoff-creator/ai-center/a5a06e5e8563b62603e59c1b2023c6a8b045036d/adb/phone-bridge.ps1'
$StatusHtmlUrl = 'https://raw.githubusercontent.com/nikolaisidorenkoff-creator/ai-center/c1bfda8486595938fb9f49c0e193b6103d342c3a/adb/phone-status.html'
$CollectorUrl = 'https://raw.githubusercontent.com/nikolaisidorenkoff-creator/ai-center/edb7c26a4ccb588eb766d1fb225bad903f6fadde/adb/aimon_collect.sh'

$Root = Join-Path $env:LOCALAPPDATA 'AI-Monitor-Kit'
if (-not $env:LOCALAPPDATA) { $Root = Join-Path $HOME 'AI-Monitor-Kit' }
$cacheDir = Join-Path $Root 'cache'
New-Item -ItemType Directory -Force -Path $Root, $cacheDir | Out-Null
$utf8 = New-Object System.Text.UTF8Encoding($false)
$logFile = Join-Path $cacheDir 'connect-all.log'
try { [IO.File]::WriteAllText($logFile, '', $utf8) } catch {}

function Say($m, $c = 'Gray') {
  Write-Host $m -ForegroundColor $c
  try { [IO.File]::AppendAllText($logFile, $m + "`r`n", [Text.Encoding]::UTF8) } catch {}
}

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

function Test-AgentMetrics([string]$Url, [string]$Token, [int]$TimeoutSec = 3) {
  try {
    $h = @{ }
    if ($Token) { $h['Authorization'] = "Bearer $Token" }
    $m = Invoke-RestMethod -UseBasicParsing -Uri ($Url.TrimEnd('/') + '/metrics') -Headers $h -TimeoutSec $TimeoutSec -ErrorAction Stop
    if ($m -and $m.id) { return $m }
    return $null
  } catch { return $null }
}

function Get-LanIpSafe {
  try {
    if ($env:OS -eq 'Windows_NT') {
      $ip = Get-NetIPAddress -AddressFamily IPv4 -ErrorAction Stop | Where-Object { $_.IPAddress -notlike '127.*' -and $_.IPAddress -notlike '169.254.*' } | Select-Object -First 1 -ExpandProperty IPAddress
      if ($ip) { return $ip }
    }
  } catch {}
  try {
    $hn = [System.Net.Dns]::GetHostName()
    $addr = [System.Net.Dns]::GetHostAddresses($hn) | Where-Object { $_.AddressFamily -eq 'InterNetwork' -and $_.IPAddressToString -notlike '127.*' } | Select-Object -First 1
    if ($addr) { return $addr.IPAddressToString }
  } catch {}
  return '127.0.0.1'
}

$lanIp = Get-LanIpSafe
$hostExe = (Get-Process -Id $PID).Path
if (-not $hostExe) { $hostExe = 'powershell.exe' }

try {
  Say '===============================================================' 'Green'
  Say ' CONNECT ALL: devices, AI-center and monitoring agents' 'Green'
  Say '===============================================================' 'Green'

  # --- 1. Phone over USB via ADB bridge (127.0.0.1:8767) ---
  $adb = Join-Path $cacheDir 'platform-tools\adb.exe'
  if (-not (Test-Path $adb)) {
    $f = Get-ChildItem -Path $cacheDir -Recurse -Filter adb.exe -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($f) { $adb = $f.FullName } else { $adb = 'adb' }
  }
  & $adb start-server 2>$null | Out-Null
  $serLine = (& $adb devices 2>$null | Where-Object { $_ -match '\s+device$' } | Select-Object -First 1)
  $phoneReady = $false
  $token = ''

  $tokenFile = Join-Path $cacheDir 'phone-token.txt'
  if (Test-Path $tokenFile) { $token = (Get-Content $tokenFile -Raw).Trim() }
  if (-not $token) { $token = ([guid]::NewGuid().ToString('N') + [guid]::NewGuid().ToString('N')).Substring(0, 40); [IO.File]::WriteAllText($tokenFile, $token, $utf8) }

  $usbSer = $null
  if ($serLine) { $usbSer = ($serLine.Trim() -split '\s+')[0]; & $adb -s $usbSer shell am force-stop com.termux 2>$null | Out-Null }
  # Preserve Wi-Fi mode if phone-wifi-target.txt exists and answers; else USB serial
  $bridgeTarget = ''
  $wtFile = Join-Path $cacheDir 'phone-wifi-target.txt'
  if (Test-Path $wtFile) {
    $wt = (Get-Content $wtFile -Raw).Trim()
    if ($wt) {
      & $adb connect $wt 2>$null | Out-Null
      $dl = ((& $adb devices 2>$null) -join "`n")
      if ($dl -match [regex]::Escape($wt) + '\s+device') { $bridgeTarget = $wt }
    }
  }
  if ($bridgeTarget) { Say ("Phone ADB target: Wi-Fi " + $bridgeTarget) 'Green' }
  elseif ($usbSer) { $bridgeTarget = $usbSer; Say 'Phone ADB target: USB.' 'Green' }
  else { Say 'Phone not currently in ADB - will use existing bridge if running.' 'Yellow' }

  if ($bridgeTarget) {
    $collectorLocal = Join-Path $cacheDir 'aimon_collect.sh'
    try {
      Get-RemoteFile $CollectorUrl $collectorLocal
      $shText = [IO.File]::ReadAllText($collectorLocal) -replace "`r`n", "`n"
      [IO.File]::WriteAllText($collectorLocal, $shText, $utf8)
      & $adb -s $bridgeTarget push $collectorLocal /data/local/tmp/aimon_collect.sh 2>$null | Out-Null
      & $adb -s $bridgeTarget shell chmod 755 /data/local/tmp/aimon_collect.sh 2>$null | Out-Null
      $phoneReady = $true
    } catch {}
  }

  # Updated bridge (serves /graph + reverse tunnels 18765/18766/18767)
  $bridgePath = Join-Path $Root 'phone-bridge.ps1'
  $htmlDest = Join-Path $cacheDir 'phone-status.html'
  Get-RemoteFile $BridgeUrl $bridgePath
  try { Get-RemoteFile $StatusHtmlUrl $htmlDest } catch {}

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
  $bArgs = '-NoProfile -ExecutionPolicy Bypass -File "' + $bridgePath + '" -AdbPath "' + $adb + '" -Port 8767 -Token ' + $token + ' -OutputDir "' + $Root + '"'
  if ($bridgeTarget) { $bArgs += ' -TargetSerial "' + $bridgeTarget + '"' }
  $bProc = Start-HiddenProc $hostExe $bArgs $Root
  if ($bProc) { [IO.File]::WriteAllText($pidFile, [string]$bProc.Id, $utf8) }

  $pDeadline = (Get-Date).AddSeconds(30)
  $phoneBridgeOk = $false
  while ((Get-Date) -lt $pDeadline -and -not $phoneBridgeOk) {
    if (Test-AgentMetrics 'http://127.0.0.1:8767' $token 3) { $phoneBridgeOk = $true; break }
    Start-Sleep -Seconds 1
  }
  Say ("Phone bridge on 127.0.0.1:8767 online: " + $phoneBridgeOk) $(if ($phoneBridgeOk) { 'Green' } else { 'Yellow' })

  # --- 2. Helper to ensure local agent-windows.ps1 instance ---
  $laScript = Join-Path $Root 'agent-windows.ps1'
  function Ensure-LocalAgent([string]$DevId, [string]$DevType, [int]$Port) {
    $stateDir = Join-Path $env:LOCALAPPDATA 'AI-Monitor'
    $tokF = Join-Path $stateDir ('token-' + $DevId + '.txt')
    $cF = Join-Path $Root ('connection-' + $DevId + '.json')
    $tok = ''
    if (Test-Path $cF) { try { $tok = [string]((Get-Content $cF -Raw -Encoding UTF8 | ConvertFrom-Json).tokens.$DevId) } catch {} }
    if (-not $tok -and (Test-Path $tokF)) { $tok = (Get-Content $tokF -Raw).Trim() }
    $url = "http://127.0.0.1:$Port"
    $m = Test-AgentMetrics $url $tok 3
    if ($m -and $m.id -eq $DevId) {
      $lanU = "http://${lanIp}:$Port"
      return @{ ok = $true; url = $url; altUrl = $lanU; token = $tok }
    }
    if (Test-Path $laScript) {
      Say ("Starting local agent '" + $DevId + "' on port " + $Port + "...") 'Cyan'
      $a = '-NoProfile -ExecutionPolicy Bypass -File "' + $laScript + '" -DeviceId ' + $DevId + ' -DeviceType ' + $DevType + ' -Port ' + $Port + ' -OutputDir "' + $Root + '"'
      $p = Start-HiddenProc $hostExe $a $Root
      if ($p) { [IO.File]::WriteAllText((Join-Path $cacheDir ($DevId + '.pid')), [string]$p.Id, $utf8) }
      $d = (Get-Date).AddSeconds(25)
      while ((Get-Date) -lt $d) {
        if (Test-Path $cF) { try { $nt = [string]((Get-Content $cF -Raw -Encoding UTF8 | ConvertFrom-Json).tokens.$DevId); if ($nt) { $tok = $nt } } catch {} }
        if (-not $tok -and (Test-Path $tokF)) { $tok = (Get-Content $tokF -Raw).Trim() }
        $m2 = Test-AgentMetrics $url $tok 3
        if ($m2 -and $m2.id -eq $DevId) { return @{ ok = $true; url = $url; altUrl = ("http://${lanIp}:$Port"); token = $tok } }
        Start-Sleep -Seconds 1
      }
    }
    return @{ ok = $false }
  }

  # --- 3. Laptop Windows agent (8766) ---
  $lap = Ensure-LocalAgent 'laptop-win' 'laptop' 8766
  Say ("Laptop Windows (laptop-win) online: " + $lap.ok) $(if ($lap.ok) { 'Green' } else { 'Yellow' })

  # --- 4. Gather saved URLs and tokens from all connection*.json files ---
  $savedBySlot = @{}
  $allTokens = @{}
  foreach ($jf in (Get-ChildItem -Path $Root -Filter 'connection*.json' -ErrorAction SilentlyContinue)) {
    try {
      $cfg = Get-Content $jf.FullName -Raw -Encoding UTF8 | ConvertFrom-Json
      if ($cfg.tokens) { foreach ($pr in $cfg.tokens.PSObject.Properties) { if ($pr.Value) { $allTokens[[string]$pr.Value] = $true } } }
      if ($cfg.urls) {
        foreach ($pr in $cfg.urls.PSObject.Properties) {
          $k = [string]$pr.Name; $u = [string]$pr.Value
          if (-not $savedBySlot.ContainsKey($k)) { $savedBySlot[$k] = New-Object System.Collections.ArrayList }
          if ($u -and -not $savedBySlot[$k].Contains($u)) { [void]$savedBySlot[$k].Add($u) }
        }
      }
      if ($cfg.altUrls) {
        foreach ($pr in $cfg.altUrls.PSObject.Properties) {
          $k = [string]$pr.Name; $u = [string]$pr.Value
          if (-not $savedBySlot.ContainsKey($k)) { $savedBySlot[$k] = New-Object System.Collections.ArrayList }
          if ($u -and -not $savedBySlot[$k].Contains($u)) { [void]$savedBySlot[$k].Add($u) }
        }
      }
    } catch {}
  }

  # --- 5. Fast async LAN scan for remote agents (8765, 8768, 8769, 8770) ---
  function Scan-LanPorts([int[]]$Ports) {
    $prefixes = @()
    if ($lanIp -match '^(\d+\.\d+\.\d+)\.\d+$') { $prefixes += $Matches[1] }
    $hits = New-Object System.Collections.ArrayList
    foreach ($pfx in $prefixes) {
      Say ("Scanning local network " + $pfx + ".0/24 for running agents...") 'DarkGray'
      $batchSize = 128
      for ($start = 1; $start -le 254; $start += $batchSize) {
        $end = [Math]::Min(254, $start + $batchSize - 1)
        $clients = @()
        for ($h = $start; $h -le $end; $h++) {
          foreach ($p in $Ports) {
            try {
              $c = New-Object System.Net.Sockets.TcpClient
              $ip = "$pfx.$h"
              $ar = $c.BeginConnect($ip, $p, $null, $null)
              $clients += [pscustomobject]@{ Client = $c; AR = $ar; Url = ("http://" + $ip + ":" + $p); Port = $p }
            } catch {}
          }
        }
        Start-Sleep -Milliseconds 900
        foreach ($it in $clients) {
          try {
            if ($it.Client.Connected) {
              $it.Client.EndConnect($it.AR)
              if (-not $hits.Contains($it.Url)) { [void]$hits.Add($it.Url) }
            }
          } catch {}
          try { $it.Client.Close() } catch {}
        }
      }
    }
    return $hits
  }

  $lanHits = Scan-LanPorts @(8765, 8768, 8769, 8770)
  if ($lanHits.Count -gt 0) { Say ("LAN ports open with possible agents: " + ($lanHits -join ', ')) 'DarkGray' }

  # Probe candidate URLs for remote slots with candidate tokens; verify metrics id matches expected aliases
  function Find-RemoteSlot([string]$Slot, [string[]]$Aliases, [int]$SlotPort) {
    $urlsToTry = New-Object System.Collections.ArrayList
    if ($savedBySlot.ContainsKey($Slot)) { foreach ($u in $savedBySlot[$Slot]) { if (-not $urlsToTry.Contains($u)) { [void]$urlsToTry.Add($u) } } }
    foreach ($u in $lanHits) { if ($u.EndsWith(":" + $SlotPort) -and -not $urlsToTry.Contains($u)) { [void]$urlsToTry.Add($u) } }
    foreach ($u in $lanHits) { if (-not $urlsToTry.Contains($u)) { [void]$urlsToTry.Add($u) } }

    $toksToTry = New-Object System.Collections.ArrayList
    foreach ($tk in $allTokens.Keys) { if ($tk -and -not $toksToTry.Contains($tk)) { [void]$toksToTry.Add($tk) } }
    if (-not $toksToTry.Contains('')) { [void]$toksToTry.Add('') }

    foreach ($u in $urlsToTry) {
      foreach ($tk in $toksToTry) {
        $m = Test-AgentMetrics $u $tk 2
        if ($m -and ($Aliases -contains [string]$m.id)) {
          return @{ ok = $true; url = $u; token = $tk }
        }
      }
    }
    return @{ ok = $false }
  }

  # AI-center: look for existing real ai-center agent on LAN/saved configs FIRST; else run local agent on 8765
  $aiRemote = Find-RemoteSlot 'ai-center' @('ai-center') 8765
  $isLocalAi = $false
  if ($aiRemote.ok) {
    $aiNode = $aiRemote
    Say ("AI-Center found and connected at " + $aiNode.url) 'Green'
  } else {
    $aiNode = Ensure-LocalAgent 'ai-center' 'ai' 8765
    $isLocalAi = $true
    if ($aiNode.ok) { Say ("AI-Center agent running on this PC at " + $aiNode.url + " (real CPU/RAM/disk/GPU)") 'Green' }
    else { Say 'AI-Center agent could not start.' 'Yellow' }
  }

  $kaliNode = Find-RemoteSlot 'laptop-kali' @('laptop-kali') 8768
  if ($kaliNode.ok) { Say ("Kali laptop connected at " + $kaliNode.url) 'Green' } else { Say 'Kali laptop agent: not found on LAN/saved configs (slot stays unconfigured).' 'Yellow' }

  $tabNode = Find-RemoteSlot 'tablet' @('tablet') 8770
  if ($tabNode.ok) { Say ("Tablet connected at " + $tabNode.url) 'Green' } else { Say 'Tablet agent: not found on LAN/saved configs (slot stays unconfigured).' 'Yellow' }

  $ph2Node = Find-RemoteSlot 'phone-extra' @('phone-extra') 8769
  if ($ph2Node.ok) { Say ("Extra phone connected at " + $ph2Node.url) 'Green' } else { Say 'Extra phone agent: not found on LAN/saved configs (slot stays unconfigured).' 'Yellow' }

  # --- 6. Build per-device configs (laptop local ports vs phone reverse ports 18765/18766/18767) ---
  $lUrls = @{}; $lAlt = @{}; $lToks = @{}
  $pUrls = @{}; $pAlt = @{}; $pToks = @{}

  if ($phoneBridgeOk) {
    $lUrls['phone-main'] = 'http://127.0.0.1:8767'; $lToks['phone-main'] = $token
    $pUrls['phone-main'] = 'http://127.0.0.1:18767'; $pToks['phone-main'] = $token
  }
  if ($lap.ok) {
    $lUrls['laptop-win'] = $lap.url; $lToks['laptop-win'] = $lap.token
    $pUrls['laptop-win'] = 'http://127.0.0.1:18766'; $pToks['laptop-win'] = $lap.token
    $pAlt['laptop-win'] = $lap.altUrl
  }
  if ($aiNode -and $aiNode.ok) {
    if ($isLocalAi) {
      $lUrls['ai-center'] = $aiNode.url; $lToks['ai-center'] = $aiNode.token
      $pUrls['ai-center'] = 'http://127.0.0.1:18765'; $pToks['ai-center'] = $aiNode.token
      $pAlt['ai-center'] = $aiNode.altUrl
    } else {
      $lUrls['ai-center'] = $aiNode.url; $lToks['ai-center'] = $aiNode.token
      $pUrls['ai-center'] = $aiNode.url; $pToks['ai-center'] = $aiNode.token
    }
  }
  foreach ($pair in @(@('laptop-kali', $kaliNode), @('tablet', $tabNode), @('phone-extra', $ph2Node))) {
    $nd = $pair[1]
    if ($nd -and $nd.ok) {
      $lUrls[$pair[0]] = $nd.url; $lToks[$pair[0]] = $nd.token
      $pUrls[$pair[0]] = $nd.url; $pToks[$pair[0]] = $nd.token
    }
  }

  $connObj = @{ version = 1; urls = $lUrls; altUrls = $lAlt; tokens = $lToks }
  [IO.File]::WriteAllText((Join-Path $Root 'connection.json'), ($connObj | ConvertTo-Json -Depth 6), $utf8)

  # Patch dashboard auto-open if needed
  $dashPath = Join-Path $Root 'dashboard.html'
  if (Test-Path $dashPath) {
    try {
      $bakDash = Join-Path $Root 'dashboard-original.html'
      if (-not (Test-Path $bakDash)) { Copy-Item $dashPath $bakDash -Force }
      $dh = [IO.File]::ReadAllText($dashPath)
      $idxOld = $dh.IndexOf('if(hashAutoOpen){openDevices();')
      if ($idxOld -ge 0 -and $dh.IndexOf('/*adb-auto*/') -lt 0) {
        $endBrace = $dh.IndexOf('}', $idxOld)
        if ($endBrace -gt $idxOld) {
          $dh = $dh.Remove($idxOld, ($endBrace - $idxOld + 1)).Insert($idxOld, '/*adb-auto*/if(hashAutoOpen){pollDevices();setTimeout(pollDevices,2500);}')
          [IO.File]::WriteAllText($dashPath, $dh, $utf8)
        }
      }
    } catch {}
  }

  function To-B64Url($o) {
    $compact = $o | ConvertTo-Json -Depth 6 -Compress
    return [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($compact)).TrimEnd('=').Replace('+', '-').Replace('/', '_')
  }
  $lB64 = To-B64Url $connObj
  $laptopUrl = [System.Uri]::new($dashPath).AbsoluteUri + '#c=' + $lB64
  [IO.File]::WriteAllText((Join-Path $Root 'open-dashboard-url.txt'), $laptopUrl, $utf8)
  [IO.File]::WriteAllText((Join-Path $Root 'AI-Monitor-Dashboard.html'), ('<!doctype html><meta charset="utf-8"><script>location.replace(' + (ConvertTo-Json $laptopUrl) + ');</script>'), $utf8)

  # --- 7. Startup persistence: bridge + laptop-win + ai-center after reboot ---
  $bgScript = Join-Path $Root 'start-monitor-background.ps1'
  $bgContent = @'
param([string]$Root = (Join-Path $env:LOCALAPPDATA 'AI-Monitor-Kit'))
$ErrorActionPreference = 'SilentlyContinue'
$cacheDir = Join-Path $Root 'cache'
New-Item -ItemType Directory -Force -Path $cacheDir | Out-Null
$adb = Join-Path $cacheDir 'platform-tools\adb.exe'
if (-not (Test-Path $adb)) { $adb = 'adb' }
& $adb forward --remove tcp:8767 2>$null | Out-Null
$hostExe = (Get-Process -Id $PID).Path
if (-not $hostExe) { $hostExe = 'powershell.exe' }
function Test-PO([int]$p) {
  $c = New-Object System.Net.Sockets.TcpClient
  try { $r = $c.BeginConnect('127.0.0.1', $p, $null, $null); if ($r.AsyncWaitHandle.WaitOne(500)) { $c.EndConnect($r); return $true }; return $false } catch { return $false } finally { $c.Close() }
}
if (-not (Test-PO 8767)) {
  $bp = Join-Path $Root 'phone-bridge.ps1'
  $tf = Join-Path $cacheDir 'phone-token.txt'
  $tk = if (Test-Path $tf) { (Get-Content $tf -Raw).Trim() } else { '' }
  if (Test-Path $bp) {
    $a = '-NoProfile -ExecutionPolicy Bypass -File "' + $bp + '" -AdbPath "' + $adb + '" -Port 8767 -Token ' + $tk + ' -OutputDir "' + $Root + '"'
    $wtF = Join-Path $cacheDir 'phone-wifi-target.txt'
    if (Test-Path $wtF) { $wtv = (Get-Content $wtF -Raw).Trim(); if ($wtv) { $a += ' -TargetSerial "' + $wtv + '"' } }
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

  # --- 8. Set reverse tunnels and open graph on PHONE and LAPTOP ---
  $rArgs = @()
  if ($bridgeTarget) { $rArgs = @('-s', $bridgeTarget) }
  & $adb @rArgs reverse tcp:18767 tcp:8767 2>$null | Out-Null
  & $adb @rArgs reverse tcp:18766 tcp:8766 2>$null | Out-Null
  & $adb @rArgs reverse tcp:18765 tcp:8765 2>$null | Out-Null

  $pB64 = To-B64Url @{ version = 1; urls = $pUrls; altUrls = $pAlt; tokens = $pToks }
  $phoneGraphUrl = 'http://127.0.0.1:18767/graph#c=' + $pB64
  & $adb @rArgs shell input keyevent KEYCODE_WAKEUP 2>$null | Out-Null
  & $adb @rArgs shell input keyevent 82 2>$null | Out-Null
  $chromeCheck = ((& $adb @rArgs shell pm path com.android.chrome 2>$null) -join '')
  if ($chromeCheck -match 'package:') {
    $amCmd = "am start -a android.intent.action.VIEW -c android.intent.category.BROWSABLE -p com.android.chrome -d '$phoneGraphUrl'"
    & $adb @rArgs shell $amCmd 2>&1 | Out-Null
  } else {
    $amCmd = "am start -a android.intent.action.VIEW -d '$phoneGraphUrl'"
    & $adb @rArgs shell $amCmd 2>&1 | Out-Null
  }
  try { Start-Process $laptopUrl } catch {}

  $cntL = $lUrls.Count
  Say '===============================================================' 'Green'
  Say (" DONE. Connected slots online: " + $cntL + " of 6") 'Green'
  foreach ($k in @('ai-center','laptop-win','laptop-kali','phone-main','phone-extra','tablet')) {
    if ($lUrls.ContainsKey($k)) { Say ("  [OK] " + $k + " -> " + $lUrls[$k]) 'Green' }
    else { Say ("  [--] " + $k + " (not connected - agent not installed/reachable yet)") 'Yellow' }
  }
  Say ' Graph opened on laptop and on phone. Startup auto-start updated.' 'Yellow'
  Say '===============================================================' 'Green'
} catch {
  Say ('ERROR: ' + $_.Exception.Message) 'Red'
  Say 'Send a photo of PowerShell window to chat.' 'Cyan'
}
if ($env:OS -eq 'Windows_NT') { try { Read-Host "`nPress Enter to close" } catch {} }
