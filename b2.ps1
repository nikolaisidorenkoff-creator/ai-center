$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'
try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch {}

$Url = 'https://litter.catbox.moe/8zycni.zip'
$Root = Join-Path $env:LOCALAPPDATA 'AI-Monitor-Kit'
if (-not $env:LOCALAPPDATA) { $Root = Join-Path $HOME 'AI-Monitor-Kit' }
New-Item -ItemType Directory -Path $Root -Force | Out-Null
$Zip = Join-Path $env:TEMP 'ai-kit.zip'

Write-Host '=== 1/3: Downloading installer package...' -ForegroundColor Cyan
$ok = $false
$curl = Get-Command curl.exe -ErrorAction SilentlyContinue
if ($curl) {
  & $curl.Source '-fL' '-sS' '--retry' '2' '--connect-timeout' '15' '--max-time' '180' '-o' $Zip $Url 2>&1 | ForEach-Object { Write-Host ([string]$_) }
  if ($LASTEXITCODE -eq 0 -and (Test-Path $Zip) -and (Get-Item $Zip).Length -gt 100000) { $ok = $true }
}
if (-not $ok) {
  Write-Host 'curl failed or unavailable, trying Invoke-WebRequest (TLS 1.2)...' -ForegroundColor Yellow
  try {
    Invoke-WebRequest -UseBasicParsing -Uri $Url -OutFile $Zip -TimeoutSec 180
    if ((Test-Path $Zip) -and (Get-Item $Zip).Length -gt 100000) { $ok = $true }
  } catch { Write-Host ('Download error: ' + $_.Exception.Message) -ForegroundColor Red }
}
if (-not $ok) {
  Write-Host '=== ERROR: Could not download package from mirror. Send photo of this screen to chat. ===' -ForegroundColor Red
  Read-Host 'Press Enter to close'
  exit 1
}

Write-Host '=== 2/3: Extracting files...' -ForegroundColor Cyan
Expand-Archive -LiteralPath $Zip -DestinationPath $Root -Force
$mainPs1 = Join-Path $Root 'install-phone-windows.ps1'
if (-not (Test-Path $mainPs1)) {
  Write-Host '=== ERROR: archive unpacked incompletely. Send photo of this screen to chat. ===' -ForegroundColor Red
  Read-Host 'Press Enter to close'
  exit 1
}

Write-Host '=== 3/3: Running installer (phone via USB + laptop). Do not close window. ===' -ForegroundColor Green
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $mainPs1
