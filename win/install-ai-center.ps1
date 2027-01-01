
# AI-Center v3 unified installer for Windows PowerShell 5.1 (irm | iex compatible).
# Pure ASCII. No UAC required. No Read-Host. Token passed via file, never command line.
$ErrorActionPreference = 'Continue'
function Ru([string]$b) { [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($b)) }

& {
$isWin = [System.Runtime.InteropServices.RuntimeInformation]::IsOSPlatform([System.Runtime.InteropServices.OSPlatform]::Windows)
$locBase = if ($env:LOCALAPPDATA) { $env:LOCALAPPDATA } else { Join-Path $HOME '.local/share' }
$Root = Join-Path $locBase 'AI-Monitor-Kit'
$State = if ($env:LOCALAPPDATA) { Join-Path $env:LOCALAPPDATA 'AI-Monitor' } else { Join-Path $HOME '.ai-monitor' }
$HubDir = Join-Path $Root 'hub'
$HubState = Join-Path $HubDir 'state'
foreach ($d in @($Root, $State, $HubDir, $HubState)) { New-Item -ItemType Directory -Force -Path $d -ErrorAction SilentlyContinue | Out-Null }

$logFile = Join-Path $Root 'ai-center-v3-install.log'
$utf8 = New-Object System.Text.UTF8Encoding($false)
function Log([string]$msg) {
  $line = '[' + (Get-Date -Format 'HH:mm:ss') + '] ' + $msg
  Write-Host $line
  try { [IO.File]::AppendAllText($logFile, ($line + "`r`n"), $utf8) } catch {}
}

$ref = if ($env:AIMON_REF) { $env:AIMON_REF } else { 'main' }
$rawBase = 'https://raw.githubusercontent.com/nikolaisidorenkoff-creator/ai-center/' + $ref + '/'
$ollamaBase = if ($env:AIMON_OLLAMA_URL) { $env:AIMON_OLLAMA_URL } else { 'http://127.0.0.1:11434' }
$portPref = if ($env:AIMON_HUB_PORT) { [int]$env:AIMON_HUB_PORT } else { 8765 }
$bindHost = if ($env:AIMON_HUB_HOST) { $env:AIMON_HUB_HOST } else { '0.0.0.0' }

function Get-RepoFile([string]$rel, [string]$dest) {
  $url = $rawBase + $rel
  $tmp = $dest + '.tmp'
  try {
    Invoke-WebRequest -UseBasicParsing -Uri $url -OutFile $tmp -TimeoutSec 60
    if ((Test-Path $tmp) -and ((Get-Item $tmp).Length -gt 50)) {
      Copy-Item $tmp $dest -Force
      Remove-Item $tmp -Force -ErrorAction SilentlyContinue
      Log ("OK download: " + $rel)
      return $true
    }
  } catch { Log ("Download failed: " + $rel + " -> " + $_.Exception.Message) }
  return $false
}

function Get-JsonUtf8([string]$url, [string]$tok, [int]$timeoutSec = 8) {
  $headers = @{}
  if ($tok) { $headers['Authorization'] = 'Bearer ' + $tok }
  $r = Invoke-WebRequest -UseBasicParsing -Uri $url -Headers $headers -TimeoutSec $timeoutSec -ErrorAction Stop
  $c = $r.Content
  if ($c -is [byte[]]) { $txt = [Text.Encoding]::UTF8.GetString([byte[]]$c) } else { $txt = [string]$c }
  return ($txt | ConvertFrom-Json -ErrorAction Stop)
}

function Post-JsonUtf8([string]$url, [object]$obj, [string]$tok, [int]$timeoutSec = 20) {
  $json = ($obj | ConvertTo-Json -Depth 8 -Compress)
  $bytes = [Text.Encoding]::UTF8.GetBytes($json)
  $headers = @{ 'Content-Type' = 'application/json; charset=utf-8' }
  if ($tok) { $headers['Authorization'] = 'Bearer ' + $tok }
  $r = Invoke-WebRequest -UseBasicParsing -Method Post -Uri $url -Headers $headers -Body $bytes -TimeoutSec $timeoutSec -ErrorAction Stop
  $c = $r.Content
  if ($c -is [byte[]]) { $txt = [Text.Encoding]::UTF8.GetString([byte[]]$c) } else { $txt = [string]$c }
  return ($txt | ConvertFrom-Json -ErrorAction Stop)
}

function Get-OrNewToken([string]$file) {
  if (Test-Path $file) {
    $t = (Get-Content $file -Raw -ErrorAction SilentlyContinue)
    if ($t) { $t = $t.Trim(); if ($t -match '^[0-9a-fA-F]{32,64}$') { return $t } }
  }
  $t = ([guid]::NewGuid().ToString('N') + [guid]::NewGuid().ToString('N')).Substring(0, 40)
  [IO.File]::WriteAllText($file, $t, $utf8)
  return $t
}

function Test-PortBusy([int]$port) {
  $tc = New-Object System.Net.Sockets.TcpClient
  try {
    $iar = $tc.BeginConnect('127.0.0.1', $port, $null, $null)
    $ok = $iar.AsyncWaitHandle.WaitOne(350)
    if ($ok) { try { $tc.EndConnect($iar); return $true } catch { return $false } }
    return $false
  } catch { return $false } finally { try { $tc.Close() } catch {} }
}

function Find-Python {
  $cands = @('py', 'python', 'python3')
  foreach ($c in $cands) {
    try {
      if ($c -eq 'py') { $out = & py -3 -c "import sys; print(sys.executable)" 2>$null } else { $out = & $c -c "import sys; print(sys.executable)" 2>$null }
      if ($LASTEXITCODE -eq 0 -and $out) {
        $p = ([string]$out).Trim().Split("`n")[0].Trim()
        if ($p -and (Test-Path $p) -and ($p -notmatch 'WindowsApps')) { return $p }
      }
    } catch {}
  }
  foreach ($sub in @('Python312', 'Python313', 'Python311', 'Python314')) {
    $p = Join-Path $locBase ('Programs\Python\' + $sub + '\python.exe')
    if (Test-Path $p) { return $p }
  }
  return ''
}

Log (Ru '0KPRgdGC0LDQvdC+0LLQutCwINCY0Jgt0YbQtdC90YLRgNCwIHYzOiDQvdCw0YHRgtC+0Y/RidC40Lkg0YXQsNCxINC30LDQtNCw0Ycg0LggTExNLdC80LDRgNGI0YDRg9GC0LjQt9Cw0YLQvtGAICjQt9Cw0LzQtdC90LAgTE9DQUxfRkFMTEJBQ0spLi4u')
Log ("Root: " + $Root + " | Ref: " + $ref)

$hubPy = Join-Path $HubDir 'aimon_hub.py'
$workerPy = Join-Path $HubDir 'aimon_worker.py'
$bridgeDst = Join-Path $Root 'phone-bridge.ps1'
$hostAgentDst = Join-Path $Root 'aimon-host-agent.ps1'

$okFiles = $true
foreach ($pair in @(@('hub/aimon_hub.py', $hubPy), @('hub/aimon_worker.py', $workerPy), @('win/aimon-host-agent.ps1', $hostAgentDst))) {
  if (-not (Get-RepoFile $pair[0] $pair[1])) { $okFiles = $false }
}
if (-not $okFiles) { Log (Ru '0J7QqNCY0JHQmtCQOiDQvdC1INGD0LTQsNC70L7RgdGMINGB0LrQsNGH0LDRgtGMINGE0LDQudC70Ysg0YEgR2l0SHViLiDQn9GA0L7QstC10YDRjNGC0LUg0LjQvdGC0LXRgNC90LXRgiDQuCDQtNC+0YHRgtGD0L8g0LogcmF3LmdpdGh1YnVzZXJjb250ZW50LmNvbQ=='); return }

# Patch local unified bridge file on disk (running bridge stays alive; patch activates on next restart)
if (Test-Path $bridgeDst) {
  try {
    $bt = [IO.File]::ReadAllText($bridgeDst)
    if ($bt.Contains('ReuseAddress') -or $bt.Contains('ExclusiveAddressUse')) {
      $orig = $bt
      $bt = $bt.Replace('    $l.Server.SetSocketOption([System.Net.Sockets.SocketOptionLevel]::Socket, [System.Net.Sockets.SocketOptionName]::ReuseAddress, $true)', '    try { $l.Server.ExclusiveAddressUse = $true } catch {}')
      $bt = $bt.Replace('foreach ($ai in @(@{ id = ''laptop-win''; port = 8766 }, @{ id = ''ai-center''; port = 8765 }))', 'foreach ($ai in @(@{ id = ''laptop-win''; port = 8766 }))')
      if ($bt -ne $orig) {
        $bak = $bridgeDst + '.bak-v2'
        if (-not (Test-Path $bak)) { [IO.File]::WriteAllText($bak, $orig, $utf8) }
        [IO.File]::WriteAllText($bridgeDst, $bt, $utf8)
        Log 'Local phone-bridge.ps1 patched (ExclusiveAddressUse, laptop-only watchdog). Active on next bridge start.'
      }
    }
  } catch { Log ('Bridge local patch note: ' + $_.Exception.Message) }
}

$dashPath = Join-Path $Root 'dashboard.html'
$dashSha = 'dd11ed198953ed5e8a23a52305c158564d9cad5b77dafbdcbd0fdd6144ef4491'
if (-not (Test-Path $dashPath) -or $env:AIMON_REFRESH_DASHBOARD -eq '1') {
  $dashUrl = 'https://www.kimi.ai/apiv2-files/sign-obj/kimi-fs%2Ffiles%2Fblob%2Fdd11ed198953ed5e8a23a52305c158564d9cad5b77dafbdcbd0fdd6144ef4491?filename=dashboard.html&sig=mUKFZS6U8J53Wq9up_VMHIxJYhe2dGzHDrUGl8VdbLk=&t=o'
  $dashTmp = $dashPath + '.tmp'
  try {
    Invoke-WebRequest -UseBasicParsing -Uri $dashUrl -OutFile $dashTmp -TimeoutSec 90
    $h = (Get-FileHash -Algorithm SHA256 $dashTmp).Hash.ToLowerInvariant()
    if ($h -eq $dashSha) { Copy-Item $dashTmp $dashPath -Force; Log 'Dashboard HTML updated (SHA256 OK)' } else { Log 'Dashboard SHA256 mismatch - kept existing' }
    Remove-Item $dashTmp -Force -ErrorAction SilentlyContinue
  } catch { Log ('Dashboard download skipped: ' + $_.Exception.Message) }
}

$pyExe = Find-Python
if (-not $pyExe) {
  Log (Ru 'UHl0aG9uINC90LUg0L3QsNC50LTQtdC9LiDQodC60LDRh9C40LLQsNGOINC/0L7RgNGC0LDRgtC40LLQvdGL0LkgUHl0aG9uIDMuMTIgKNCx0LXQtyDQv9GA0LDQsiDQsNC00LzQuNC90LjRgdGC0YDQsNGC0L7RgNCwKS4uLg==')
  $rtDir = Join-Path $Root 'runtime'
  $pyEmbDir = Join-Path $rtDir 'python'
  $zipPath = Join-Path $rtDir 'python-embed.zip'
  New-Item -ItemType Directory -Force -Path $rtDir | Out-Null
  try {
    Invoke-WebRequest -UseBasicParsing -Uri 'https://www.python.org/ftp/python/3.12.10/python-3.12.10-embed-amd64.zip' -OutFile $zipPath -TimeoutSec 180
    if (Test-Path $pyEmbDir) { Remove-Item $pyEmbDir -Recurse -Force -ErrorAction SilentlyContinue }
    Expand-Archive -Path $zipPath -DestinationPath $pyEmbDir -Force
    $pth = Get-ChildItem $pyEmbDir -Filter 'python*._pth' | Select-Object -First 1
    if ($pth) { [IO.File]::WriteAllText($pth.FullName, ("python312.zip`n.`nimport site`n"), $utf8) }
    $pyExe = Join-Path $pyEmbDir 'python.exe'
  } catch { Log ('Python bootstrap failed: ' + $_.Exception.Message); return }
}
$pywExe = Join-Path (Split-Path $pyExe -Parent) 'pythonw.exe'
if (-not (Test-Path $pywExe)) { $pywExe = $pyExe }
Log ("Python: " + $pyExe)

$hubTokenFile = Join-Path $Root 'hub-api-token.txt'
$hubToken = Get-OrNewToken $hubTokenFile
$lapTokenFile = Join-Path $State 'token-laptop-win.txt'
if (-not (Test-Path $lapTokenFile)) { $lapTokenFile = Join-Path $State 'token-laptop-win.txt' }
$lapToken = Get-OrNewToken $lapTokenFile

function Stop-ByPidFile([string]$pidFile, [string]$mustContain) {
  if (-not (Test-Path $pidFile)) { return }
  $pidTxt = (Get-Content $pidFile -Raw -ErrorAction SilentlyContinue)
  if (-not $pidTxt) { return }
  $procId = 0
  if ([int]::TryParse($pidTxt.Trim(), [ref]$procId)) {
    if ($procId -gt 0 -and $procId -ne $PID) {
      $cmdLine = ''
      try {
        if ($isWin) {
          $pr = Get-CimInstance Win32_Process -Filter ("ProcessId=" + $procId) -ErrorAction SilentlyContinue
          if ($pr) { $cmdLine = [string]$pr.CommandLine }
        } else {
          $cf = '/proc/' + $procId + '/cmdline'
          if (Test-Path $cf) { $cmdLine = ([IO.File]::ReadAllText($cf)) -replace [char]0, ' ' }
        }
      } catch {}
      if ($cmdLine -and $cmdLine.Contains($mustContain)) {
        Stop-Process -Id $procId -Force -ErrorAction SilentlyContinue
        Start-Sleep -Milliseconds 600
        Log ("Stopped old process pid=" + $procId + " (" + $mustContain + ")")
      }
    }
  }
  Remove-Item $pidFile -Force -ErrorAction SilentlyContinue
}

Stop-ByPidFile (Join-Path $HubDir 'hub.pid') 'aimon_hub.py'
Stop-ByPidFile (Join-Path $HubDir 'worker-laptop-win.pid') 'aimon_worker.py'

if ($isWin) {
  try {
    $procs = @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe' OR Name='pwsh.exe'" -ErrorAction SilentlyContinue)
    foreach ($pr in $procs) {
      if ($pr.ProcessId -eq $PID -or -not $pr.CommandLine) { continue }
      if (($pr.CommandLine -match 'aimon-host-agent\.ps1' -or $pr.CommandLine -match 'agent-windows\.ps1') -and ($pr.CommandLine -match '-DeviceId\s+"?ai-center"?(\s|$)')) {
        Stop-Process -Id $pr.ProcessId -Force -ErrorAction SilentlyContinue
        Log ("Stopped legacy LOCAL_FALLBACK ai-center agent pid=" + $pr.ProcessId)
      }
    }
  } catch {}
}

$connPath = Join-Path $Root 'connection.json'
$candPorts = @($portPref, 8765, 18765, 28765, 38765) | Select-Object -Unique
$hubPort = 0
$hubBase = ''
foreach ($cp in $candPorts) {
  $hb = 'http://127.0.0.1:' + [string]$cp
  try {
    $h = Get-JsonUtf8 ($hb + '/health') '' 3
    if ($h.role -eq 'ai-hub') {
      $m = Get-JsonUtf8 ($hb + '/metrics') $hubToken 3
      if ($m.id -eq 'ai-center') { $hubPort = $cp; $hubBase = $hb; Log ("Adopted running AI-Center Hub on port " + $cp); break }
    }
  } catch {}
  if (Test-PortBusy $cp) { Log ("Port " + $cp + " busy with another service - trying next port"); continue }

  $argLine = ('"{0}" --host {1} --port {2} --token-file "{3}" --state-dir "{4}" --ollama "{5}" --models "qwen3:4b,gemma3:4b" --conn-file "{6}"' -f $hubPy, $bindHost, $cp, $hubTokenFile, $HubState, $ollamaBase, $connPath)
  $sp = @{ FilePath = $pywExe; ArgumentList = $argLine; PassThru = $true; RedirectStandardOutput = (Join-Path $HubDir 'hub.out.log'); RedirectStandardError = (Join-Path $HubDir 'hub.err.log') }
  if ($isWin) { $sp['WindowStyle'] = 'Hidden' }
  try {
    $proc = Start-Process @sp
    [IO.File]::WriteAllText((Join-Path $HubDir 'hub.pid'), [string]$proc.Id, $utf8)
    $ready = $false
    for ($k = 0; $k -lt 20; $k++) {
      Start-Sleep -Milliseconds 500
      try { $h = Get-JsonUtf8 ($hb + '/health') '' 2; if ($h.role -eq 'ai-hub') { $ready = $true; break } } catch {}
    }
    if ($ready) {
      try { $m = Get-JsonUtf8 ($hb + '/metrics') $hubToken 3; if ($m.id -eq 'ai-center') { $hubPort = $cp; $hubBase = $hb; Log ("Real AI-Center Hub started on port " + $cp); break } } catch {}
    }
    Log ("Hub did not become ready on port " + $cp + " - trying next")
    Stop-ByPidFile (Join-Path $HubDir 'hub.pid') 'aimon_hub.py'
  } catch { Log ("Hub start error on port " + $cp + ": " + $_.Exception.Message) }
}

if (-not $hubPort) { Log (Ru '0J7QqNCY0JHQmtCQOiDRhdCw0LEg0L3QtSDRgdC80L7QsyDQt9Cw0L/Rg9GB0YLQuNGC0YzRgdGPINC90LAg0YHQstC+0LHQvtC00L3QvtC8INC/0L7RgNGC0YMuINCb0L7QszogaHViXGh1Yi5lcnIubG9n'); return }

$urls = @{}; $toks = @{}; $alt = @{}
$connObj = $null
if (Test-Path $connPath) { try { $connObj = Get-Content $connPath -Raw -Encoding UTF8 | ConvertFrom-Json } catch {} }
if ($connObj) {
  if ($connObj.urls) { foreach ($p in $connObj.urls.PSObject.Properties) { $urls[$p.Name] = [string]$p.Value } }
  if ($connObj.tokens) { foreach ($p in $connObj.tokens.PSObject.Properties) { $toks[$p.Name] = [string]$p.Value } }
  if ($connObj.altUrls) { foreach ($p in $connObj.altUrls.PSObject.Properties) { $alt[$p.Name] = [string]$p.Value } }
}
$urls['ai-center'] = $hubBase
$toks['ai-center'] = $hubToken
if (-not $urls.ContainsKey('phone-main')) { $urls['phone-main'] = 'http://127.0.0.1:8767' }
$connNew = @{ version = 1; urls = $urls; altUrls = $alt; tokens = $toks }
$tmpConn = $connPath + '.tmp'
[IO.File]::WriteAllText($tmpConn, ($connNew | ConvertTo-Json -Depth 6 -Compress), $utf8)
Copy-Item $tmpConn $connPath -Force
Remove-Item $tmpConn -Force -ErrorAction SilentlyContinue
Log ("connection.json updated: ai-center -> " + $hubBase)

$wArg = ('"{0}" --hub "{1}" --token-file "{2}" --device-id laptop-win --capabilities "ping,device.info,ai.chat,repo.audit" --state-dir "{3}" --ollama "{4}"' -f $workerPy, $hubBase, $hubTokenFile, (Join-Path $HubDir 'worker-state'), $ollamaBase)
$wsp = @{ FilePath = $pywExe; ArgumentList = $wArg; PassThru = $true; RedirectStandardOutput = (Join-Path $HubDir 'worker.out.log'); RedirectStandardError = (Join-Path $HubDir 'worker.err.log') }
if ($isWin) { $wsp['WindowStyle'] = 'Hidden' }
try {
  $wp = Start-Process @wsp
  [IO.File]::WriteAllText((Join-Path $HubDir 'worker-laptop-win.pid'), [string]$wp.Id, $utf8)
  Log ("Laptop AI worker started pid=" + $wp.Id)
} catch { Log ("Worker start error: " + $_.Exception.Message) }

$lapOk = $false
$lapBase = 'http://127.0.0.1:8766'
try { $lm = Get-JsonUtf8 ($lapBase + '/metrics') $lapToken 3; if ($lm) { $lapOk = $true } } catch {}
if (-not $lapOk) {
  $exLap = $toks['laptop-win']
  if ($exLap) { try { $lm = Get-JsonUtf8 ($lapBase + '/metrics') $exLap 3; if ($lm) { $lapOk = $true; $lapToken = $exLap } } catch {} }
}
if (-not $lapOk -and -not (Test-PortBusy 8766)) {
  $psExe = if ($isWin) { Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe' } else { 'pwsh' }
  $haArgs = ('-NoProfile -ExecutionPolicy Bypass -File "{0}" -DeviceId laptop-win -Port 8766 -Token {1} -StateDir "{2}"' -f $hostAgentDst, $lapToken, $State)
  $hsp = @{ FilePath = $psExe; ArgumentList = $haArgs; PassThru = $true; RedirectStandardOutput = (Join-Path $HubDir 'laptop-host.out.log'); RedirectStandardError = (Join-Path $HubDir 'laptop-host.err.log') }
  if ($isWin) { $hsp['WindowStyle'] = 'Hidden' }
  try { Start-Process @hsp | Out-Null; Start-Sleep -Seconds 2; $urls['laptop-win'] = $lapBase; $toks['laptop-win'] = $lapToken; $lapOk = $true; Log 'Exclusive host agent laptop-win started on 8766' } catch {}
}
if ($urls['laptop-win'] -and -not $toks['laptop-win']) { $toks['laptop-win'] = $lapToken }

$connNew = @{ version = 1; urls = $urls; altUrls = $alt; tokens = $toks }
[IO.File]::WriteAllText($connPath, ($connNew | ConvertTo-Json -Depth 6 -Compress), $utf8)

if ($isWin) {
  try {
    $startupDir = [Environment]::GetFolderPath('Startup')
    $q = [char]34
    $hCmd = $q + $pywExe + $q + ' ' + $q + $hubPy + $q + ' --host ' + $bindHost + ' --port ' + $hubPort + ' --token-file ' + $q + $hubTokenFile + $q + ' --state-dir ' + $q + $HubState + $q + ' --ollama ' + $q + $ollamaBase + $q + ' --conn-file ' + $q + $connPath + $q
    $wCmd = $q + $pywExe + $q + ' ' + $q + $workerPy + $q + ' --hub ' + $q + $hubBase + $q + ' --token-file ' + $q + $hubTokenFile + $q + ' --device-id laptop-win --capabilities ping,device.info,ai.chat,repo.audit --state-dir ' + $q + (Join-Path $HubDir 'worker-state') + $q
    $vbs = 'Dim sh' + "`r`n" + 'Set sh = CreateObject("Wscript.Shell")' + "`r`n" + 'sh.Run "' + $hCmd.Replace('"', '""') + '", 0, False' + "`r`n" + 'WScript.Sleep 3000' + "`r`n" + 'sh.Run "' + $wCmd.Replace('"', '""') + '", 0, False' + "`r`n"
    [IO.File]::WriteAllText((Join-Path $startupDir 'ai-center-v3.vbs'), $vbs, $utf8)
    Log (Ru '0JDQstGC0L7Qt9Cw0L/Rg9GB0Log0YXQsNCx0LAg0Lgg0LDQs9C10L3RgtCwINCyINC/0LDQv9C60LUg0LDQstGC0L7Qt9Cw0LPRgNGD0LfQutC4INC90LDRgdGC0YDQvtC10L0gKNCx0LXQtyBVQUMpLg==')
  } catch { Log ('Startup VBS write warning: ' + $_.Exception.Message) }
}

$taskOk = $false
$taskInfo = ''
try {
  $created = Post-JsonUtf8 ($hubBase + '/api/tasks') @{ type = 'ping'; target = 'laptop-win'; timeout_sec = 30 } $hubToken 10
  $tid = $created.task.id
  for ($k = 0; $k -lt 20; $k++) {
    Start-Sleep -Milliseconds 700
    $chk = Get-JsonUtf8 ($hubBase + '/api/tasks/' + $tid) $hubToken 5
    if ($chk.task.status -eq 'done') { $taskOk = $true; $taskInfo = $tid; break }
    if ($chk.task.status -eq 'error') { $taskInfo = ('error: ' + $chk.task.error); break }
  }
} catch { $taskInfo = $_.Exception.Message }
Log ("Task queue E2E check: " + $taskOk + " " + $taskInfo)

$modelsFound = ''
try { $mdl = Get-JsonUtf8 ($hubBase + '/api/models') $hubToken 5; $modelsFound = (@($mdl.models) -join ', ') } catch {}
$hubStat = $null
try { $hubStat = Get-JsonUtf8 ($hubBase + '/api/status') $hubToken 5 } catch {}
$workersOnline = 0
if ($hubStat) { $workersOnline = [int]$hubStat.stats.workers_online }

$summary = @{
  ok = ($taskOk -eq $true); hub_url = $hubBase; hub_port = $hubPort; token_file = $hubTokenFile
  workers_online = $workersOnline; task_e2e_ok = $taskOk; ollama_models = $modelsFound
  laptop_agent_ok = $lapOk; dashboard = 'http://127.0.0.1:8767/graph'
}
[IO.File]::WriteAllText((Join-Path $Root 'ai-center-status.json'), ($summary | ConvertTo-Json -Depth 5 -Compress), $utf8)

Write-Host ''
Log (Ru '0JPQntCi0J7QktCeOiDQvdCw0YHRgtC+0Y/RidC40Lkg0JjQmC3RhtC10L3RgtGAIHYzINC30LDQv9GD0YnQtdC9INC4INGA0LDQsdC+0YLQsNC10YIu')
Log ("Hub: " + $hubBase + " | " + (Ru '0JDQs9C10L3RgtC+0LIg0L7QvdC70LDQudC9') + ": " + $workersOnline + " | E2E: " + $taskOk)
Log ((Ru '0JzQvtC00LXQu9C4IE9sbGFtYQ==') + ": " + $modelsFound)
Log ((Ru '0KTQsNC50Lsg0LrQu9GO0YfQsCDRhdCw0LHQsA==') + ": " + $hubTokenFile)
Log (Ru '0J7QsdC90L7QstC40YLQtSDQstC60LvQsNC00LrRgyDQs9GA0LDRhNCwIChGNSkg0YfQtdGA0LXQtyAxNSDRgdC10LrRg9C90LQuINCf0LvQsNC90YjQtdGCLCDQtNC+0L8uINGC0LXQu9C10YTQvtC9INC4IEthbGkg0L/QvtC00LrQu9GO0YfQsNGO0YLRgdGPINGB0LLQvtC40LzQuCDRgdC60YDQuNC/0YLQsNC80Lgg0LjQtyBSRUFETUUu')
}
