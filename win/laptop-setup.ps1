# Deprecated legacy script replaced by AI-Center v3 safe entrypoint. Pure ASCII.
& {
function Ru([string]$b) { [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($b)) }
Write-Host (Ru '0KHRgtCw0YDRi9C5INGD0YHRgtCw0L3QvtCy0YnQuNC6INC90L7Rg9GC0LHRg9C60LAg0LfQsNC80LXQvdGR0L0g0LHQtdC30L7Qv9Cw0YHQvdC+0Lkg0LLQtdGA0YHQuNC10LkgdjMg0LHQtdC3IGNhdGJveC4g0JfQsNC/0YPRgdC60LDRjiDQvtCx0L3QvtCy0LvQtdC90LjQtS4uLg==')
$u = 'https://raw.githubusercontent.com/nikolaisidorenkoff-creator/ai-center/main/win/install-ai-center.ps1'
try {
  $r = Invoke-WebRequest -UseBasicParsing -Uri $u -TimeoutSec 60
  $c = $r.Content
  if ($c -is [byte[]]) { $code = [Text.Encoding]::UTF8.GetString([byte[]]$c) } else { $code = [string]$c }
  & ([ScriptBlock]::Create($code))
} catch { Write-Host ('Download error: ' + $_.Exception.Message) }
}
