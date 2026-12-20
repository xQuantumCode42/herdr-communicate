#Requires -Version 7.2
$ErrorActionPreference = 'Stop'
$version = (Get-Content -Raw -LiteralPath (Join-Path $PSScriptRoot 'desktop/mod.json') | ConvertFrom-Json).version
if ($version -notmatch '^\d+\.\d+\.\d+$') { throw 'Invalid release version.' }
$name = "herdr-communicate-$version"
$output = Join-Path $PSScriptRoot 'release'
$null = [IO.Directory]::CreateDirectory($output)
$temporary = Join-Path $output ('.' + [guid]::NewGuid().ToString('N') + '.zip')
$destination = Join-Path $output "$name.zip"
$files = @(
    'README.md', 'README.zh-TW.md', 'install-desktop.ps1', 'uninstall-desktop.ps1', 'communicate.ps1',
    'desktop/mod.json', 'desktop/main.js', 'desktop/bridge.ps1', 'desktop/ManagedServer.psm1', 'desktop/open-codex.ps1',
    'desktop/NativeCodexLauncher.psm1',
    'src/CodexTransport.psm1', 'src/Workflow.psm1'
)
try {
    $zip = [IO.Compression.ZipFile]::Open($temporary, [IO.Compression.ZipArchiveMode]::Create)
    try {
        foreach ($file in $files) {
            $null = [IO.Compression.ZipFileExtensions]::CreateEntryFromFile(
                $zip, (Join-Path $PSScriptRoot $file), "$name/$file", [IO.Compression.CompressionLevel]::Optimal
            )
        }
    } finally { $zip.Dispose() }
    [IO.File]::Move($temporary, $destination, $true)
} finally {
    if ([IO.File]::Exists($temporary)) { [IO.File]::Delete($temporary) }
}
$destination
