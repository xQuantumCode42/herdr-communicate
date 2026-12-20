#Requires -Version 7.2
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot '../src/Workflow.psm1')

function Assert-That([bool]$Condition, [string]$Message) {
    if (-not $Condition) { throw $Message }
}

$directory = Join-Path ([IO.Path]::GetTempPath()) ('herdr-communicate-tests-' + [guid]::NewGuid().ToString('N'))
$null = [IO.Directory]::CreateDirectory($directory)
$binding = @{
    space = 'test-space'
    source = @{ address = 't1'; thread = 'source-thread' }
    target = @{ address = 't2'; thread = 'target-thread' }
}

foreach ($kind in 'ask', 'share') {
    $request = New-CommunicationRequest $kind 'Find the seed fact.' $binding
    $path = Join-Path $directory ($request.id + '.json')
    Save-CommunicationRequest $path $request
    $fixture = @{ sent = [Collections.Generic.List[string]]::new(); observed = @{} }
    $submit = {
        param($Phase)
        $disk = Read-CommunicationRequest $path
        $intent = @($disk.generation, $disk.delivery) | Where-Object clientId -eq $Phase.clientId
        if ($intent.payload -cne $Phase.payload -or $intent.state -ne 'unconfirmed') {
            throw 'Send intent was not persisted before submission.'
        }
        $fixture.sent.Add($Phase.clientId)
        throw 'Simulated connection loss before receipt.'
    }.GetNewClosure()
    $observe = {
        param($Phase)
        if ($fixture.observed.Contains($Phase.clientId)) { return $fixture.observed[$Phase.clientId] }
        return @{ state = 'unconfirmed' }
    }.GetNewClosure()
    $step = @{ Path = $path; ValidateBinding = { }; Submit = $submit; Observe = $observe }

    Invoke-CommunicationStep @step -Request $request
    $request = Read-CommunicationRequest $path
    $origin = $request.generation.clientId
    $expected = if ($kind -eq 'ask') { 'target-thread' } else { 'source-thread' }
    Assert-That ($request.generation.thread -eq $expected) "$kind generated in the wrong thread."
    Assert-That ($fixture.sent.Count -eq 1 -and $request.generation.state -eq 'unconfirmed') 'Missing receipt was not recorded.'

    $before = (Get-FileHash -LiteralPath $path).Hash
    $view = Get-CommunicationStatus $request -Observe $observe
    Assert-That ($view.generation.observed.state -eq 'unconfirmed') 'Status did not report the observed state.'
    Invoke-CommunicationStep @step -Request (Read-CommunicationRequest $path)
    Assert-That ($fixture.sent.Count -eq 1 -and (Get-FileHash -LiteralPath $path).Hash -eq $before) 'Unlocated phase was retried or changed.'

    $fixture.observed[$origin] = @{ state = 'queued'; queueId = 'recovered-queue' }
    Invoke-CommunicationStep @step -Request (Read-CommunicationRequest $path)
    $request = Read-CommunicationRequest $path
    Assert-That ($request.generation.clientId -eq $origin -and $request.generation.queueId -eq 'recovered-queue') 'Original identity was not recovered.'
    Assert-That ($null -eq $request.delivery -and $fixture.sent.Count -eq 1) 'Delivery started before the generation completed.'

    $fixture.observed[$origin] = @{ state = 'completed'; turnId = 'generation-turn'; answer = 'Seed fact: 43 minutes.' }
    $blocked = $step.Clone()
    $blocked.ValidateBinding = { throw 'Simulated stale terminal binding.' }
    try {
        Invoke-CommunicationStep @blocked -Request $request
        throw 'Stale terminal binding was accepted.'
    } catch {
        if ($_.Exception.Message -ne 'Simulated stale terminal binding.') { throw }
    }
    $request = Read-CommunicationRequest $path
    Assert-That ((Get-CommunicationStatus $request).state -eq 'waiting_for_delivery') 'Missing delivery was reported as completed.'
    Assert-That ($null -eq $request.delivery -and $fixture.sent.Count -eq 1) 'A stale terminal received an intent.'
    Invoke-CommunicationStep @step -Request $request
    $request = Read-CommunicationRequest $path
    $delivery = $request.delivery.clientId
    $expected = if ($kind -eq 'ask') { 'source-thread' } else { 'target-thread' }
    Assert-That ($request.delivery.thread -eq $expected -and $delivery -ne $origin) "$kind was delivered to the wrong thread or reused an ID."
    Invoke-CommunicationStep @step -Request (Read-CommunicationRequest $path)
    Assert-That ($fixture.sent.Count -eq 2 -and $fixture.sent[1] -eq $delivery) 'Delivery without a receipt was submitted more than once.'

    $fixture.observed[$delivery] = @{ state = 'completed'; turnId = 'delivery-turn'; answer = 'Received.' }
    Invoke-CommunicationStep @step -Request (Read-CommunicationRequest $path)
    Invoke-CommunicationStep @step -Request (Read-CommunicationRequest $path)
    $request = Read-CommunicationRequest $path
    Assert-That ($fixture.sent.Count -eq 2 -and $request.delivery.state -eq 'completed') 'Completed request was resent.'
    Assert-That ($request.generation.answer -eq 'Seed fact: 43 minutes.' -and $request.delivery.answer -eq 'Received.') 'Final results were not persisted.'
}

'Ask and Share workflow recovery checks passed.'
