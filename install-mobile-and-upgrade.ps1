# AI-Monitor v2 loader: downloads verified installer and runs it in a child scope (safe for irm | iex).
$ErrorActionPreference = 'Stop'
try { [Net.ServicePointManager]::SecurityProtocol = [Enum]::ToObject([Net.SecurityProtocolType], 3072 -bor 12288) } catch {}
$url = 'https://www.kimi.ai/apiv2-files/sign-obj/kimi-fs%2Ffiles%2Fblob%2Fafdc77309768009fa5addb4c8434dfcc089051fb867dbd0d3d17e338bfe7be6e?filename=install-mobile-and-upgrade.ps1&sig=E66sFvQQBgAkfGQDvpAFegcf0QMkKBbv6hqNGwBiGl4=&t=o'
$expected = 'afdc77309768009fa5addb4c8434dfcc089051fb867dbd0d3d17e338bfe7be6e'
$dest = Join-Path $env:TEMP ('aimon-install-' + [guid]::NewGuid().ToString('N') + '.ps1')
if (-not $env:TEMP) { $dest = Join-Path ([IO.Path]::GetTempPath()) (Split-Path $dest -Leaf) }
$curlBin = @(Get-Command curl -All -ErrorAction SilentlyContinue | Where-Object { $_.CommandType -eq 'Application' } | Select-Object -First 1)
if ($curlBin.Count -gt 0) { & $curlBin[0].Source -fsSL --max-time 60 -o $dest $url }
else { Invoke-WebRequest -Uri $url -OutFile $dest -UseBasicParsing -TimeoutSec 60 }
$hash = (Get-FileHash -Path $dest -Algorithm SHA256).Hash.ToLowerInvariant()
if ($hash -ne $expected) { Remove-Item $dest -Force -ErrorAction SilentlyContinue; throw 'Installer SHA256 mismatch - download aborted.' }
$code = [IO.File]::ReadAllText($dest, [Text.Encoding]::UTF8)
Remove-Item $dest -Force -ErrorAction SilentlyContinue
& ([ScriptBlock]::Create($code))
