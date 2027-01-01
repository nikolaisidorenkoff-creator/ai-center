$ErrorActionPreference = 'Stop'
$u = 'https://www.kimi.ai/apiv2-files/sign-obj/kimi-fs%2Ffiles%2Fblob%2F4e2e445422b410012124957cd7f26c7bedaeba10205c56f383764441c6cc2703?filename=open-phone-dashboard.ps1&sig=KfJf9K0Hy_84rz71G101DvjcftP0toNqO361VmyGIcY=&t=o'
$expected = '4e2e445422b410012124957cd7f26c7bedaeba10205c56f383764441c6cc2703'
$tmp = Join-Path ([IO.Path]::GetTempPath()) ('aimon-openmap-' + [Guid]::NewGuid().ToString('N') + '.ps1')
$curlExe = (Get-Command curl -All -ErrorAction SilentlyContinue | Where-Object { $_.CommandType -eq 'Application' } | Select-Object -First 1).Source
$ok = $false
for ($i = 0; $i -lt 3 -and -not $ok; $i++) {
    try {
        if ($curlExe) { & $curlExe -fsSL --max-time 90 $u -o $tmp } else { Invoke-WebRequest -Uri $u -OutFile $tmp -UseBasicParsing -TimeoutSec 90 }
        if ((Test-Path $tmp) -and ((Get-FileHash $tmp -Algorithm SHA256).Hash.ToLower() -eq $expected)) { $ok = $true }
    } catch { Start-Sleep -Seconds 2 }
}
if (-not $ok) { throw 'AIMon: failed to download open-phone-dashboard.ps1 or checksum mismatch' }
$code = [IO.File]::ReadAllText($tmp, [Text.Encoding]::UTF8)
Remove-Item $tmp -Force -ErrorAction SilentlyContinue
& ([ScriptBlock]::Create($code))
