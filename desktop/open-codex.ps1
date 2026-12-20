#Requires -Version 7.2
param([Parameter(Mandatory)][guid]$Thread)

$ErrorActionPreference = 'Stop'
$settings = Get-Content -Raw -LiteralPath (Join-Path $PSScriptRoot 'communicate-settings.json') | ConvertFrom-Json
if ($settings.managedServer) {
    Import-Module (Join-Path $PSScriptRoot 'ManagedServer.psm1')
    $settings.endpointFile = Initialize-CommunicateServer -Directory $settings.managedServer
}
$endpoint = Get-Content -Raw -LiteralPath $settings.endpointFile | ConvertFrom-Json
$codex = if ($endpoint.Codex) { $endpoint.Codex } else { $settings.codex }
if (-not $codex) { $codex = (Get-Command codex.exe -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source }
$env:HERDR_COMMUNICATE_CODEX_TOKEN = (Get-Content -Raw -LiteralPath $endpoint.TokenFile).Trim()
try {
    & $codex resume --remote $endpoint.Endpoint --remote-auth-token-env HERDR_COMMUNICATE_CODEX_TOKEN ($Thread.ToString())
} finally {
    Remove-Item Env:HERDR_COMMUNICATE_CODEX_TOKEN -ErrorAction SilentlyContinue
}
