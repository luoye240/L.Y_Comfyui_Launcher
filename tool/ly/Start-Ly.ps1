# Run this script from the client PowerShell session.
[CmdletBinding()]
param(
  [ValidateRange(0,100)][int]$Budget=0,
  [ValidateRange(1024,65535)][int]$Port=18746,
  [string[]]$Loras=@(),
  [string[]]$Workflows=@(),
  [string[]]$Combos=@()
)
$ErrorActionPreference='Stop'
$exe=(Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '../../ComfyUIWorkbench.exe')).Path
if (Get-Process -Name ComfyUIWorkbench -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $exe }) {
  throw 'Workbench is already open. Close it manually before enabling external control.'
}
$probe=[System.Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback,$Port)
try { $probe.Start() } finally { $probe.Stop() }
$bytes=New-Object byte[] 32
$rng=[Security.Cryptography.RandomNumberGenerator]::Create()
$sha=[Security.Cryptography.SHA256]::Create()
try {
  $rng.GetBytes($bytes)
  $token=[Convert]::ToBase64String($bytes)
  $hash=$sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($token))
} finally {
  $rng.Dispose()
  $sha.Dispose()
}
$start=[Diagnostics.ProcessStartInfo]::new($exe)
$start.WorkingDirectory=Split-Path -Parent $exe
$start.UseShellExecute=$false
$start.EnvironmentVariables.Remove('LY_TOKEN')
$start.EnvironmentVariables['LY_CONTROL_SHA256']=[BitConverter]::ToString($hash).Replace('-','').ToLowerInvariant()
$start.EnvironmentVariables['LY_PORT']=[string]$Port
$start.EnvironmentVariables['LY_BUDGET']=[string]$Budget
$start.EnvironmentVariables['LY_LORAS']=$Loras -join ';'
$start.EnvironmentVariables['LY_WORKFLOWS']=$Workflows -join ';'
$start.EnvironmentVariables['LY_COMBOS']=$Combos -join ';'
$null=[Diagnostics.Process]::Start($start)
$env:LY_TOKEN=$token
$env:LY_PORT=[string]$Port
Write-Host "LY client environment ready in this shell. Run ly.cmd status when the workbench is ready."
