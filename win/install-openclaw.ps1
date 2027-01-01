# OpenClaw + Ollama secure bootstrap for Windows PowerShell 5.1 (irm | iex compatible).
# Pure ASCII. Official sources only: openclaw.ai/install.ps1 and GitHub openclaw/openclaw-windows-node.
$ErrorActionPreference = 'Continue'
function Ru([string]$b) { [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($b)) }

& {
function Get-JsonUtf8([string]$url, [int]$timeoutSec = 8) {
  $r = Invoke-WebRequest -UseBasicParsing -Uri $url -TimeoutSec $timeoutSec -ErrorAction Stop
  $c = $r.Content
  if ($c -is [byte[]]) { $txt = [Text.Encoding]::UTF8.GetString([byte[]]$c) } else { $txt = [string]$c }
  return ($txt | ConvertFrom-Json -ErrorAction Stop)
}

function Find-OpenClawCmd {
  foreach ($p in @(
    (Join-Path $env:APPDATA 'npm\openclaw.cmd'),
    (Join-Path $env:USERPROFILE '.openclaw\bin\openclaw.cmd'),
    (Join-Path $env:LOCALAPPDATA 'npm\openclaw.cmd')
  )) { if ($p -and (Test-Path $p)) { return $p } }
  $g = Get-Command openclaw.cmd -ErrorAction SilentlyContinue
  if ($g) { return $g.Source }
  $ps1 = Get-Command openclaw.ps1 -ErrorAction SilentlyContinue
  if ($ps1) { $sh = Join-Path (Split-Path $ps1.Source -Parent) 'openclaw.cmd'; if (Test-Path $sh) { return $sh } }
  return ''
}

Write-Host (Ru '0J3QsNGB0YLRgNC+0LnQutCwIE9wZW5DbGF3IEdhdGV3YXkgKyDQu9C+0LrQsNC70YzQvdGL0LkgT2xsYW1hICjQvtGE0LjRhtC40LDQu9GM0L3Ri9C5INC/0LDQutC10YIsIGxvb3BiYWNrLdC/0YDQuNCy0Y/Qt9C60LApLi4u')
$ollamaUrl = if ($env:AIMON_OLLAMA_URL) { $env:AIMON_OLLAMA_URL } else { 'http://127.0.0.1:11434' }
$models = @()
try { $tags = Get-JsonUtf8 ($ollamaUrl + '/api/tags') 5; $models = @($tags.models | ForEach-Object { $_.name }) } catch {}
if ($models.Count -eq 0) {
  Write-Host (Ru 'T2xsYW1hINC90LUg0L7RgtCy0LXRh9Cw0LXRgiDQvdCwIDEyNy4wLjAuMToxMTQzNC4g0JfQsNC/0YPRgdGC0LjRgtC1IE9sbGFtYSDQuCDQv9C+0LLRgtC+0YDQuNGC0LUg0LrQvtC80LDQvdC00YMu')
  Write-Host 'Install Ollama: winget install --id Ollama.Ollama -e --accept-package-agreements --accept-source-agreements'
  return
}

$model = if ($env:OPENCLAW_MODEL) { $env:OPENCLAW_MODEL } else { '' }
if (-not $model -or ($models -notcontains $model)) {
  if ($models -contains 'qwen3:4b') { $model = 'qwen3:4b' } elseif ($models -contains 'gemma3:4b') { $model = 'gemma3:4b' } else { $model = $models[0] }
}
Write-Host ("Ollama OK. Model: " + $model + " | All: " + ($models -join ', '))

$oc = Find-OpenClawCmd
if (-not $oc) {
  Write-Host (Ru 'T3BlbkNsYXcg0L3QtSDQvdCw0LnQtNC10L0uINCh0LrQsNGH0LjQstCw0Y4g0L7RhNC40YbQuNCw0LvRjNC90YvQuSDRg9GB0YLQsNC90L7QstGJ0LjQuiBvcGVuY2xhdy5haS4uLg==')
  Invoke-WebRequest -UseBasicParsing -Uri 'https://openclaw.ai/install.ps1' -TimeoutSec 60 | ForEach-Object { Invoke-Expression $_.Content }
  $oc = Find-OpenClawCmd
}
if (-not $oc) { Write-Host (Ru 'T3BlbkNsYXcg0YPRgdGC0LDQvdC+0LLQu9C10L0sINC90L4gb3BlbmNsYXcuY21kINC90LUg0L3QsNC50LTQtdC9INCyIFBBVEguINCf0LXRgNC10LfQsNC/0YPRgdGC0LjRgtC1IFBvd2VyU2hlbGwg0Lgg0L/QvtCy0YLQvtGA0LjRgtC1Lg=='); return }
Write-Host ("OpenClaw CLI: " + $oc)

& $oc --version
& $oc onboard --non-interactive --accept-risk --skip-health --mode local --auth-choice ollama --custom-model-id $model --gateway-bind loopback
& $oc config set gateway.bind loopback
& $oc gateway install
& $oc gateway start

try {
  $cfgPath = Join-Path $env:USERPROFILE '.openclaw\openclaw.json'
  if (Test-Path $cfgPath) {
    $raw = Get-Content $cfgPath -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($raw) {
      if (-not $raw.gateway) { $raw | Add-Member -NotePropertyName gateway -NotePropertyValue ([pscustomobject]@{}) }
      if (-not $raw.gateway.nodes) { $raw.gateway | Add-Member -NotePropertyName nodes -NotePropertyValue ([pscustomobject]@{}) }
      $cur = @()
      if ($raw.gateway.nodes.allowCommands) { $cur = @($raw.gateway.nodes.allowCommands | ForEach-Object { [string]$_ }) }
      foreach ($safe in @('device.info', 'device.status', 'system.notify', 'system.which')) { if ($cur -notcontains $safe) { $cur += $safe } }
      if ($raw.gateway.nodes.PSObject.Properties['allowCommands']) { $raw.gateway.nodes.allowCommands = $cur } else { $raw.gateway.nodes | Add-Member -NotePropertyName allowCommands -NotePropertyValue $cur }
      $utf8 = New-Object System.Text.UTF8Encoding($false)
      [IO.File]::WriteAllText($cfgPath, ($raw | ConvertTo-Json -Depth 15), $utf8)
      Write-Host 'Safe node allowCommands merged (shell system.run NOT auto-enabled).'
    }
  }
} catch { Write-Host ('Config merge note: ' + $_.Exception.Message) }

& $oc gateway status --json
Write-Host ''
Write-Host (Ru 'T3BlbkNsYXcgR2F0ZXdheSDRg9GB0YLQsNC90L7QstC70LXQvSDQuCDQvdCw0YHRgtGA0L7QtdC9INC90LAg0LLQsNGIIE9sbGFtYSAo0LHQtdC30L7Qv9Cw0YHQvdGL0Lkg0YDQtdC20LjQvCBsb29wYmFjayku')
Write-Host 'Control UI: & $oc dashboard   (or http://127.0.0.1:18789)'
Write-Host 'Windows Hub (no admin): https://github.com/openclaw/openclaw-windows-node/releases/latest/download/OpenClawCompanion-Setup-x64.exe'
Write-Host 'Pair node: openclaw devices list ; openclaw devices approve <id> ; openclaw nodes pending ; openclaw nodes approve <id>'
}
