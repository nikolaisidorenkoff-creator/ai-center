# Deprecated legacy script replaced by AI-Center v3 safe entrypoint. Pure ASCII.
& {
function Ru([string]$b) { [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($b)) }
Write-Host (Ru '0KHRgtCw0YDRi9C5IGIyLnBzMSAoY2F0Ym94KSDQvtGC0LrQu9GO0YfRkdC9LiDQl9Cw0L/Rg9GB0LrQsNGOINCx0LXQt9C+0L/QsNGB0L3Ri9C5INGD0YHRgtCw0L3QvtCy0YnQuNC6INCY0Jgt0YbQtdC90YLRgNCwIHYzINC/0YDRj9C80L4g0LjQtyBHaXRIdWIuLi4=')
$u = 'https://raw.githubusercontent.com/nikolaisidorenkoff-creator/ai-center/main/win/install-ai-center.ps1'
try {
  $r = Invoke-WebRequest -UseBasicParsing -Uri $u -TimeoutSec 60
  $c = $r.Content
  if ($c -is [byte[]]) { $code = [Text.Encoding]::UTF8.GetString([byte[]]$c) } else { $code = [string]$c }
  & ([ScriptBlock]::Create($code))
} catch { Write-Host ('Download error: ' + $_.Exception.Message) }
}
