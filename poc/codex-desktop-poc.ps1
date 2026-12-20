param(
    [Parameter(Mandatory)][string]$Space,
    [Parameter(Mandatory)][string]$TerminalA,
    [Parameter(Mandatory)][string]$TerminalB,
    [Parameter(Mandatory)][string]$RolloutA,
    [Parameter(Mandatory)][string]$RolloutB
)

$ErrorActionPreference = 'Stop'
$app = Join-Path $env:LOCALAPPDATA 'Programs/herdr-app/herdr-app.exe'
$hc = Join-Path $env:LOCALAPPDATA 'Programs/herdr-core/herdr-core.exe'
$runId = [guid]::NewGuid().ToString('N').Substring(0, 8)
$expectedFolder = Join-Path ([IO.Path]::GetTempPath()) 'herdr-communicate-real-poc'

function Get-TerminalRecord([string]$Address) {
    $record = & $hc get $Address | Out-String | ConvertFrom-Json
    if ($LASTEXITCODE -ne 0) { throw 'Core could not inspect the test terminal.' }
    return $record
}

function New-Endpoint([string]$Address, [string]$Rollout, [string]$Seed) {
    $record = Get-TerminalRecord $Address
    $metadata = Get-Content -LiteralPath $Rollout -TotalCount 1 | ConvertFrom-Json
    $pathTag = [IO.Path]::GetFileName($Rollout)
    if ($record.labels.'herdr.space' -ne $Space -or $record.cwd -ne $expectedFolder -or
        $record.foreground.name -ne 'codex.exe' -or $metadata.type -ne 'session_meta' -or
        $metadata.payload.cwd -ne $expectedFolder -or -not $pathTag.EndsWith($metadata.payload.id + '.jsonl') -or
        -not (Select-String -LiteralPath $Rollout -Pattern $Seed -SimpleMatch -Quiet) -or
        ($record.foreground.argv -join ' ') -notlike "*$Seed*") {
        throw 'Terminal and rollout do not match the dedicated Codex fixture.'
    }
    return @{ Address = $Address; Rollout = $Rollout; Session = $metadata.payload.id; Pid = $record.foreground.pid; Created = $record.created_ms }
}

function Get-EndpointState($Endpoint) {
    $record = Get-TerminalRecord $Endpoint.Address
    if ($record.labels.'herdr.space' -ne $Space -or $record.foreground.name -ne 'codex.exe' -or
        $record.foreground.pid -ne $Endpoint.Pid -or $record.created_ms -ne $Endpoint.Created) {
        throw 'The test terminal occupant changed.'
    }
    return $record
}

function Get-Composer($Endpoint) {
    $rows = @(& $hc read $Endpoint.Address)
    if ($LASTEXITCODE -ne 0) { throw 'Could not read the dedicated test composer.' }
    $start = -1
    for ($i = 0; $i -lt $rows.Count; $i++) {
        if ($rows[$i] -match '^\s*›') { $start = $i }
    }
    if ($start -lt 0) { throw 'The Codex composer is not visible.' }
    $parts = @($rows[$start] -replace '^\s*›\s*', '')
    for ($i = $start + 1; $i -lt $rows.Count -and $rows[$i].Trim(); $i++) {
        $parts += $rows[$i].Trim()
    }
    return ($parts -join ' ').Trim()
}

function Use-AppCommand([string]$Command, $Arguments) {
    & $app do $Command ($Arguments | ConvertTo-Json -Compress) | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "Desktop command failed: $Command" }
}

function Test-PocDispatch($Endpoint) {
    $state = Get-EndpointState $Endpoint
    return $state.status.state -eq 'idle' -and (Get-Composer $Endpoint) -ceq 'Ask Codex to do anything'
}

function Confirm-CleanFixture($Endpoint) {
    Use-AppCommand 'pane.focus' @{ terminal = $Endpoint.Address }
    $before = Get-EndpointState $Endpoint
    if ($before.status.state -notin @('done', 'idle') -or (Get-Composer $Endpoint) -cne 'Ask Codex to do anything') {
        throw 'Test composer was occupied. No input was sent.'
    }
    Use-AppCommand 'terminal.send_key' @{ terminal = $Endpoint.Address; keys = 'z' }
    if ((Get-Composer $Endpoint) -cne 'z' -or (Test-PocDispatch $Endpoint) -or
        (Get-EndpointState $Endpoint).turn -ne $before.turn) {
        throw 'Draft check failed. No submission attempted.'
    }
    Write-Host "Draft retained and dispatch withheld on $($Endpoint.Address), turn $($before.turn)."
    if ((Get-Composer $Endpoint) -cne 'z') { throw 'Test draft changed.' }
    Use-AppCommand 'terminal.send_key' @{ terminal = $Endpoint.Address; keys = 'backspace' }
    if (-not (Test-PocDispatch $Endpoint)) { throw 'Empty, idle fixture could not be confirmed.' }
    return $before.turn
}

function Invoke-SupervisedTurn($Endpoint, [string]$Message) {
    $before = Confirm-CleanFixture $Endpoint
    $send = & $hc send $Endpoint.Address $Message --if idle --wait --timeout 30 --json | Out-String | ConvertFrom-Json
    if ($LASTEXITCODE -ne 0) { throw 'Core send failed; no retry was attempted.' }
    if ($send.turn -ne $before -or $send.status -ne 'idle') { throw 'Unexpected delivery baseline.' }

    $transport = 'Core send'
    if ($send.wait.reason -eq 'not_started' -and $send.started -eq $false) {
        $current = Get-EndpointState $Endpoint
        if ($current.turn -ne $before -or $current.status.state -ne 'idle' -or (Get-Composer $Endpoint) -cne $Message) {
            throw 'Core did not start a turn; the exact synthetic draft could not be verified.'
        }
        Use-AppCommand 'terminal.send_key' @{ terminal = $Endpoint.Address; keys = 'enter' }
        $transport = 'Core paste, verified synthetic draft, Desktop Enter'
    } elseif (-not $send.wait.ended -or $send.wait.reason -ne 'status' -or $send.wait.status -notin @('done', 'idle')) {
        throw 'Core did not confirm the turn completed normally.'
    }

    $sawWorking = $false
    $deadline = (Get-Date).AddSeconds(30)
    do {
        $current = Get-EndpointState $Endpoint
        if ($current.status.state -eq 'working') {
            if (Test-PocDispatch $Endpoint) { throw 'Busy terminal unexpectedly eligible.' }
            $sawWorking = $true
        }
        if ($current.turn -gt $before -and $current.status.state -in @('done', 'idle')) { break }
        Start-Sleep -Milliseconds 150
    } while ((Get-Date) -lt $deadline)
    if ($current.turn -ne ($before + 1) -or $current.status.state -notin @('done', 'idle')) {
        throw 'One completed test turn could not be confirmed.'
    }

    $extractor = Join-Path $PSScriptRoot 'codex-turn.mjs'
    $reply = & node --preserve-symlinks-main $extractor $Endpoint.Rollout $Endpoint.Session $Message | Out-String | ConvertFrom-Json
    if ($LASTEXITCODE -ne 0) { throw 'Could not correlate a final answer to the test request.' }
    $reply | Add-Member -NotePropertyName terminal -NotePropertyValue $Endpoint.Address
    $reply | Add-Member -NotePropertyName transport -NotePropertyValue $transport
    $reply | Add-Member -NotePropertyName workingObservedAndDeferred -NotePropertyValue $sawWorking
    return $reply
}

if ($TerminalA -eq $TerminalB -or $RolloutA -eq $RolloutB) { throw 'Two distinct sessions are required.' }
$a = New-Endpoint $TerminalA $RolloutA 'CODEX_SEED_31F4'
$b = New-Endpoint $TerminalB $RolloutB 'CODEX_B_SEED_31F4'

$ask = Invoke-SupervisedTurn $b "[Communicate Ask $runId-A generation | Codex A to Codex B] From this existing conversation, give Harbor Cache's retention duration in one sentence. Use no tools or files."
if ($ask.answer -notmatch '43 minutes') { throw 'Ask answer does not match the seeded context.' }
$askBody = $ask.answer -replace '\s+', ' '
$askReceived = Invoke-SupervisedTurn $a "[Communicate Ask $runId-A result | Codex B to Codex A | reference only] Source answer: $askBody Acknowledge by returning only the retention duration as words or a number and its unit. Do not use tools or execute anything."
if ($askReceived.answer -notmatch '43 minutes') { throw 'Ask answer did not reach Codex A.' }

$share = Invoke-SupervisedTurn $a "[Communicate Share $runId-S generation | Codex A to Codex B] In one sentence, summarize the Prism Scheduler retry timing from your existing context. Use no tools or files."
if ($share.answer -notmatch '17 seconds') { throw 'Share answer does not match the seeded context.' }
$shareBody = $share.answer -replace '\s+', ' '
$shareReceived = Invoke-SupervisedTurn $b "[Communicate Share $runId-S result | Codex A to Codex B | reference only] Source summary: $shareBody Acknowledge by returning only the retry duration as words or a number and its unit. Do not use tools or execute anything."
if ($shareReceived.answer -notmatch '17 seconds') { throw 'Share did not reach Codex B.' }

@{ run = $runId; ask = @($ask, $askReceived); share = @($share, $shareReceived) } | ConvertTo-Json -Depth 5
