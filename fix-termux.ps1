# Deprecated legacy script replaced by AI-Center v3 safe entrypoint. Pure ASCII.
& {
function Ru([string]$b) { [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($b)) }
Write-Host (Ru '0KHRgtCw0YDRi9C5IGZpeC10ZXJtdXgucHMxINC30LDQvNC10L3RkdC9OiDQuNGB0L/QvtC70YzQt9GD0LnRgtC1IFRlcm11eC3Rg9GB0YLQsNC90L7QstGJ0LjQuiDQuNC3IFJFQURNRSDQuNC70Lgg0YHQutGA0LjQv9GCINCy0L7RgdGB0YLQsNC90L7QstC70LXQvdC40Y8g0YLQtdC70LXRhNC+0L3QsC4=')
$u = 'https://raw.githubusercontent.com/nikolaisidorenkoff-creator/ai-center/d9d7ab68c9bf2c9bebd43d3c7757fc3b4c21732e/open-phone-dashboard.ps1'
try {
  $r = Invoke-WebRequest -UseBasicParsing -Uri $u -TimeoutSec 60
  $c = $r.Content
  if ($c -is [byte[]]) { $code = [Text.Encoding]::UTF8.GetString([byte[]]$c) } else { $code = [string]$c }
  & ([ScriptBlock]::Create($code))
} catch { Write-Host ('Download error: ' + $_.Exception.Message) }
}
