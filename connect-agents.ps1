# AI-Monitor connector loader: laptop-win agent + real LAN ai-center agent (or fallback) without touching phone bridge.
$ErrorActionPreference = 'Stop'
try { [Net.ServicePointManager]::SecurityProtocol = [Enum]::ToObject([Net.SecurityProtocolType], 3072 -bor 12288) } catch {}
$url = 'https://www.kimi.ai/apiv2-files/sign-obj/kimi-fs%2Ffiles%2Fblob%2Ff4baade9d11b9ab5c035023f3c5c63d25b7559d8f2d8f58df5ea38627b0c6b9a?filename=connect-laptop-and-aicenter.ps1&sig=-GpnEckm7t6wAUr80HJ_Ct7fwg57mV-sCRRzLlXZvhY=&t=o'
$expected = 'f4baade9d11b9ab5c035023f3c5c63d25b7559d8f2d8f58df5ea38627b0c6b9a'
$dest = Join-Path $env:TEMP ('aimon-conn-' + [guid]::NewGuid().ToString('N') + '.ps1')
if (-not $env:TEMP) { $dest = Join-Path ([IO.Path]::GetTempPath()) (Split-Path $dest -Leaf) }
$curlBin = @(Get-Command curl -All -ErrorAction SilentlyContinue | Where-Object { $_.CommandType -eq 'Application' } | Select-Object -First 1)
if ($curlBin.Count -gt 0) { & $curlBin[0].Source -fsSL --max-time 60 -o $dest $url }
else { Invoke-WebRequest -Uri $url -OutFile $dest -UseBasicParsing -TimeoutSec 60 }
$hash = (Get-FileHash -Path $dest -Algorithm SHA256).Hash.ToLowerInvariant()
if ($hash -ne $expected) { Remove-Item $dest -Force -ErrorAction SilentlyContinue; throw 'Script SHA256 mismatch.' }
$code = [IO.File]::ReadAllText($dest, [Text.Encoding]::UTF8)
Remove-Item $dest -Force -ErrorAction SilentlyContinue
& ([ScriptBlock]::Create($code))
