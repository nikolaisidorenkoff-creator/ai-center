# Deprecated legacy script replaced by AI-Center v3 safe entrypoint. Pure ASCII.
& {
function Ru([string]$b) { [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($b)) }
Write-Host (Ru '0KHRgtCw0YDRi9C5IHdpZmktcGhvbmUucHMxINC90LUg0LjRgdC/0L7Qu9GM0LfRg9C50YLQtTog0L7QvSDQvdC10YHRgtCw0LHQuNC70LXQvS4g0J7RgtC60YDRi9Cy0LDRjiDQsNC60YLRg9Cw0LvRjNC90L7QtSDQstC+0YHRgdGC0LDQvdC+0LLQu9C10L3QuNC1INC60LDRgNGC0Ysg0YLQtdC70LXRhNC+0L3QsC4uLg==')
$u = 'https://raw.githubusercontent.com/nikolaisidorenkoff-creator/ai-center/d9d7ab68c9bf2c9bebd43d3c7757fc3b4c21732e/open-phone-dashboard.ps1'
try {
  $r = Invoke-WebRequest -UseBasicParsing -Uri $u -TimeoutSec 60
  $c = $r.Content
  if ($c -is [byte[]]) { $code = [Text.Encoding]::UTF8.GetString([byte[]]$c) } else { $code = [string]$c }
  & ([ScriptBlock]::Create($code))
} catch { Write-Host ('Download error: ' + $_.Exception.Message) }
}
