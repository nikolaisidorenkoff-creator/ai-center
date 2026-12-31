# Self-contained laptop monitoring agent + dashboard setup (no admin rights required).
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$RawBase = 'https://raw.githubusercontent.com/nikolaisidorenkoff-creator/ai-center/main'
$DashUrl = 'https://files.catbox.moe/xv317c.html'
$Root = Join-Path $(if ($env:LOCALAPPDATA) { $env:LOCALAPPDATA } else { Join-Path $HOME '.local/share' }) 'AI-Monitor-Kit'
$Cache = Join-Path $Root 'cache'
New-Item -ItemType Directory -Path $Cache -Force | Out-Null

Write-Host "Папка установки: $Root"
Invoke-WebRequest -UseBasicParsing -Uri "$RawBase/win/agent-windows.ps1" -OutFile (Join-Path $Root 'agent-windows.ps1') -TimeoutSec 60
$dashPath = Join-Path $Root 'dashboard.html'
if (-not (Test-Path $dashPath)) {
  Invoke-WebRequest -UseBasicParsing -Uri $DashUrl -OutFile $dashPath -TimeoutSec 120
}

# Start laptop agent in background (TcpListener, no UAC needed)
$pidFile = Join-Path $Cache 'laptop-agent.pid'
if (Test-Path $pidFile) {
  try { Stop-Process -Id ([int](Get-Content $pidFile -Raw).Trim()) -Force -ErrorAction Stop } catch {}
}
$laptopScript = Join-Path $Root 'agent-windows.ps1'
$hostExe = (Get-Process -Id $PID).Path
$laArgs = '-NoProfile -ExecutionPolicy Bypass -File "' + $laptopScript + '" -DeviceId laptop-win -Port 8766 -OutputDir "' + $Root + '"'
if ($env:OS -eq 'Windows_NT') {
  $laProc = Start-Process -FilePath $hostExe -ArgumentList $laArgs -WorkingDirectory $Root -WindowStyle Hidden -PassThru
} else {
  $laProc = Start-Process -FilePath $hostExe -ArgumentList $laArgs -WorkingDirectory $Root -PassThru
}
[IO.File]::WriteAllText($pidFile, [string]$laProc.Id)

$connFile = Join-Path $Root 'connection-laptop-win.json'
$laptopUrl = ''; $laptopToken = ''
$deadline = (Get-Date).AddSeconds(30)
while ((Get-Date) -lt $deadline) {
  if (Test-Path $connFile) {
    try {
      $lc = Get-Content $connFile -Raw -Encoding UTF8 | ConvertFrom-Json
      if ($lc.tokens.'laptop-win') {
        $laptopToken = [string]$lc.tokens.'laptop-win'
        $laptopUrl = [string]$lc.urls.'laptop-win'
      }
    } catch {}
  }
  if ($laptopUrl -and $laptopToken) {
    try {
      $h = Invoke-RestMethod -UseBasicParsing -Uri ($laptopUrl.TrimEnd('/') + '/health') -Headers @{Authorization = "Bearer $laptopToken"} -TimeoutSec 3
      if ($h.id -eq 'laptop-win') { break }
    } catch {}
  }
  Start-Sleep -Seconds 1
}
if (-not $laptopUrl) { throw 'Агент ноутбука не ответил за 30 секунд.' }

$merged = @{ version = 1; urls = @{ 'laptop-win' = $laptopUrl }; altUrls = @{}; tokens = @{ 'laptop-win' = $laptopToken } }
$utf8 = [System.Text.UTF8Encoding]::new($false)
[IO.File]::WriteAllText((Join-Path $Root 'connection.json'), ($merged | ConvertTo-Json -Depth 5), $utf8)
$compact = $merged | ConvertTo-Json -Depth 5 -Compress
$b64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($compact)).TrimEnd('=').Replace('+','-').Replace('/','_')
$openUrl = [System.Uri]::new($dashPath).AbsoluteUri + '#c=' + $b64
[IO.File]::WriteAllText((Join-Path $Root 'open-dashboard-url.txt'), $openUrl, $utf8)

$launcher = Join-Path $Root 'Мониторинг ИИ-центра.html'
[IO.File]::WriteAllText($launcher, ('<!doctype html><meta charset="utf-8"><script>location.replace(' + (ConvertTo-Json $openUrl) + ');</script>'), $utf8)
try { Start-Process $openUrl } catch { Write-Host "Откройте вручную: $openUrl" }
Write-Host "ГОТОВО: агент ноутбука работает ($laptopUrl), граф открыт с подключённым ноутбуком."
Write-Host "Ярлык/файл для повторного открытия: $launcher"
