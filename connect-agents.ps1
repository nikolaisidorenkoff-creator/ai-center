# Deprecated legacy script replaced by AI-Center v3 safe entrypoint. Pure ASCII.
& {
function Ru([string]$b) { [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($b)) }
Write-Host (Ru '0KHRgtCw0YDRi9C5INC60L7QvdC90LXQutGC0L7RgCDQt9Cw0LzQtdC90ZHQvSDQtdC00LjQvdGL0Lwg0YPRgdGC0LDQvdC+0LLRidC40LrQvtC8INCY0Jgt0YbQtdC90YLRgNCwIHYzICjRgNC10LDQu9GM0L3Ri9C5INGF0LDQsSDQt9Cw0LTQsNGHICsg0Y3QutGB0LrQu9GO0LfQuNCy0L3Ri9C5INCw0LPQtdC90YIpLiDQl9Cw0L/Rg9GB0LrQsNGOINC10LPQvi4uLg==')
$u = 'https://raw.githubusercontent.com/nikolaisidorenkoff-creator/ai-center/main/win/install-ai-center.ps1'
try {
  $r = Invoke-WebRequest -UseBasicParsing -Uri $u -TimeoutSec 60
  $c = $r.Content
  if ($c -is [byte[]]) { $code = [Text.Encoding]::UTF8.GetString([byte[]]$c) } else { $code = [string]$c }
  & ([ScriptBlock]::Create($code))
} catch { Write-Host ('Download error: ' + $_.Exception.Message) }
}
