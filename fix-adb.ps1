# Deprecated legacy script replaced by AI-Center v3 safe entrypoint. Pure ASCII.
& {
function Ru([string]$b) { [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($b)) }
Write-Host (Ru '0KHRgtCw0YDRi9C5IGZpeC1hZGIucHMxINC90LUg0LjRgdC/0L7Qu9GM0LfRg9C50YLQtS4g0J7RgtC60YDRi9Cy0LDRjiDQv9GA0L7QstC10YDQtdC90L3Ri9C5INGB0LrRgNC40L/RgiDRgdCw0LzQvtCy0L7RgdGB0YLQsNC90L7QstC70LXQvdC40Y8g0LTQsNGI0LHQvtGA0LTQsCDQuCDQvNC+0YHRgtCwINGC0LXQu9C10YTQvtC90LAuLi4=')
$u = 'https://raw.githubusercontent.com/nikolaisidorenkoff-creator/ai-center/d9d7ab68c9bf2c9bebd43d3c7757fc3b4c21732e/open-phone-dashboard.ps1'
try {
  $r = Invoke-WebRequest -UseBasicParsing -Uri $u -TimeoutSec 60
  $c = $r.Content
  if ($c -is [byte[]]) { $code = [Text.Encoding]::UTF8.GetString([byte[]]$c) } else { $code = [string]$c }
  & ([ScriptBlock]::Create($code))
} catch { Write-Host ('Download error: ' + $_.Exception.Message) }
}
