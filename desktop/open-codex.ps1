#Requires -Version 7.2
param([guid]$Thread = [guid]::Empty)

$ErrorActionPreference = 'Stop'
$settings = Get-Content -Raw -LiteralPath (Join-Path $PSScriptRoot 'communicate-settings.json') | ConvertFrom-Json
if ($settings.managedServer) {
    Import-Module (Join-Path $PSScriptRoot 'ManagedServer.psm1')
    $settings.endpointFile = Initialize-CommunicateServer -Directory $settings.managedServer
}
$endpoint = Get-Content -Raw -LiteralPath $settings.endpointFile | ConvertFrom-Json
$codex = if ($endpoint.Codex) { $endpoint.Codex } else { $settings.codex }
if (-not $codex) { $codex = (Get-Command codex.exe -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source }
$connection = $null
try {
    if ($Thread -eq [guid]::Empty) {
        Import-Module (Join-Path $PSScriptRoot 'src/CodexTransport.psm1')
        $connection = Open-CodexConnection $endpoint
        $Thread = New-CommunicateCodexThread $connection (Get-Location).ProviderPath
    }
    $env:HERDR_COMMUNICATE_CODEX_TOKEN = (Get-Content -Raw -LiteralPath $endpoint.TokenFile).Trim()
    & $codex resume --remote $endpoint.Endpoint --remote-auth-token-env HERDR_COMMUNICATE_CODEX_TOKEN ($Thread.ToString())
    exit $LASTEXITCODE
} finally {
    Remove-Item Env:HERDR_COMMUNICATE_CODEX_TOKEN -ErrorAction SilentlyContinue
    if ($connection) { $connection.socket.Dispose() }
}
