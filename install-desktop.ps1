#Requires -Version 7.2
[CmdletBinding()]
param(
    [string]$EndpointFile,
    [switch]$UseManagedServer,
    [string]$AppHome,
    [string]$StateDirectory = (Join-Path $env:LOCALAPPDATA 'herdr-communicate/desktop')
)

$ErrorActionPreference = 'Stop'
if (-not $IsWindows) { throw 'This Herdr Desktop integration currently supports Windows.' }
if ($EndpointFile -and $UseManagedServer) { throw 'Choose either -EndpointFile or -UseManagedServer.' }
if (-not $AppHome) {
    $AppHome = if ($env:HERDR_APP_HOME) { $env:HERDR_APP_HOME }
    elseif ($env:XDG_CONFIG_HOME) { Join-Path $env:XDG_CONFIG_HOME 'herdr-app' }
    else { Join-Path $env:USERPROFILE '.config/herdr-app' }
}
$AppHome = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($AppHome)
$destination = Join-Path $AppHome 'mods/herdr-communicate'
$settings = Join-Path $destination 'communicate-settings.json'
$previous = $null
if (Test-Path -LiteralPath $destination) {
    if (Test-Path -LiteralPath $settings -PathType Leaf) { $previous = Get-Content -Raw -LiteralPath $settings | ConvertFrom-Json }
    if ($previous.mod -cne 'herdr-communicate') {
        throw "A different mod already occupies $destination."
    }
}
Import-Module (Join-Path $PSScriptRoot 'desktop/NativeCodexLauncher.psm1')
Test-NativeCodexLauncherInstall $AppHome $destination
if (-not $PSBoundParameters.ContainsKey('StateDirectory') -and $previous.stateDirectory) {
    $StateDirectory = $previous.stateDirectory
}
$managedServer = $null
if (-not $EndpointFile -and -not $UseManagedServer -and $previous.endpointFile) {
    $EndpointFile = $previous.endpointFile
    $managedServer = $previous.managedServer
}
if (-not $EndpointFile) {
    $statePath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($StateDirectory)
    $managedServer = Join-Path (Split-Path -Parent $statePath) 'server'
    Import-Module (Join-Path $PSScriptRoot 'desktop/ManagedServer.psm1')
    $EndpointFile = Initialize-CommunicateServer -Directory $managedServer
}
$endpointPath = (Resolve-Path -LiteralPath $EndpointFile).Path
$endpoint = Get-Content -Raw -LiteralPath $endpointPath | ConvertFrom-Json
$uri = [uri]$endpoint.Endpoint
if (-not $uri.IsAbsoluteUri -or $uri.Scheme -ne 'ws' -or $uri.Host -ne '127.0.0.1' -or
    $uri.UserInfo -or $uri.Query -or $uri.Fragment -or
    -not $endpoint.TokenFile -or -not [IO.Path]::IsPathFullyQualified($endpoint.TokenFile) -or
    -not (Test-Path -LiteralPath $endpoint.TokenFile -PathType Leaf)) {
    throw 'Supply an endpoint JSON for an authenticated loopback Codex App Server.'
}
$null = New-Item -ItemType Directory -Path $destination -Force
$null = New-Item -ItemType Directory -Path (Join-Path $destination 'src') -Force
function Copy-ModFile([string]$From, [string]$To) {
    if ((Test-Path -LiteralPath $To -PathType Leaf) -and
        (Get-FileHash -LiteralPath $From).Hash -eq (Get-FileHash -LiteralPath $To).Hash) { return }
    Copy-Item -LiteralPath $From -Destination $To -Force
}
foreach ($name in 'main.js', 'bridge.ps1', 'open-codex.ps1', 'ManagedServer.psm1') {
    Copy-ModFile (Join-Path $PSScriptRoot "desktop/$name") (Join-Path $destination $name)
}
Copy-ModFile (Join-Path $PSScriptRoot 'communicate.ps1') (Join-Path $destination 'communicate.ps1')
foreach ($name in 'CodexTransport.psm1', 'Workflow.psm1') {
    Copy-ModFile (Join-Path $PSScriptRoot "src/$name") (Join-Path $destination "src/$name")
}
@{
    mod = 'herdr-communicate'
    endpointFile = $endpointPath
    managedServer = $managedServer
    codex = (Get-Command codex.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1).Source
    stateDirectory = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($StateDirectory)
    powershell = (Get-Process -Id $PID).Path
} | ConvertTo-Json | Set-Content -LiteralPath $settings -Encoding utf8NoBOM
Copy-ModFile (Join-Path $PSScriptRoot 'desktop/mod.json') (Join-Path $destination 'mod.json')
Enable-NativeCodexLauncher $AppHome $destination
Write-Information 'New local tabs opened from New tab → Codex in Herdr are ready to use Communicate.' -InformationAction Continue
$destination
