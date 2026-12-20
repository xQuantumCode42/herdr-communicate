#Requires -Version 7.2
[CmdletBinding()]
param([string]$AppHome)

$ErrorActionPreference = 'Stop'
if (-not $IsWindows) { throw 'This Herdr Desktop integration currently supports Windows.' }
if (-not $AppHome) {
    $AppHome = if ($env:HERDR_APP_HOME) { $env:HERDR_APP_HOME }
    elseif ($env:XDG_CONFIG_HOME) { Join-Path $env:XDG_CONFIG_HOME 'herdr-app' }
    else { Join-Path $env:USERPROFILE '.config/herdr-app' }
}
$AppHome = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($AppHome)
$mod = Join-Path $AppHome 'mods/herdr-communicate'
$entry = Join-Path $mod 'main.js'
if (-not (Test-Path -LiteralPath $entry -PathType Leaf)) {
    Write-Output 'Herdr Communicate is already removed.'
    return
}
$settings = Join-Path $mod 'communicate-settings.json'
if (-not (Test-Path -LiteralPath $settings -PathType Leaf) -or
    (Get-Content -Raw -LiteralPath $settings | ConvertFrom-Json).mod -cne 'herdr-communicate') {
    throw "The mod at $mod is not a recognized Communicate installation."
}
if (Test-Path -LiteralPath (Join-Path $mod 'link.js') -PathType Leaf) {
    throw "The mod at $mod has a custom link handler."
}

$app = Join-Path $env:LOCALAPPDATA 'Programs/herdr-app/herdr-app.exe'
if (Test-Path -LiteralPath $app -PathType Leaf) {
    $PSNativeCommandUseErrorActionPreference = $false
    $previousHome = $env:HERDR_APP_HOME
    try {
        $env:HERDR_APP_HOME = $AppHome
        $raw = & $app status 2>$null | Out-String
        if ($LASTEXITCODE -eq 0 -and $raw.Trim()) {
            $status = $raw | ConvertFrom-Json
            if (($status.overlays | ConvertTo-Json -Depth 6 -Compress) -match '"mod-herdr-communicate"') {
                throw 'Save any text in the Communicate window, close it, then run uninstall again.'
            }
        }
    } finally { $env:HERDR_APP_HOME = $previousHome }
}

$backup = Join-Path $AppHome ('mod-backups/herdr-communicate-' + [guid]::NewGuid())
$null = New-Item -ItemType Directory -Path $backup -Force
Copy-Item -LiteralPath $settings -Destination $backup
$manifest = Join-Path $mod 'mod.json'
if (Test-Path -LiteralPath $manifest -PathType Leaf) {
    Copy-Item -LiteralPath $manifest -Destination $backup
}
Import-Module (Join-Path $PSScriptRoot 'desktop/NativeCodexLauncher.psm1')
Disable-NativeCodexLauncher $AppHome $mod
# With no view entry, Herdr drops the mod. Existing settings and workers stay in place.
Move-Item -LiteralPath $entry -Destination (Join-Path $backup 'main.js')
Write-Output "Removed Herdr Communicate. Backup saved at $backup"
