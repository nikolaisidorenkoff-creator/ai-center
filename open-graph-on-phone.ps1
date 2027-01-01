# Deprecated legacy script replaced by AI-Center v3 safe entrypoint. Pure ASCII.
& {
function Ru([string]$b) { [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($b)) }
Write-Host (Ru '0KHRgtCw0YDRi9C5IG9wZW4tZ3JhcGgtb24tcGhvbmUucHMxINGD0YHRgtCw0YDQtdC7LiDQl9Cw0L/Rg9GB0LrQsNGOINCw0LrRgtGD0LDQu9GM0L3QvtC1INC+0YLQutGA0YvRgtC40LUg0LrQsNGA0YLRiyDQvdCwINGC0LXQu9C10YTQvtC90LUuLi4=')
$u = 'https://raw.githubusercontent.com/nikolaisidorenkoff-creator/ai-center/d9d7ab68c9bf2c9bebd43d3c7757fc3b4c21732e/open-phone-dashboard.ps1'
try {
  $r = Invoke-WebRequest -UseBasicParsing -Uri $u -TimeoutSec 60
  $c = $r.Content
  if ($c -is [byte[]]) { $code = [Text.Encoding]::UTF8.GetString([byte[]]$c) } else { $code = [string]$c }
  & ([ScriptBlock]::Create($code))
} catch { Write-Host ('Download error: ' + $_.Exception.Message) }
}
