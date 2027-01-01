# Backward-compatible entrypoint: forwards to exclusive-bind host agent (aimon-host-agent.ps1).
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$target = Join-Path $here 'aimon-host-agent.ps1'
if (-not (Test-Path $target)) {
  $cacheAlt = Join-Path (Join-Path $env:LOCALAPPDATA 'AI-Monitor-Kit') 'aimon-host-agent.ps1'
  if (Test-Path $cacheAlt) { $target = $cacheAlt }
}
& $target @PSBoundParameters
