$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'
try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch {}

$Root = Join-Path $env:LOCALAPPDATA 'AI-Monitor-Kit'
if (-not $env:LOCALAPPDATA) { $Root = Join-Path $HOME 'AI-Monitor-Kit' }
$Adb = Join-Path $Root 'cache\platform-tools\adb.exe'
if (-not (Test-Path $Adb)) {
  $cmd = Get-Command adb.exe -ErrorAction SilentlyContinue
  if ($cmd) { $Adb = $cmd.Source } else {
    Write-Host 'ERROR: adb.exe not found. Run the main installer first.' -ForegroundColor Red
    Read-Host 'Press Enter'
    exit 1
  }
}

$diagLog = Join-Path $Root 'usb-diag.txt'
if (Test-Path $diagLog) { Remove-Item $diagLog -Force }
function Out-Both([string]$msg, $color = 'Gray') {
  Write-Host $msg -ForegroundColor $color
  try { [IO.File]::AppendAllText($diagLog, $msg + "`r`n", [Text.Encoding]::UTF8) } catch {}
}
Out-Both ('=== USB DIAGNOSTIC ' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + ' ===') 'Cyan'

& $Adb kill-server 2>$null | Out-Null
Start-Sleep -Seconds 2
& $Adb start-server 2>$null | Out-Null
$devList = (& $Adb devices -l 2>&1) -join "`n"
Out-Both '--- ADB DEVICES AFTER RESTART ---' 'Cyan'
Out-Both $devList

Out-Both '--- WINDOWS USB / PHONE / MTP DEVICES ---' 'Cyan'
$hasMtp = $false
try {
  $pnp = Get-PnpDevice -PresentOnly -ErrorAction Stop | Where-Object {
    $_.FriendlyName -match 'Android|ADB|MTP|Phone|USB Composite|Portable|Unknown' -or $_.Status -eq 'Error'
  } | Select-Object -First 25
  foreach ($d in $pnp) {
    Out-Both ("[{0}] {1} ({2})" -f $d.Status, $d.FriendlyName, $d.Class)
  }
  $hasMtp = ($pnp | Where-Object { $_.FriendlyName -match 'MTP|Phone|Android|Portable' -and $_.Status -eq 'OK' }).Count -gt 0
} catch {
  Out-Both ('PnP query error: ' + $_.Exception.Message) 'Yellow'
}
try { Copy-Item $diagLog (Join-Path ([Environment]::GetFolderPath('Desktop')) 'USB-check.txt') -Force } catch {}

function Invoke-UsbAllowTap {
  try {
    & $Adb shell uiautomator dump /sdcard/ai-mon-usb.xml 2>$null | Out-Null
    $raw = (& $Adb shell cat /sdcard/ai-mon-usb.xml 2>$null) -join "`n"
    if (-not $raw -or -not $raw.Contains('<node')) { return }
    [xml]$xml = $raw
    $all = (($xml.SelectNodes('//node') | ForEach-Object { ([string]$_.text) + ' ' + ([string]$_.'content-desc') }) -join ' ').ToLowerInvariant()
    if (-not ($all.Contains('debugg'))) { return }
    foreach ($n in $xml.SelectNodes('//node')) {
      $rid = ([string]$n.'resource-id'); $txt = ([string]$n.text).ToLowerInvariant()
      $pkg = ([string]$n.package).ToLowerInvariant()
      if ($rid -eq 'android:id/button1' -and $txt -eq 'allow' -and ($pkg -in @('com.android.systemui','android','com.android.settings'))) {
        if ([string]$n.bounds -match '\[(\d+),(\d+)\]\[(\d+),(\d+)\]') {
          $cx = [int](([int]$Matches[1] + [int]$Matches[3]) / 2)
          $cy = [int](([int]$Matches[2] + [int]$Matches[4]) / 2)
          & $Adb shell input tap "$cx" "$cy" 2>$null | Out-Null
        }
      }
    }
  } catch {}
}

Out-Both '' 'Gray'
Out-Both '=== WATCHING FOR PHONE FOR 3 MINUTES (keep phone UNLOCKED) ===' 'Green'
Out-Both 'Do this on your phone / cable NOW:' 'Yellow'
Out-Both '1. Unplug USB cable and plug into ANOTHER USB port on laptop (no USB hub).'
Out-Both '2. On phone swipe down notifications -> USB mode = File Transfer / MTP (NOT Charge only).'
Out-Both '3. Phone Settings -> Developer options -> USB debugging = ON.'
Out-Both '4. If phone asks Allow USB debugging -> check Always allow -> OK.'

$found = $false
$deadline = (Get-Date).AddMinutes(3)
$ticks = 0
while ((Get-Date) -lt $deadline) {
  $state = ((& $Adb get-state 2>$null) -join '').Trim()
  if ($state -eq 'device') { $found = $true; break }
  if ($state -eq 'unauthorized') {
    Out-Both 'Phone is UNAUTHORIZED - trying to tap Allow on phone...' 'Cyan'
    Invoke-UsbAllowTap
  }
  $ticks++
  if (($ticks % 4) -eq 0) { Out-Both ("Still waiting... elapsed sec: " + ($ticks * 4)) 'DarkGray' }
  Start-Sleep -Seconds 4
}

if ($found) {
  Out-Both '=== PHONE DETECTED! Continuing installation automatically... ===' 'Green'
  $mainPs1 = Join-Path $Root 'install-phone-windows.ps1'
  & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $mainPs1
  exit 0
}

Out-Both '=== Phone still not visible in ADB after 3 minutes ===' 'Red'
if ($hasMtp) {
  Out-Both 'RESULT: Windows SEES phone as MTP/media device, but no ADB. USB debugging is likely OFF or not confirmed on phone.' 'Yellow'
} else {
  Out-Both 'RESULT: Windows does NOT see phone on USB at all. Most likely charge-only cable or bad USB port/adapter. Try another cable and port.' 'Yellow'
}
Out-Both ('Saved report: ' + $diagLog + ' (also Desktop\USB-check.txt)') 'Cyan'
Read-Host 'Press Enter to close window'
