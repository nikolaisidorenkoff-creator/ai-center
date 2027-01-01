# Deprecated legacy script replaced by AI-Center v3 safe entrypoint. Pure ASCII.
& {
function Ru([string]$b) { [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($b)) }
Write-Host (Ru '0K3RgtC+0YIg0YHRgtCw0YDRi9C5INGB0LrRgNC40L/RgiAoY29ubmVjdC1hbGwucHMxKSDRg9GB0YLQsNGA0LXQuyDQuCDQsdC+0LvRjNGI0LUg0L3QtSDQuNGB0L/QvtC70YzQt9GD0LXRgtGB0Y8uINCX0LDQv9GD0YHQutCw0Y4g0LHQtdC30L7Qv9Cw0YHQvdGL0Lkg0YPRgdGC0LDQvdC+0LLRidC40LogdjMuLi4=')
$u = 'https://raw.githubusercontent.com/nikolaisidorenkoff-creator/ai-center/main/win/install-ai-center.ps1'
try {
  $r = Invoke-WebRequest -UseBasicParsing -Uri $u -TimeoutSec 60
  $c = $r.Content
  if ($c -is [byte[]]) { $code = [Text.Encoding]::UTF8.GetString([byte[]]$c) } else { $code = [string]$c }
  & ([ScriptBlock]::Create($code))
} catch { Write-Host ('Download error: ' + $_.Exception.Message) }
}
