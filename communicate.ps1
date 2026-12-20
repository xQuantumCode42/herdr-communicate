#Requires -Version 7.2
[CmdletBinding()]
param(
    [Parameter(Mandatory, Position = 0)][ValidateSet('ask','share','status','resume','compatible-tabs')][string]$Command,
    [ValidatePattern('^t[0-9a-z]+$')][string]$Source,
    [ValidatePattern('^t[0-9a-z]+$')][string]$Target,
    [ValidateLength(1,12000)][string]$Instruction,
    [guid]$RequestId = [guid]::Empty,
    [string]$EndpointFile,
    [string]$StateDirectory = (Join-Path $env:LOCALAPPDATA 'herdr-communicate'),
    [ValidateRange(0,120)][int]$WaitSeconds = 0,
    [switch]$Live,
    [switch]$PrepareOnly,
    [string]$ExpectedSpace,
    [string]$SourceLabel,
    [string]$TargetLabel
)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'src/CodexTransport.psm1')
Import-Module (Join-Path $PSScriptRoot 'src/Workflow.psm1')

$programs = Join-Path $env:LOCALAPPDATA 'Programs'
$app = Join-Path $programs 'herdr-app/herdr-app.exe'
$core = Join-Path $programs 'herdr-core/herdr-core.exe'
$StateDirectory = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($StateDirectory)

function Read-ExternalJson([string]$Program, [string[]]$Arguments) {
    $value = & $Program @Arguments | Out-String
    if ($LASTEXITCODE -ne 0 -or -not $value.Trim()) { throw "Could not read Herdr metadata from $([IO.Path]::GetFileName($Program))." }
    return ($value | ConvertFrom-Json -AsHashtable -Depth 40)
}

function Read-TerminalBinding($SpaceRecord, [string]$Address, $Processes, [uri]$EndpointUri) {
    $panes = @($SpaceRecord.tabs.terminals | Where-Object terminal -CEQ $Address)
    $record = Read-ExternalJson $core @('get', $Address)
    if ($panes.Count -ne 1 -or $panes[0].app -cne 'codex' -or $record.address -cne $Address -or
        $record.labels.'herdr.space' -cne $SpaceRecord.id -or $record.state -cne 'live' -or
        -not $record.pid -or -not $record.created_ms -or -not $record.cwd) {
        throw "Terminal $Address is not a live Codex terminal in the selected local Space."
    }

    $root = $Processes.byId[[uint32]$record.pid]
    if (-not $root) { throw "Terminal $Address has no live shell process." }
    $pending = [Collections.Generic.Queue[object]]::new()
    $pending.Enqueue($root)
    $candidates = @(
        while ($pending.Count) {
            $process = $pending.Dequeue()
            foreach ($child in $Processes.byParent[[uint32]$process.ProcessId]) {
                if ($child.CreationDate -ge $process.CreationDate) { $pending.Enqueue($child) }
            }
            if ($process.Name -ieq 'codex.exe' -and $process.CommandLine -and $process.CreationDate) { $process }
        }
    )
    if ($candidates.Count -ne 1) { throw "Terminal $Address does not have exactly one live Codex process." }
    $arguments = @([regex]::Matches($candidates[0].CommandLine, '"[^"]*"|[^\s"]+') | ForEach-Object { $_.Value.Trim('"') })
    $remote = [Array]::IndexOf($arguments, '--remote')
    $threads = @($arguments | Select-Object -Skip 2 | Where-Object {
        $_ -match '^[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$'
    })
    if ($arguments[1] -cne 'resume' -or $remote -lt 2 -or $remote + 1 -ge $arguments.Count -or
        @($arguments | Where-Object { $_ -eq '--remote' -or $_ -like '--remote=*' }).Count -ne 1 -or
        $arguments -contains '--last' -or $threads.Count -ne 1 -or
        ([uri]$arguments[$remote + 1]).AbsoluteUri -cne $EndpointUri.AbsoluteUri) {
        throw 'This Codex tab is not connected to Communicate. Use Open a Communicate Codex tab.'
    }
    $thread = ([guid]$threads[0]).ToString()
    $native = (Invoke-CodexRpc $connection 'thread/read' @{ threadId = $thread; includeTurns = $false }).thread
    if ($native.id -cne $thread -or $native.cwd -ine $record.cwd -or $native.status.type -notin @('active','idle')) {
        throw "The App Server does not own the live Codex thread for terminal $Address."
    }
    $codex = $candidates[0]
    return @{
        address = $Address; thread = $thread; cwd = $record.cwd
        terminalPid = $record.pid; terminalCreated = $record.created_ms
        codexPid = $codex.ProcessId; codexCreated = $codex.CreationDate.ToUniversalTime().Ticks
    }
}

function Read-ProcessIndex {
    $processes = Get-CimInstance Win32_Process -Property ProcessId, ParentProcessId, Name, CommandLine, CreationDate
    $index = @{ byId = @{}; byParent = @{} }
    foreach ($process in $processes) {
        $index.byId[[uint32]$process.ProcessId] = $process
        $index.byParent[[uint32]$process.ParentProcessId] += @($process)
    }
    return $index
}

function Read-CurrentBinding([string]$From, [string]$To) {
    if ($From -eq $To) { throw 'Source and target must be different terminals.' }
    $layout = Read-ExternalJson $app @('ls')
    $spaces = @($layout.spaces | Where-Object {
        -not $_.machine -and $From -cin $_.tabs.terminals.terminal -and $To -cin $_.tabs.terminals.terminal
    })
    if ($spaces.Count -ne 1) { throw 'Both terminals must be in one local Herdr Desktop Space.' }
    $index = Read-ProcessIndex
    $fromBinding = Read-TerminalBinding $spaces[0] $From $index $endpointUri
    $toBinding = Read-TerminalBinding $spaces[0] $To $index $endpointUri
    if ($fromBinding.thread -ceq $toBinding.thread) { throw 'The terminals must represent different Codex threads.' }
    return @{ endpoint = $endpointUri.AbsoluteUri; space = $spaces[0].id; source = $fromBinding; target = $toBinding }
}

function Confirm-CurrentBinding($Saved) {
    $current = Read-CurrentBinding $Saved.source.address $Saved.target.address
    if ($current.space -cne $Saved.space -or $current.endpoint -cne $Saved.endpoint) {
        throw 'The original Space or App Server binding changed. Submission was withheld.'
    }
    foreach ($side in 'source', 'target') {
        foreach ($key in $Saved[$side].Keys) {
            if ($current[$side][$key] -cne $Saved[$side][$key]) {
                throw "The original $side terminal or Codex process changed. Submission was withheld."
            }
        }
    }
}

$newRequest = $Command -in @('ask','share')
$compatibilityCheck = $Command -eq 'compatible-tabs'
if ($newRequest -and (-not $Source -or -not $Target -or [string]::IsNullOrWhiteSpace($Instruction) -or
    ($RequestId -ne [guid]::Empty -and -not $PrepareOnly))) {
    throw 'Ask and Share require -Source, -Target, and -Instruction.'
}
if (-not $newRequest -and -not $compatibilityCheck -and ($RequestId -eq [guid]::Empty -or $Source -or $Target -or $Instruction)) {
    throw 'Status and resume require -RequestId and use the original stored endpoints.'
}
if (($Live -and $Command -ne 'status') -or ($Command -eq 'status' -and $WaitSeconds)) {
    throw '-Live is available for status. -WaitSeconds is available for ask, share, and resume.'
}
if ($PrepareOnly -and (-not $newRequest -or $WaitSeconds)) {
    throw '-PrepareOnly creates a durable Ask or Share without starting a submission.'
}
if ($compatibilityCheck -and (-not $ExpectedSpace -or $Source -or $Target -or $Instruction -or $RequestId -ne [guid]::Empty)) {
    throw 'The compatibility check requires -ExpectedSpace.'
}
if ($ExpectedSpace -and -not ($newRequest -or $compatibilityCheck)) {
    throw '-ExpectedSpace is available for Ask, Share, and compatibility checks.'
}
if (($Command -ne 'status' -or $Live) -and -not $EndpointFile) {
    throw 'Supply -EndpointFile for any operation that connects to Codex.'
}

$request = $null
$connection = $null
$requestPath = if (-not $newRequest -and -not $compatibilityCheck) { Join-Path $StateDirectory ($RequestId.ToString() + '.json') }
try {
    if ($requestPath) { $request = Read-CommunicationRequest $requestPath }
    if ($Command -ne 'status' -or $Live) {
        if (-not $IsWindows) { throw 'The first slice supports Herdr Desktop on Windows.' }
        $endpointPath = (Resolve-Path -LiteralPath $EndpointFile).Path
        $endpoint = Get-Content -Raw -LiteralPath $endpointPath | ConvertFrom-Json -AsHashtable
        $endpointUri = [uri]$endpoint.Endpoint
        if ($request -and $request.binding.endpoint -cne $endpointUri.AbsoluteUri) {
            throw 'The supplied App Server does not match the stored request.'
        }
        $connection = Open-CodexConnection $endpoint
    }
    if ($compatibilityCheck) {
        $layout = Read-ExternalJson $app @('ls')
        $space = $layout.spaces | Where-Object { $_.id -ceq $ExpectedSpace -and -not $_.machine }
        $terminals = @($space.tabs.terminals | Where-Object app -CEQ 'codex')
        $addresses = @(
            if ($terminals.Count) {
                $index = Read-ProcessIndex
                foreach ($terminal in $terminals) {
                    try {
                        $binding = Read-TerminalBinding $space $terminal.terminal $index $endpointUri
                        $binding.address
                    } catch {
                        # An unverified terminal must not be offered for submission.
                    }
                }
            }
        )
        ConvertTo-Json -InputObject $addresses -Compress
        return
    }
    $observe = { param($Phase) Find-CodexPhase $connection $Phase }
    if ($Command -eq 'status') {
        if ($Live) { Get-CommunicationStatus $request -Observe $observe | ConvertTo-Json -Depth 12 }
        else { Get-CommunicationStatus $request | ConvertTo-Json -Depth 12 }
        return
    }
    if ($newRequest) {
        $binding = Read-CurrentBinding $Source $Target
        if ($ExpectedSpace -and $binding.space -cne $ExpectedSpace) {
            throw 'The source or target moved out of the Space where the request was composed.'
        }
        $request = New-CommunicationRequest $Command.ToLowerInvariant() $Instruction $binding
        if ($SourceLabel -or $TargetLabel) {
            $request.tabLabels = @{ source = $SourceLabel; target = $TargetLabel }
        }
        if ($RequestId -ne [guid]::Empty) { $request.id = $RequestId.ToString() }
        $null = [IO.Directory]::CreateDirectory([IO.Path]::GetFullPath($StateDirectory))
        $requestPath = Join-Path $StateDirectory ($request.id + '.json')
        if ($PrepareOnly) {
            $prepareLock = [IO.File]::Open("$requestPath.lock", [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::Write, [IO.FileShare]::None)
            try {
                if ([IO.File]::Exists($requestPath)) {
                    $saved = Read-CommunicationRequest $requestPath
                    if ($saved.kind -cne $request.kind -or $saved.instruction -cne $Instruction -or
                        $saved.binding.space -cne $binding.space -or $saved.binding.endpoint -cne $binding.endpoint -or
                        $saved.binding.source.address -cne $Source -or $saved.binding.target.address -cne $Target) {
                        throw 'This draft ID already belongs to different saved content. Reopen the form before composing a new request.'
                    }
                    $request = $saved
                } else {
                    Save-CommunicationRequest $requestPath $request
                }
            } finally {
                $prepareLock.Dispose()
            }
            Get-CommunicationStatus $request | ConvertTo-Json -Depth 12
            return
        }
        Save-CommunicationRequest $requestPath $request
    }

    $deadline = [DateTimeOffset]::UtcNow.AddSeconds($WaitSeconds)
    do {
        $lock = [IO.File]::Open("$requestPath.lock", [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::Write, [IO.FileShare]::None)
        try {
            $request = Read-CommunicationRequest $requestPath
            $step = @{
                Path = $requestPath; Request = $request; Observe = $observe
                ValidateBinding = { param($Binding) Confirm-CurrentBinding $Binding }
                Submit = { param($Phase) Submit-CodexPhase $connection $Phase }
            }
            Invoke-CommunicationStep @step
        } finally {
            $lock.Dispose()
        }
        if ($request.delivery -and $request.delivery.state -eq 'completed') { break }
        if ([DateTimeOffset]::UtcNow -ge $deadline) { break }
        Start-Sleep -Milliseconds 750
    } while ([DateTimeOffset]::UtcNow -lt $deadline)
    Get-CommunicationStatus $request | ConvertTo-Json -Depth 12
} catch {
    if ($requestPath -and $request) {
        $output = Get-CommunicationStatus $request
        $output.error = $_.Exception.Message
        $output | ConvertTo-Json -Depth 12
        exit 1
    }
    throw
} finally {
    if ($connection) { $connection.socket.Dispose() }
}
