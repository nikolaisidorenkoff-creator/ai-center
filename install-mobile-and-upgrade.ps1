# AI-Monitor v2 loader: downloads verified installer and runs it in a child scope (safe for irm | iex).
$ErrorActionPreference = 'Stop'
try { [Net.ServicePointManager]::SecurityProtocol = [Enum]::ToObject([Net.SecurityProtocolType], 3072 -bor 12288) } catch {}
$url = 'https://www.kimi.ai/apiv2-files/sign-obj/kimi-fs%2Ffiles%2Fblob%2F60451f75ccf60f3125153876d3c26faaf18e457d661d8e05142de8ea2661e8a6?filename=install-mobile-and-upgrade.ps1&sig=DAaApwtWRNUhwQ0M0lmXnEw1JEAxcloisGuhnkSgB2I=&t=o'
$expected = '60451f75ccf60f3125153876d3c26faaf18e457d661d8e05142de8ea2661e8a6'
$dest = Join-Path $env:TEMP ('aimon-install-' + [guid]::NewGuid().ToString('N') + '.ps1')
$curlExe = Get-Command curl.exe -ErrorAction SilentlyContinue
if ($curlExe) { & $curlExe.Source -fsSL --max-time 120 -o $dest $url }
else { Invoke-WebRequest -Uri $url -OutFile $dest -UseBasicParsing -TimeoutSec 120 }
$hash = (Get-FileHash -Path $dest -Algorithm SHA256).Hash.ToLowerInvariant()
if ($hash -ne $expected) { Remove-Item $dest -Force -ErrorAction SilentlyContinue; throw 'Installer SHA256 mismatch - download aborted.' }
& $dest
Remove-Item $dest -Force -ErrorAction SilentlyContinue
