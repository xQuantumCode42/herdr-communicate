function Read-LauncherConfig([string]$Path) {
    $raw = if ([IO.File]::Exists($Path)) { [IO.File]::ReadAllText($Path) } else { $null }
    $data = if ($null -eq $raw) { @{} } else { ConvertFrom-Json -InputObject $raw -AsHashtable }
    if ($data -isnot [System.Collections.IDictionary] -or
        ($data.Contains('programs') -and $data.programs -isnot [System.Collections.IDictionary]) -or
        ($data.programs -and $data.programs.Contains('codex') -and $data.programs.codex -isnot [System.Collections.IDictionary])) {
        throw "Expected a Herdr program configuration in $Path."
    }
    return @{ Raw = $raw; Data = $data }
}

function Write-LauncherConfig([string]$Path, $Config, [switch]$RemoveEmpty) {
    $current = if ([IO.File]::Exists($Path)) { [IO.File]::ReadAllText($Path) } else { $null }
    if ($current -cne $Config.Raw) { throw "Herdr's programs.json changed during setup. Run the command again." }
    if ($RemoveEmpty -and $Config.Data.Count -eq 0) {
        [IO.File]::Delete($Path)
        return
    }
    $temporary = "$Path.$([guid]::NewGuid().ToString('N')).tmp"
    try {
        [IO.File]::WriteAllText($temporary, (ConvertTo-Json -InputObject $Config.Data -Depth 100))
        [IO.File]::Move($temporary, $Path, ($null -ne $Config.Raw))
    } finally {
        [IO.File]::Delete($temporary)
    }
}

function Test-LauncherCommand($Actual, [string[]]$Expected) {
    return $Actual -is [array] -and $Actual.Count -eq $Expected.Count -and
        (ConvertTo-Json -InputObject $Actual -Compress) -ceq (ConvertTo-Json -InputObject $Expected -Compress)
}

function Get-NativeCodexLauncher([string]$AppHome, [string]$ModDirectory) {
    $path = Join-Path $AppHome 'programs.json'
    $owner = Join-Path $ModDirectory 'native-launcher.json'
    $entry = @('pwsh', '-NoLogo', '-NoProfile', '-File', (Join-Path $ModDirectory 'open-codex.ps1'))
    $config = Read-LauncherConfig $path
    $codex = $config.Data.programs.codex
    $saved = if ([IO.File]::Exists($owner)) { Get-Content -Raw -LiteralPath $owner | ConvertFrom-Json -AsHashtable }
    return @{
        Path = $path; Owner = $owner; Config = $config; Entry = $entry; Saved = $saved
        Codex = $codex; Owned = ($null -ne $saved -and (Test-LauncherCommand $codex.run $entry))
    }
}

function Test-NativeCodexLauncherInstall([string]$AppHome, [string]$ModDirectory) {
    $launcher = Get-NativeCodexLauncher $AppHome $ModDirectory
    if ($launcher.Codex -and $launcher.Codex.Contains('run') -and -not $launcher.Owned -and
        -not (Test-LauncherCommand $launcher.Codex.run @('codex', '--no-daemon'))) {
        throw "Herdr already has a custom Codex launch command in $($launcher.Path). Back up the file and remove only programs.codex.run, then run the installer again."
    }
}

function Enable-NativeCodexLauncher([string]$AppHome, [string]$ModDirectory) {
    Test-NativeCodexLauncherInstall $AppHome $ModDirectory
    $launcher = Get-NativeCodexLauncher $AppHome $ModDirectory
    if ($launcher.Owned) { return }
    $data = $launcher.Config.Data
    if (-not $launcher.Saved) {
        $saved = @{
            hadFile = $null -ne $launcher.Config.Raw
            hadPrograms = $data.Contains('programs')
            hadCodex = $null -ne $launcher.Codex
            run = $launcher.Codex.run
        }
        [IO.File]::WriteAllText($launcher.Owner, ($saved | ConvertTo-Json -Depth 5))
    }
    if (-not $data.Contains('programs')) { $data.programs = @{} }
    if (-not $data.programs.Contains('codex')) { $data.programs.codex = @{} }
    $data.programs.codex.run = $launcher.Entry
    Write-LauncherConfig $launcher.Path $launcher.Config
}

function Disable-NativeCodexLauncher([string]$AppHome, [string]$ModDirectory) {
    $owner = Join-Path $ModDirectory 'native-launcher.json'
    if (-not [IO.File]::Exists($owner)) { return }
    $launcher = Get-NativeCodexLauncher $AppHome $ModDirectory
    if ($launcher.Owned) {
        $data = $launcher.Config.Data
        $saved = $launcher.Saved
        if ($saved.run) { $launcher.Codex.run = $saved.run }
        else { $null = $launcher.Codex.Remove('run') }
        if (-not $saved.hadCodex -and $launcher.Codex.Count -eq 0) { $null = $data.programs.Remove('codex') }
        if (-not $saved.hadPrograms -and $data.programs.Count -eq 0) { $null = $data.Remove('programs') }
        Write-LauncherConfig $launcher.Path $launcher.Config -RemoveEmpty:(-not $saved.hadFile)
    }
    [IO.File]::Delete($owner)
}

Export-ModuleMember -Function Test-NativeCodexLauncherInstall, Enable-NativeCodexLauncher, Disable-NativeCodexLauncher
