# Refresh/update dashboard and AIMon app on phone over ADB (USB or Wi-Fi). No Read-Host at end. Pure ASCII.
$ErrorActionPreference = 'Continue'
try { [Net.ServicePointManager]::SecurityProtocol = [Enum]::ToObject([Net.SecurityProtocolType], 3072 -bor 12288) } catch {}
[Net.ServicePointManager]::Expect100Continue = $false

$Root = $(if ($env:LOCALAPPDATA) { Join-Path $env:LOCALAPPDATA 'AI-Monitor-Kit' } else { Join-Path $HOME 'AI-Monitor-Kit' })
$cacheDir = Join-Path $Root 'cache'
$utf8 = New-Object System.Text.UTF8Encoding($false)
function Say([string]$t) { Write-Host $t }

function Save-Verified([string]$Url, [string]$Dest, [string]$Sha) {
  try {
    $curlBin = @(Get-Command curl -All -ErrorAction SilentlyContinue | Where-Object { $_.CommandType -eq 'Application' } | Select-Object -First 1)
    if ($curlBin.Count -gt 0) { & $curlBin[0].Source -fsSL --max-time 60 -o $Dest $Url } else { Invoke-WebRequest -Uri $Url -OutFile $Dest -UseBasicParsing -TimeoutSec 60 }
    if (Test-Path $Dest) { return ((Get-FileHash $Dest -Algorithm SHA256).Hash.ToLowerInvariant() -eq $Sha.ToLowerInvariant()) }
  } catch {}
  return $false
}
function Join-NativeArgs([string[]]$ArgsArr) {
  $parts = @()
  foreach ($a in $ArgsArr) { $st = [string]$a; if ($st -match '[\s"&|<>]') { $parts += ('"' + ($st -replace '"', '\"') + '"') } else { $parts += $st } }
  return ($parts -join ' ')
}

# Find ADB
$adb = ''
$adbExe = Join-Path $cacheDir 'platform-tools\adb.exe'
if (Test-Path $adbExe) { $adb = $adbExe }
if (-not $adb) { try { $f = Get-ChildItem -Path $cacheDir -Filter 'adb.exe' -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1; if ($f) { $adb = $f.FullName } } catch {} }
if (-not $adb -and $env:OS -ne 'Windows_NT') { $p = Join-Path $cacheDir 'platform-tools/adb'; if (Test-Path $p) { $adb = $p } }
if (-not $adb) { $g = Get-Command adb -ErrorAction SilentlyContinue; if ($g) { $adb = $g.Source } }
if (-not $adb) { $adb = 'adb' }

function Invoke-Adb([string[]]$ArgsArr, [int]$TimeoutSec = 25) {
  try {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $adb; $psi.Arguments = Join-NativeArgs $ArgsArr
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $p = [System.Diagnostics.Process]::Start($psi)
    $ot = $p.StandardOutput.ReadToEndAsync(); $et = $p.StandardError.ReadToEndAsync()
    if (-not $p.WaitForExit($TimeoutSec * 1000)) { try { $p.Kill() } catch {}; return @{ ok = $false; out = ''; err = 'timeout' } }
    return @{ ok = ($p.ExitCode -eq 0); out = [string]$ot.Result; err = [string]$et.Result }
  } catch { return @{ ok = $false; out = ''; err = $_.Exception.Message } }
}

function Get-Serials {
  $r = Invoke-Adb @('devices') 10
  $list = @()
  foreach ($ln in ($r.out -split "`n")) { if ($ln -match '^\s*([^\s]+)\s+device\s*$') { $list += $Matches[1] } }
  return ,$list
}

[void](Invoke-Adb @('start-server') 12)
$wtFile = Join-Path $cacheDir 'phone-wifi-target.txt'
$savedWt = $(if (Test-Path $wtFile) { (Get-Content $wtFile -Raw).Trim() } else { '' })
$serials = @(Get-Serials)
if ($savedWt -and ($serials -notcontains $savedWt) -and $savedWt -match ':\d+$') { [void](Invoke-Adb @('connect', $savedWt) 8); Start-Sleep -Seconds 1; $serials = @(Get-Serials) }
$target = ''
if ($savedWt -and ($serials -contains $savedWt)) { $target = $savedWt }
elseif ($serials.Count -gt 0) { $target = $serials[0] }
Say ('Target ADB serial: ' + $(if ($target) { $target } else { 'NONE' }))
if (-not $target) { Say 'Phone not visible in adb devices. Connect USB or enable Wi-Fi ADB first.'; return }

# Refresh laptop dashboard.html (bridge serves this file on /graph fresh each request)
$dashOk = Save-Verified 'https://www.kimi.ai/apiv2-files/sign-obj/kimi-fs%2Ffiles%2Fblob%2Fdd11ed198953ed5e8a23a52305c158564d9cad5b77dafbdcbd0fdd6144ef4491?filename=dashboard.html&sig=mUKFZS6U8J53Wq9up_VMHIxJYhe2dGzHDrUGl8VdbLk=&t=o' (Join-Path $Root 'dashboard.html') 'dd11ed198953ed5e8a23a52305c158564d9cad5b77dafbdcbd0fdd6144ef4491'
Say ('Latest dashboard.html on laptop verified: ' + $dashOk)

# Update APK inside with latest bundled dashboard (install -r keeps SharedPreferences settings!)
$apkZip = Join-Path $cacheDir 'aimon-agent.zip'
$apkDir = Join-Path $cacheDir 'apk-v2'
$apkPath = Join-Path $apkDir 'aimon-agent.apk'
New-Item -ItemType Directory -Force -Path $apkDir | Out-Null
if (Save-Verified 'https://www.kimi.ai/apiv2-files/sign-obj/kimi-fs%2Ffiles%2Fblob%2F9e810ebb88386f15f396c748ded0ae576ff979f232be9aefdcbbc34daa3468a1?filename=aimon-agent.zip&sig=siwJo3A0BsNSK_JgjuHa7BWN7IWmNwqockDgFcc1Kds=&t=o' $apkZip '9e810ebb88386f15f396c748ded0ae576ff979f232be9aefdcbbc34daa3468a1') {
  Add-Type -AssemblyName System.IO.Compression.FileSystem
  $z = [System.IO.Compression.ZipFile]::OpenRead($apkZip)
  $en = $z.GetEntry('aimon-agent.apk')
  if ($en) { [System.IO.Compression.ZipFileExtensions]::ExtractToFile($en, $apkPath, $true) }
  $z.Dispose()
  Say 'APK package verified and extracted.'
}
$colFile = Join-Path $cacheDir 'aimon_collect.sh'
if (-not (Test-Path $colFile)) { try { Invoke-WebRequest -Uri 'https://raw.githubusercontent.com/nikolaisidorenkoff-creator/ai-center/edb7c26a4ccb588eb766d1fb225bad903f6fadde/adb/aimon_collect.sh' -OutFile $colFile -UseBasicParsing -TimeoutSec 20 } catch {} }
if (Test-Path $colFile) {
  [void](Invoke-Adb @('-s', $target, 'push', $colFile, '/data/local/tmp/aimon_collect.sh') 20)
  [void](Invoke-Adb @('-s', $target, 'shell', 'chmod 755 /data/local/tmp/aimon_collect.sh') 8)
}

$apkInstalled = $false
if (Test-Path $apkPath) {
  $ir = Invoke-Adb @('-s', $target, 'install', '-r', '-g', $apkPath) 90
  $itxt = ($ir.out + ' ' + $ir.err)
  $apkInstalled = ($itxt -match 'Success')
  Say ('APK update on phone (settings preserved): ' + $apkInstalled)
  if ($apkInstalled) {
    [void](Invoke-Adb @('-s', $target, 'shell', 'dumpsys deviceidle whitelist +com.aimonitor.agent') 10)
    [void](Invoke-Adb @('-s', $target, 'shell', 'am start-foreground-service -n com.aimonitor.agent/.MonitorService') 10)
  }
}

# Read connection.json and set reverse tunnels matching REAL local ports
$connFile = Join-Path $Root 'connection.json'
$conn = $null; if (Test-Path $connFile) { try { $conn = Get-Content $connFile -Raw -Encoding UTF8 | ConvertFrom-Json } catch {} }
$bridgeToken = $(if (Test-Path (Join-Path $cacheDir 'phone-token.txt')) { (Get-Content (Join-Path $cacheDir 'phone-token.txt') -Raw).Trim() } else { '' })
$bt = $(if ($bridgeToken) { $bridgeToken } elseif ($conn -and $conn.tokens.'phone-main') { [string]$conn.tokens.'phone-main' } else { '' })

[void](Invoke-Adb @('-s', $target, 'reverse', 'tcp:18767', 'tcp:8767') 8)
$lPort = 8766
if ($conn -and $conn.urls.'laptop-win' -and ([Uri]([string]$conn.urls.'laptop-win')).Port) { $lPort = ([Uri]([string]$conn.urls.'laptop-win')).Port }
[void](Invoke-Adb @('-s', $target, 'reverse', 'tcp:18766', ('tcp:' + $lPort)) 8)
$aiLocalPort = 8765
if ($conn -and $conn.urls.'ai-center') {
  $aiH = ([Uri]([string]$conn.urls.'ai-center')).Host
  if ($aiH -eq '127.0.0.1' -or $aiH -eq 'localhost') { $aiLocalPort = ([Uri]([string]$conn.urls.'ai-center')).Port; [void](Invoke-Adb @('-s', $target, 'reverse', 'tcp:18765', ('tcp:' + $aiLocalPort)) 8) }
}

$pUrls = @{}; $pToks = @{}; $pAlt = @{}
if ($conn -and $conn.urls) { foreach ($p in $conn.urls.PSObject.Properties) { $pUrls[$p.Name] = [string]$p.Value } }
if ($conn -and $conn.tokens) { foreach ($p in $conn.tokens.PSObject.Properties) { $pToks[$p.Name] = [string]$p.Value } }
if (-not $pToks.ContainsKey('phone-main')) { $pToks['phone-main'] = $bt }
$pUrls['phone-main'] = 'http://127.0.0.1:18767'; if ($bt) { $pToks['phone-main'] = $bt }
if ($pUrls.ContainsKey('laptop-win')) { $pUrls['laptop-win'] = 'http://127.0.0.1:18766'; if ($conn.altUrls.'laptop-win') { $pAlt['laptop-win'] = [string]$conn.altUrls.'laptop-win' } elseif ($conn.urls.'laptop-win') { $pAlt['laptop-win'] = [string]$conn.urls.'laptop-win' } }
if ($pUrls.ContainsKey('ai-center')) {
  $aiH = ([Uri]$pUrls['ai-center']).Host
  if ($aiH -eq '127.0.0.1' -or $aiH -eq 'localhost') { $pUrls['ai-center'] = 'http://127.0.0.1:18765' }
  if ($conn.altUrls.'ai-center') { $pAlt['ai-center'] = [string]$conn.altUrls.'ai-center' }
}
$pCfgObj = @{ version = 1; urls = $pUrls; altUrls = $pAlt; tokens = $pToks }
$jsonC = ($pCfgObj | ConvertTo-Json -Compress -Depth 6)
$b64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($jsonC)).Replace('+','-').Replace('/','_').TrimEnd('=')
$graphUrl = 'http://127.0.0.1:18767/graph#c=' + $b64
[IO.File]::WriteAllText((Join-Path $cacheDir 'phone-graph-url.txt'), $graphUrl, $utf8)

# Open updated graph on phone browser now
$ro = Invoke-Adb @('-s', $target, 'shell', ("am start -a android.intent.action.VIEW -d '" + $graphUrl + "'")) 15
Say ('Opened updated graph on phone browser: ' + [bool]$ro.ok)

Say '================ DONE ================'
Say ('Phone APK updated: ' + $apkInstalled)
Say 'If browser tab on phone was already open, pull down to refresh or tap reload.'
