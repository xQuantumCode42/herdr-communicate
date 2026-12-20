#Requires -Version 7.2
param(
    [Parameter(Mandatory)][ValidateSet('submit','list','view','recover','worker','new-tab')][string]$Action,
    [string]$Space,
    [string]$DraftJson,
    [guid]$RequestId = [guid]::Empty,
    [switch]$Background
)

$ErrorActionPreference = 'Stop'
$PSStyle.OutputRendering = 'PlainText'
trap {
    [Console]::Error.WriteLine($_.Exception.Message)
    exit 1
}
Import-Module (Join-Path $PSScriptRoot 'src/Workflow.psm1')
$config = Get-Content -Raw -LiteralPath (Join-Path $PSScriptRoot 'communicate-settings.json') | ConvertFrom-Json
if ($config.managedServer -and $Action -in @('new-tab','submit','recover')) {
    Import-Module (Join-Path $PSScriptRoot 'ManagedServer.psm1')
    $config.endpointFile = Initialize-CommunicateServer -Directory $config.managedServer
}
$cli = Join-Path $PSScriptRoot 'communicate.ps1'
$cliOptions = @{ EndpointFile = $config.endpointFile; StateDirectory = $config.stateDirectory }
$endpoint = ([uri](Get-Content -Raw -LiteralPath $config.endpointFile | ConvertFrom-Json).Endpoint).AbsoluteUri

function Start-RequestWorker([guid]$Id) {
    Start-Process -FilePath $config.powershell -WindowStyle Hidden -ArgumentList @(
        '-NoLogo', '-NoProfile', '-NonInteractive', '-File', ('"' + $PSCommandPath + '"'),
        'worker', '-RequestId', $Id.ToString()
    )
}

function Read-SpaceRequests {
    $files = Get-ChildItem -LiteralPath $config.stateDirectory -Filter '*.json' -File -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTimeUtc -Descending
    foreach ($file in $files) {
        $request = Read-CommunicationRequest $file.FullName
        if ($request.binding.space -ceq $Space -and $request.binding.endpoint -ceq $endpoint) { $request }
    }
}

function Get-RecentRequests {
    Read-SpaceRequests | Select-Object -First 6 | ForEach-Object {
        $status = Get-CommunicationStatus $_
        @{
            id = $status.id; kind = $status.kind; state = $status.state; source = $status.source; target = $status.target
            sourceLabel = $_.tabLabels.source; targetLabel = $_.tabLabels.target
        }
    }
}

switch ($Action) {
    'new-tab' {
        $app = Join-Path $env:LOCALAPPDATA 'Programs/herdr-app/herdr-app.exe'
        $layout = & $app ls | Out-String | ConvertFrom-Json
        $local = @($layout.spaces | Where-Object { $_.id -ceq $Space -and -not $_.machine })
        if ($local.Count -ne 1 -or -not $local[0].folder -or -not (Test-Path -LiteralPath $local[0].folder -PathType Container)) {
            throw 'A local Herdr Space with an available folder is required.'
        }
        Import-Module (Join-Path $PSScriptRoot 'src/CodexTransport.psm1')
        $server = Get-Content -Raw -LiteralPath $config.endpointFile | ConvertFrom-Json
        $connection = Open-CodexConnection $server
        try {
            $thread = (Invoke-CodexRpc $connection 'thread/start' @{ cwd = $local[0].folder; ephemeral = $false }).thread
            $threadId = [guid]$thread.id
            if ($threadId -eq [guid]::Empty) { throw 'Codex did not return a usable session ID.' }
            # Codex only materializes a new rollout after something has been recorded.
            # Persist a neutral connection marker without starting a model turn.
            $null = Invoke-CodexRpc $connection 'thread/inject_items' @{
                threadId = $threadId.ToString()
                items = @(@{ type = 'message'; role = 'user'; content = @(
                    @{ type = 'input_text'; text = '[Herdr Communicate setup] This new Codex session is connected.' }
                ) })
            }
            $arguments = @($config.powershell, '-NoLogo', '-NoProfile', '-File',
                (Join-Path $PSScriptRoot 'open-codex.ps1'), $threadId.ToString())
            $tab = @{ name = 'Communicate Codex'; space = $Space; folder = $local[0].folder; argv = $arguments; focus = -not $Background }
            $result = & $app do tab.new ($tab | ConvertTo-Json -Depth 5 -Compress) | Out-String | ConvertFrom-Json
            if ($LASTEXITCODE -ne 0 -or -not $result.terminal -or $result.space -cne $Space) {
                throw 'Herdr could not open the new Codex tab in the current Space.'
            }
            # Keep the zero-turn thread loaded until the new terminal has joined it.
            $core = Join-Path $env:LOCALAPPDATA 'Programs/herdr-core/herdr-core.exe'
            for ($attempt = 0; $attempt -lt 24; $attempt++) {
                Start-Sleep -Milliseconds 200
                $terminal = & $core get $result.terminal | Out-String | ConvertFrom-Json
                if ($terminal.status.app -ceq 'codex') { break }
            }
            if ($terminal.status.app -cne 'codex') {
                throw 'Codex did not attach to the new tab. Check the error in the new Herdr tab.'
            }
            @{ terminal = $result.terminal; thread = $threadId.ToString() } | ConvertTo-Json
        } finally { $connection.socket.Dispose() }
    }
    'submit' {
        $draft = $DraftJson | ConvertFrom-Json
        $draftId = if ($draft.id) { [guid]$draft.id } else { [guid]::NewGuid() }
        # PrepareOnly checks the live binding and commits the request before the modal closes.
        $json = & $cli $draft.kind -Source $draft.source -Target $draft.target -Instruction $draft.instruction `
            -SourceLabel $draft.sourceLabel -TargetLabel $draft.targetLabel `
            -PrepareOnly -ExpectedSpace $Space -RequestId $draftId @cliOptions
        $request = $json | Out-String | ConvertFrom-Json
        if ($request.error -or -not $request.id) { throw 'Could not prepare the communication request.' }
        try { if ($request.state -ne 'completed') { Start-RequestWorker $request.id } } catch {
            $request | Add-Member -NotePropertyName workerPending -NotePropertyValue $true
        }
        $request | ConvertTo-Json -Depth 12
    }
    'list' {
        ConvertTo-Json -InputObject @(Get-RecentRequests) -Depth 5
    }
    'view' {
        $compatible = (& $cli compatible-tabs -ExpectedSpace $Space @cliOptions) | ConvertFrom-Json -NoEnumerate
        @{ compatible = $compatible; jobs = @(Get-RecentRequests) } | ConvertTo-Json -Depth 5
    }
    'recover' {
        if (-not $Space) { throw 'Recovery requires a current local Space.' }
        foreach ($request in (Read-SpaceRequests)) {
            if ($request.delivery.state -ne 'completed') { Start-RequestWorker $request.id }
        }
    }
    'worker' {
        if ($RequestId -eq [guid]::Empty) { throw 'The worker requires a request ID.' }
        $path = Join-Path $config.stateDirectory ($RequestId.ToString() + '.json')
        try {
            $lease = [IO.File]::Open("$path.worker.lock", [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::Write, [IO.FileShare]::None)
        } catch [IO.IOException] {
            return
        }
        try {
            do {
                $current = Read-CommunicationRequest $path
                if ($current.binding.endpoint -cne $endpoint -or $current.delivery.state -eq 'completed') { break }
                try {
                    $response = & $cli resume -RequestId $RequestId -WaitSeconds 12 @cliOptions |
                        Out-String | ConvertFrom-Json
                    if ($response.state -eq 'completed') { break }
                } catch {
                    # The saved intent is authoritative across socket or process failures.
                }
                Start-Sleep -Seconds 5
            } while ($true)
        } finally {
            $lease.Dispose()
        }
    }
}
