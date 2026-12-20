param(
    [Parameter(Mandatory)][string]$EndpointFile,
    [Parameter(Mandatory)][string]$Space,
    [Parameter(Mandatory)][string]$TerminalA,
    [Parameter(Mandatory)][string]$TerminalB,
    [switch]$Inspect,
    [ValidatePattern('^[0-9a-f]{8}$')][string]$AuditRun,
    [ValidateSet('ReconnectAndTimeout','TimeoutAndReconnect','Restart','BeforeReceipt','AcceptedReceiptLost')][string]$Recovery,
    [ValidatePattern('^[0-9a-f]{8}$')][string]$ReconcileRecoveryRun,
    [Alias('FinishRestartRun')][ValidatePattern('^[0-9a-f]{8}$')][string]$FinishRecoveryRun
)

$ErrorActionPreference = 'Stop'
$ids = @('01a28f0c-8cf0-7933-98dd-769221ed3b98', '01a28f10-a3b8-70e2-8ef4-90b4815d39b0')
$folder = Join-Path ([IO.Path]::GetTempPath()) 'herdr-communicate-real-poc'
$app = Join-Path $env:LOCALAPPDATA 'Programs/herdr-app/herdr-app.exe'
$hc = Join-Path $env:LOCALAPPDATA 'Programs/herdr-core/herdr-core.exe'
$run = if ($FinishRecoveryRun) { $FinishRecoveryRun } else { [guid]::NewGuid().ToString('N').Substring(0, 8) }
$settings = Get-Content -Raw -LiteralPath $EndpointFile | ConvertFrom-Json
$uri = [uri]$settings.Endpoint
if ($uri.Scheme -ne 'ws' -or $uri.Host -ne '127.0.0.1') { throw 'The probe requires the dedicated localhost server.' }

$ws = $null
$script:rpcId = 0
$journal = Join-Path (Split-Path -Parent $EndpointFile) "recovery-$run.jsonl"

function Save-Evidence([string]$Event,$Data) {
    $line = @{event=$Event;at=[DateTimeOffset]::UtcNow.ToString('o');data=$Data} | ConvertTo-Json -Compress -Depth 10
    $stream = [IO.FileStream]::new($journal,[IO.FileMode]::Append,[IO.FileAccess]::Write,[IO.FileShare]::Read)
    try {
        $bytes = [Text.Encoding]::UTF8.GetBytes($line + "`n")
        $stream.Write($bytes,0,$bytes.Length)
        $stream.Flush($true)
    } finally { $stream.Dispose() }
}

function Write-Rpc($Value) {
    $bytes = [Text.Encoding]::UTF8.GetBytes(($Value | ConvertTo-Json -Depth 12 -Compress))
    $cancel = [Threading.CancellationTokenSource]::new(5000)
    try {
        $ws.SendAsync([ArraySegment[byte]]::new($bytes), [Net.WebSockets.WebSocketMessageType]::Text, $true, $cancel.Token).GetAwaiter().GetResult() | Out-Null
    } finally { $cancel.Dispose() }
}

function Read-RpcReply([int]$Id) {
    $cancel = [Threading.CancellationTokenSource]::new(10000)
    $buffer = [byte[]]::new(32768)
    try {
        do {
            $message = [IO.MemoryStream]::new()
            try {
                do {
                    $part = $ws.ReceiveAsync([ArraySegment[byte]]::new($buffer),$cancel.Token).GetAwaiter().GetResult()
                    if ($part.MessageType -ne [Net.WebSockets.WebSocketMessageType]::Text) { throw 'Unexpected WebSocket frame.' }
                    $message.Write($buffer,0,$part.Count)
                    if ($message.Length -gt 4000000) { throw 'Unexpectedly large POC reply.' }
                } until ($part.EndOfMessage)
                $reply = [Text.Encoding]::UTF8.GetString($message.ToArray()) | ConvertFrom-Json -Depth 30
            } finally { $message.Dispose() }
        } until ($reply.id -eq $Id -and ($reply.PSObject.Properties['result'] -or $reply.error))
        return $reply
    } finally { $cancel.Dispose() }
}

function Invoke-Rpc([string]$Method, $Params) {
    $id = ++$script:rpcId
    Write-Rpc @{id=$id;method=$Method;params=$Params}
    $reply = Read-RpcReply $id
    if ($reply.error) { throw "$Method failed: $($reply.error.message)" }
    return $reply.result
}

function Connect-Probe {
    if ($script:ws) { $script:ws.Dispose() }
    $script:ws = [Net.WebSockets.ClientWebSocket]::new()
    $ws.Options.SetRequestHeader('Authorization', 'Bearer ' + (Get-Content -Raw -LiteralPath $settings.TokenFile))
    $cancel = [Threading.CancellationTokenSource]::new(5000)
    try { $ws.ConnectAsync($uri,$cancel.Token).GetAwaiter().GetResult() | Out-Null } finally { $cancel.Dispose() }
    $null = Invoke-Rpc 'initialize' @{clientInfo=@{name='herdr_communicate_poc';version='0.1.0'};capabilities=@{experimentalApi=$true}}
    Write-Rpc @{method='initialized'}
    $config = (Invoke-Rpc 'config/read' @{includeLayers=$false;cwd=$folder}).config
    if ($config.sandbox_mode -ne 'read-only') { throw 'The App Server did not report read-only sandbox settings.' }
}

function Read-Thread([string]$Thread,[switch]$AllowUnloaded) {
    $value = (Invoke-Rpc 'thread/read' @{threadId=$Thread;includeTurns=$true}).thread
    $statuses = if ($AllowUnloaded) { @('active','idle','notLoaded') } else { @('active','idle') }
    if ($value.id -ne $Thread -or $value.cwd -ne $folder -or $value.status.type -notin $statuses) {
        throw 'The API did not return the loaded dedicated test thread.'
    }
    return $value
}

function Queue-Prompt([string]$Thread,[string]$Text) {
    $client = [guid]::NewGuid().ToString()
    if ($Recovery -or $FinishRecoveryRun) { Save-Evidence 'submit-intent' @{thread=$Thread;client=$client;text=$Text} }
    $item = (Invoke-Rpc 'thread/queue/add' @{
        threadId=$Thread
        clientUserMessageId=$client
        input=@(@{type='text';text=$Text;text_elements=@()})
    }).queuedSubmission
    if (-not $item.id -or $item.clientUserMessageId -ne $client) { throw 'Queue receipt did not match the request.' }
    $ticket = @{id=$item.id;client=$client;text=$Text;thread=$Thread}
    if ($Recovery -or $FinishRecoveryRun) { Save-Evidence 'accepted' $ticket }
    return $ticket
}

function Send-WithoutReadingReceipt([string]$Thread,[string]$Text,[switch]$InterceptAcceptedReceipt) {
    $ticket = @{thread=$Thread;client=[guid]::NewGuid().ToString();text=$Text}
    $observer = $null
    $sender = $ws
    if ($InterceptAcceptedReceipt) {
        $script:ws = $null
        try {
            Connect-Probe
            $observer = $ws
        } finally { $script:ws = $sender }
    }
    $id = ++$script:rpcId
    Save-Evidence 'submit-intent' $ticket
    $written = $false
    try {
        Write-Rpc @{id=$id;method='thread/queue/add';params=@{
            threadId=$Thread
            clientUserMessageId=$ticket.client
            input=@(@{type='text';text=$Text;text_elements=@()})
        }}
        $written = $true
        if ($InterceptAcceptedReceipt) {
            # The fault injector consumes the frame before the submitting client can see it.
            # Its queue ID is evidence only and is never returned in the client's ticket.
            $response = Read-RpcReply $id
            $entry = $response.result.queuedSubmission
            if ($response.error -or -not $entry.id -or $entry.clientUserMessageId -ne $ticket.client) {
                throw 'The fault injector did not intercept a successful receipt for the original client ID.'
            }
            Save-Evidence 'accepted-receipt-suppressed' @{ticket=$ticket;serverQueueId=$entry.id;rpcId=$id}
            $script:ws = $observer
            $witness = Get-RecoveryState $ticket
            if ($witness.state -ne 'queued' -or $witness.userItems -ne 0 -or $witness.observedQueueId -ne $entry.id) {
                throw 'The independent observer could not confirm the original request was pending before disconnect.'
            }
            Save-Evidence 'observer-confirmed-before-disconnect' @{ticket=$ticket;state=$witness.state;observedQueueId=$witness.observedQueueId}
        }
    } finally {
        $script:ws = $sender
        if ($observer) { $observer.Dispose() }
        $sender.Abort()
        Save-Evidence 'disconnected-before-receipt' @{
            ticket=$ticket;rpcId=$id;writeCompleted=$written;receivedFramesAfterWrite=0
            acceptanceIntercepted=[bool]$InterceptAcceptedReceipt
        }
    }
    return $ticket
}

function Find-Turn($Thread,$Ticket) {
    $matches = @($Thread.turns | Where-Object {
        @($_.items | Where-Object {
            $_.type -eq 'userMessage' -and
            ($_.clientId -eq $Ticket.client -or -not $_.clientId) -and
            (($_.content | Where-Object type -eq 'text').text -join '') -ceq $Ticket.text
        }).Count -eq 1
    })
    if ($matches.Count -gt 1) { throw 'A native submission appeared in multiple turns.' }
    return $matches | Select-Object -First 1
}

function Wait-Until([scriptblock]$Probe,[string]$Label) {
    $limit = (Get-Date).AddSeconds(45)
    do {
        $value = & $Probe
        if ($value) { return $value }
        Start-Sleep -Milliseconds 150
    } while ((Get-Date) -lt $limit)
    throw [TimeoutException]::new("Timed out waiting for $Label.")
}

function Wait-Answer($Ticket) {
    $turn = Wait-Until {
        $found = Find-Turn (Read-Thread $Ticket.thread) $Ticket
        if ($found.status -in @('failed','interrupted')) { throw 'The matched native turn did not complete.' }
        if ($found.status -eq 'completed') { $found }
    } 'matching completed native turn'
    $final = @($turn.items | Where-Object { $_.type -eq 'agentMessage' -and $_.phase -eq 'final_answer' })
    if ($final.Count -ne 1 -or -not $final[0].text) { throw 'The completed turn does not have exactly one final answer.' }
    return @{queueId=$Ticket.id;threadId=$Ticket.thread;turnId=$turn.id;answer=$final[0].text}
}

function Read-Composer([string]$Terminal) {
    $record = & $hc get $Terminal | ConvertFrom-Json
    $expected = if ($Terminal -eq $TerminalA) { $ids[0] } else { $ids[1] }
    if ($record.labels.'herdr.space' -ne $Space -or $record.cwd -ne $folder -or $record.status.app -ne 'codex' -or
        ($record.argv -join ' ') -notlike "*resume-poc.ps1*$expected*") {
        throw 'Terminal is outside the dedicated test Space.'
    }
    $rows = @(& $hc read $Terminal)
    $row = @($rows | Where-Object { $_ -match '^\s*›' })[-1]
    if (-not $row) { throw 'Missing visible test composer.' }
    return ($row -replace '^\s*›\s*','').Trim()
}

function Set-TestDraft([string]$Terminal,[string]$Letter) {
    if ((Read-Composer $Terminal) -cne 'Ask Codex to do anything') { throw 'Test composer already has content.' }
    & $app do pane.focus (@{terminal=$Terminal} | ConvertTo-Json -Compress) | Out-Null
    & $app do terminal.send_key (@{terminal=$Terminal;keys=$Letter} | ConvertTo-Json -Compress) | Out-Null
    if ((Read-Composer $Terminal) -cne $Letter) { throw 'Could not verify the synthetic draft.' }
}

function Confirm-Drafts {
    if ((Read-Composer $TerminalA) -cne 'z' -or (Read-Composer $TerminalB) -cne 'q') {
        throw 'One of the synthetic drafts changed.'
    }
}

function Confirm-DraftsUnsubmitted {
    Confirm-Drafts
    foreach ($letter in @(@{id=$ids[0];text='z'},@{id=$ids[1];text='q'})) {
        $messages = (Read-Thread $letter.id).turns.items | Where-Object type -eq 'userMessage'
        if (@($messages | Where-Object { ($_.content.text -join '') -ceq $letter.text }).Count -gt 0) {
            throw 'A synthetic draft appears in native user history.'
        }
    }
}

function Queue-BehindBusy([string]$Thread,[string]$Message,[string]$Label) {
    $busy = Queue-Prompt $Thread "[POC $run $Label busy baseline] Write the numbers from 1 to 160 as one numbered number per line, then write BASELINE_COMPLETE on its own line. Do not use tools or files."
    $started = Wait-Until {
        $current = Find-Turn (Read-Thread $Thread) $busy
        if ($current.status -eq 'inProgress') { $current }
        if ($current.status -in @('completed','failed','interrupted')) { throw 'Busy baseline finished before the queue could be sampled.' }
    } 'running baseline'
    $ticket = Queue-Prompt $Thread $Message
    $pending = @((Invoke-Rpc 'thread/queue/list' @{threadId=$Thread}).data)
    $during = Read-Thread $Thread
    if ($ticket.id -notin $pending.id -or (Find-Turn $during $busy).status -ne 'inProgress' -or (Find-Turn $during $ticket)) {
        throw 'Could not prove the follow-up remained queued behind a running baseline.'
    }
    Confirm-Drafts
    Write-Host "$Label follow-up $($ticket.id) is pending while baseline $($started.id) is running."
    $baseline = Wait-Answer $busy
    if ($baseline.turnId -ne $started.id -or $baseline.answer -notmatch 'BASELINE_COMPLETE') {
        throw 'The baseline did not finish in its original turn.'
    }
    $answer = Wait-Answer $ticket
    if ($answer.turnId -eq $baseline.turnId) { throw 'The queued follow-up was merged into the busy turn.' }
    $after = Read-Thread $Thread
    if ([array]::IndexOf([object[]]$after.turns.id,$baseline.turnId) -ge [array]::IndexOf([object[]]$after.turns.id,$answer.turnId)) {
        throw 'Unexpected order of the baseline and its queued follow-up.'
    }
    $answer.baselineTurn = $baseline.turnId
    $answer.pendingWhileBaselineActive = $true
    return $answer
}

function Get-RecoveryState($Ticket) {
    $queued = @((Invoke-Rpc 'thread/queue/list' @{threadId=$Ticket.thread}).data | Where-Object { ($Ticket.id -and $_.id -eq $Ticket.id) -or $_.clientUserMessageId -eq $Ticket.client })
    $thread = Read-Thread $Ticket.thread -AllowUnloaded
    $allItems = @($thread.turns.items | Where-Object { $_.type -eq 'userMessage' -and ($_.clientId -eq $Ticket.client -or (($_.content | Where-Object type -eq 'text').text -join '') -ceq $Ticket.text) })
    if ($queued.Count -gt 1 -or $allItems.Count -gt 1) { throw 'Duplicate queue entry or accepted user item.' }
    if ($queued.Count -eq 1 -and (($Ticket.id -and $queued[0].id -ne $Ticket.id) -or
        $queued[0].clientUserMessageId -ne $Ticket.client -or
        (($queued[0].input | Where-Object type -eq 'text').text -join '') -cne $Ticket.text)) {
        throw 'Queue receipt identifiers changed.'
    }
    $turn = Find-Turn $thread $Ticket
    if ($turn -and ($allItems.Count -ne 1 -or $allItems[0].clientId -ne $Ticket.client)) {
        throw 'Native history did not preserve the exact original client ID.'
    }
    $state = if ($turn) { $turn.status } elseif ($queued.Count -eq 1) { 'queued' } else { 'unlocated' }
    return @{state=$state;turn=$turn;thread=$thread.status.type;queued=$queued.Count;userItems=$allItems.Count;observedQueueId=$queued[0].id}
}

function Wait-Recovered($Ticket,[switch]$AllowUnconfirmed) {
    try {
        $state = Wait-Until {
            $current = Get-RecoveryState $Ticket
            if ($current.state -eq 'completed') { return $current }
        } 'the original request to reconcile'
    } catch [TimeoutException] {
        if (-not $AllowUnconfirmed) { throw }
        $state = Get-RecoveryState $Ticket
    }
    $final = @($state.turn.items | Where-Object { $_.type -eq 'agentMessage' -and $_.phase -eq 'final_answer' })
    if ($state.state -eq 'completed' -and ($final.Count -ne 1 -or -not $final[0].text)) { throw 'Recovery lacks an exact final answer.' }
    $result = @{ticket=$Ticket;state=$state.state;turn=$state.turn.id;answer=($final.text -join '');userItems=$state.userItems;queued=$state.queued}
    Save-Evidence 'reconciled' $result
    return $result
}

function New-Baseline([string]$Thread,[string]$Label) {
    return Queue-Prompt $Thread "[Recovery $run $Label baseline] List the integers from 1 to 240 with one integer per line, ending with POC_BASELINE_COMPLETE. No tools or files."
}

function Wait-Busy($Baseline) {
    $null = Wait-Until {
        $snapshot = Get-RecoveryState $Baseline
        if ($snapshot.state -eq 'inProgress') { $snapshot }
        if ($snapshot.state -eq 'completed') { throw 'Baseline finished before the fault injection.' }
    } 'synthetic baseline to run'
}

function Confirm-Pending($Ticket,$Baseline) {
    $state = Get-RecoveryState $Ticket
    $active = Get-RecoveryState $Baseline
    if ($state.state -ne 'queued' -or $state.userItems -ne 0 -or $active.state -ne 'inProgress') {
        throw 'Could not establish a pending accepted request behind the synthetic baseline.'
    }
    Save-Evidence 'observed-pending' @{ticket=$Ticket;baselineTurn=$active.turn.id}
}

function Send-RecoveryResult($Result,[string]$Recipient,[string]$Label,[string]$Expected) {
    if ($Result.state -ne 'completed' -or $Result.answer -notmatch $Expected) {
        throw 'Could not verify the answer to be delivered.'
    }
    $delivery = Queue-Prompt $Recipient "[Recovery $run $Label result | reference only] $($Result.answer) Acknowledge only with the duration. No tools or files."
    $receipt = Wait-Recovered $delivery
    if ($receipt.state -ne 'completed' -or $receipt.answer -notmatch $Expected -or $receipt.queued -ne 0) { throw 'Delivery was not reconciled exactly once.' }
    return $receipt
}

function Invoke-BeforeReceiptProbe {
    Confirm-DraftsUnsubmitted
    $flows = @(
        @{label='Ask'; thread=$ids[1]; recipient=$ids[0]; fact='43 minutes'; instruction="Give Harbor Cache's retention from your existing context in one sentence."}
        @{label='Share'; thread=$ids[0]; recipient=$ids[1]; fact='17 seconds'; instruction="Give Prism Scheduler's retry interval from your existing context in one sentence."}
    )
    $results = @(
        foreach ($flow in $flows) {
            $baseline = New-Baseline $flow.thread "$($flow.label)-before-receipt"
            Wait-Busy $baseline
            $ticket = Send-WithoutReadingReceipt $flow.thread "[Recovery $run $($flow.label) | A to B | reference only] $($flow.instruction) No tools or files." -InterceptAcceptedReceipt:($Recovery -eq 'AcceptedReceiptLost')
            Connect-Probe
            $seen = Get-RecoveryState $ticket
            Save-Evidence 'lookup-without-receipt' @{
                ticket=$ticket;state=$seen.state;observedQueueId=$seen.observedQueueId
                userItems=$seen.userItems;queued=$seen.queued
            }
            Write-Host "$($flow.label) reconnected without reading its receipt. Original client ID: $($seen.state)."
            $result = Wait-Recovered $ticket -AllowUnconfirmed
            $delivery = $null
            if ($result.state -eq 'completed') {
                $delivery = Send-RecoveryResult $result $flow.recipient $flow.label $flow.fact
            } else {
                Save-Evidence 'no-resubmission' @{ticket=$ticket;state=$result.state}
            }
            Confirm-DraftsUnsubmitted
            @{label=$flow.label;firstLookup=$seen.state;original=$result;delivery=$delivery}
        }
    )
    Save-Evidence 'drafts-verified' @{preserved=$true;submitted=$false}
    @{run=$run;mode=$Recovery;journal=$journal;results=$results;draftsPreserved=$true} | ConvertTo-Json -Depth 10
}

function Restart-TestServer {
    $owner = Get-Process -Id $settings.Pid
    $root = Split-Path -Parent $EndpointFile
    if ($owner.Path -ne $settings.Image -or (Split-Path -Leaf $root) -ne 'herdr-communicate-native-queue') {
        throw 'Refusing to stop an unidentified runtime.'
    }
    $command = (Get-CimInstance Win32_Process -Filter "ProcessId = $($owner.Id)").CommandLine
    if (-not $command -or -not $command.Contains('app-server') -or -not $command.Contains($settings.Endpoint) -or
        -not $command.Contains($settings.TokenFile)) { throw 'The target is not the private POC App Server.' }
    $old = $owner.Id
    Stop-Process -Id $old
    if (-not $owner.WaitForExit(5000)) { throw 'The private App Server did not stop.' }
    $replacement = Start-Process -FilePath $settings.Image -ArgumentList @(
        'app-server','-c','sandbox_mode=read-only','--listen',$settings.Endpoint,'--ws-auth','capability-token',
        '--ws-token-file',('"' + $settings.TokenFile + '"'),'--log-dir',('"' + (Join-Path $root 'logs') + '"')
    ) -PassThru -WindowStyle Hidden -RedirectStandardError (Join-Path $root "restart-$run.stderr") -RedirectStandardOutput (Join-Path $root "restart-$run.stdout")
    $settings.Pid = $replacement.Id
    $settings | ConvertTo-Json | Set-Content -LiteralPath $EndpointFile
    Save-Evidence 'server-replaced' @{before=$old;after=$replacement.Id}
    $null = Wait-Until {
        if ($replacement.HasExited) { throw 'The replacement App Server exited.' }
        try { Connect-Probe; $true } catch { $false }
    } 'replacement App Server connection'
}

function Invoke-RecoveryProbe {
    if ($Recovery -in @('BeforeReceipt','AcceptedReceiptLost')) { Invoke-BeforeReceiptProbe; return }
    Confirm-DraftsUnsubmitted
    $askText = "[Recovery $run Ask | A to B | reference only] Give Harbor Cache's retention from your existing context in one sentence. No tools or files."
    $shareText = "[Recovery $run Share | A to B | reference only] Give Prism Scheduler's retry interval from your existing context in one sentence. No tools or files."
    if ($Recovery -in @('ReconnectAndTimeout','TimeoutAndReconnect')) {
        $askFault = if ($Recovery -eq 'ReconnectAndTimeout') { 'disconnect' } else { 'timeout' }
        $shareFault = if ($askFault -eq 'disconnect') { 'timeout' } else { 'disconnect' }
        $flows = @(
            @{label='Ask'; fault=$askFault; thread=$ids[1]; recipient=$ids[0]; text=$askText; fact='43 minutes'}
            @{label='Share'; fault=$shareFault; thread=$ids[0]; recipient=$ids[1]; text=$shareText; fact='17 seconds'}
        )
        $results = @(
            foreach ($flow in $flows) {
                $baseline = New-Baseline $flow.thread $flow.fault
                Wait-Busy $baseline
                $ticket = Queue-Prompt $flow.thread $flow.text
                Confirm-Pending $ticket $baseline
                if ($flow.fault -eq 'disconnect') {
                    $ws.Abort()
                    Save-Evidence 'client-disconnected' @{ticket=$ticket;serverPid=$settings.Pid}
                    Connect-Probe
                    $current = Get-RecoveryState $ticket
                    Save-Evidence 'client-reconnected' @{ticket=$ticket;state=$current.state;serverPid=$settings.Pid}
                } else {
                    $stopwatch = [Diagnostics.Stopwatch]::StartNew()
                    do {
                        $current = Get-RecoveryState $ticket
                        if ($current.state -ne 'queued') { throw 'The request was no longer pending during the short timeout test.' }
                        Start-Sleep -Milliseconds 100
                    } while ($stopwatch.ElapsedMilliseconds -lt 250)
                    Save-Evidence 'observation-timed-out' @{ticket=$ticket;state='queued';waitMs=$stopwatch.ElapsedMilliseconds}
                }
                $original = Wait-Recovered $ticket
                $delivery = Send-RecoveryResult $original $flow.recipient $flow.label $flow.fact
                Confirm-DraftsUnsubmitted
                Write-Host "$($flow.label) recovered after $($flow.fault) and reached the other session."
                @{label=$flow.label;fault=$flow.fault;original=$original;delivery=$delivery}
            }
        )
        Confirm-DraftsUnsubmitted
        Save-Evidence 'drafts-verified' @{preserved=$true;submitted=$false}
        @{run=$run;mode=$Recovery;journal=$journal;results=$results;draftsPreserved=$true} | ConvertTo-Json -Depth 10
        return
    }

    $baseA = New-Baseline $ids[0] 'restart-A'
    $baseB = New-Baseline $ids[1] 'restart-B'
    Wait-Busy $baseA
    Wait-Busy $baseB
    $share = Queue-Prompt $ids[0] $shareText
    $ask = Queue-Prompt $ids[1] $askText
    Confirm-Pending $share $baseA
    Confirm-Pending $ask $baseB
    Confirm-DraftsUnsubmitted
    Restart-TestServer

    foreach ($ticket in @($ask,$share)) {
        $seen = Get-RecoveryState $ticket
        Save-Evidence 'after-restart-before-resume' @{ticket=$ticket;state=$seen.state;thread=$seen.thread;userItems=$seen.userItems;queued=$seen.queued}
    }
    foreach ($id in $ids) {
        $resumed = Invoke-Rpc 'thread/resume' @{threadId=$id;excludeTurns=$true;cwd=$folder;sandbox='read-only'}
        if ($resumed.thread.id -ne $id -or $resumed.sandbox.type -ne 'readOnly') { throw 'Could not restore the same read-only session.' }
    }
    $findings = @(
        foreach ($ticket in @($ask,$share)) {
            $seen = Get-RecoveryState $ticket
            Save-Evidence 'after-resume' @{ticket=$ticket;state=$seen.state;thread=$seen.thread;userItems=$seen.userItems;queued=$seen.queued}
            if ($seen.state -eq 'queued' -and $seen.thread -eq 'idle') {
                # Start the existing queued submission by its receipt. Do not enqueue a replacement.
                try {
                    $started = Invoke-Rpc 'thread/queue/start' @{threadId=$ticket.thread;queuedSubmissionId=$ticket.id}
                    Save-Evidence 'started-existing-entry' @{ticket=$ticket;turn=$started.turn.id}
                } catch {
                    $again = Get-RecoveryState $ticket
                    if ($again.state -notin @('inProgress','completed')) { throw }
                }
            }
            # Resume can claim an item before thread/read exposes its user message.
            # Keep the original receipt and observe this gap without another write.
            Wait-Recovered $ticket
        }
    )
    $deliveries = @(
        if ($findings[0].state -eq 'completed') { Send-RecoveryResult $findings[0] $ids[0] 'Ask' '43 minutes' }
        if ($findings[1].state -eq 'completed') { Send-RecoveryResult $findings[1] $ids[1] 'Share' '17 seconds' }
    )
    $submitted = $false
    foreach ($letter in @(@{id=$ids[0];text='z'},@{id=$ids[1];text='q'})) {
        $userItems = (Read-Thread $letter.id).turns.items | Where-Object type -eq 'userMessage'
        if ($letter.text -cin @($userItems | ForEach-Object { $_.content.text -join '' })) { $submitted = $true }
    }
    $draftsVisible = $true
    try { Confirm-Drafts } catch { $draftsVisible = $false }
    Save-Evidence 'drafts-verified' @{preserved=$draftsVisible;submitted=$submitted}
    @{run=$run;mode=$Recovery;journal=$journal;originals=$findings;deliveries=$deliveries;draftsVisible=$draftsVisible;draftsSubmitted=$submitted} | ConvertTo-Json -Depth 10
}

function Read-RecoveryAudit([string]$Id) {
    $file = Join-Path (Split-Path -Parent $EndpointFile) "recovery-$Id.jsonl"
    $entries = @(Get-Content -LiteralPath $file | ForEach-Object { $_ | ConvertFrom-Json -Depth 30 })
    $lostReceipts = @($entries | Where-Object event -eq 'disconnected-before-receipt')
    foreach ($fault in $lostReceipts) {
        $client = $fault.data.ticket.client
        $intents = @($entries | Where-Object { $_.event -eq 'submit-intent' -and $_.data.client -eq $client })
        $faults = @($lostReceipts | Where-Object { $_.data.ticket.client -eq $client })
        $receipts = @($entries | Where-Object { $_.event -eq 'accepted' -and $_.data.client -eq $client })
        if ($intents.Count -ne 1 -or $faults.Count -ne 1 -or $receipts.Count -ne 0 -or
            -not $fault.data.writeCompleted -or $fault.data.receivedFramesAfterWrite -ne 0) {
            throw 'The journal does not establish a single write and zero receipt reads.'
        }
        if ($fault.data.acceptanceIntercepted) {
            $suppressed = @($entries | Where-Object { $_.event -eq 'accepted-receipt-suppressed' -and $_.data.ticket.client -eq $client })
            $witness = @($entries | Where-Object { $_.event -eq 'observer-confirmed-before-disconnect' -and $_.data.ticket.client -eq $client })
            if ($suppressed.Count -ne 1 -or $witness.Count -ne 1 -or $witness[0].data.observedQueueId -ne $suppressed[0].data.serverQueueId -or
                $suppressed[0].data.rpcId -ne $fault.data.rpcId -or $witness[0].data.state -ne 'queued') {
                throw 'The dropped receipt lacks independent evidence of server acceptance.'
            }
        }
    }
    $results = @(
        $tickets = @($entries | Where-Object event -eq accepted | ForEach-Object data)
        $tickets += @($lostReceipts | ForEach-Object { $_.data.ticket })
        foreach ($ticket in $tickets) {
            if ($ticket.thread -notin $ids -or -not $ticket.text.StartsWith("[Recovery $Id ")) {
                throw 'Unexpected ticket in the POC journal.'
            }
            $state = Get-RecoveryState $ticket
            $final = @($state.turn.items | Where-Object { $_.type -eq 'agentMessage' -and $_.phase -eq 'final_answer' })
            if ($state.state -eq 'completed' -and ($final.Count -ne 1 -or -not $final[0].text)) {
                throw 'The original completed turn did not have a unique final answer.'
            }
            @{
                label=($ticket.text -split '\]',2)[0] + ']';receiptRead=[bool]$ticket.id;queueId=$ticket.id;clientId=$ticket.client
                threadId=$ticket.thread;turnId=$state.turn.id;state=$state.state
                queued=$state.queued;userItems=$state.userItems
                answer=if ($ticket.text -match 'baseline\]' -and $final[0].text -match 'POC_BASELINE_COMPLETE') {'POC_BASELINE_COMPLETE'} else {$final.text -join ''}
            }
        }
    )
    $drafts = @(
        foreach ($item in @(@{thread=$ids[0];terminal=$TerminalA;letter='z'},@{thread=$ids[1];terminal=$TerminalB;letter='q'})) {
            $history = (Read-Thread $item.thread -AllowUnloaded).turns.items | Where-Object type -eq 'userMessage'
            $visible = $false
            try { $visible = (Read-Composer $item.terminal) -ceq $item.letter } catch { }
            @{terminal=$item.terminal;visible=$visible;submitted=($item.letter -cin @($history | ForEach-Object { $_.content.text -join '' }))}
        }
    )
    @{run=$Id;tickets=$results;drafts=$drafts} | ConvertTo-Json -Depth 8
}

function Complete-RecoveryDelivery {
    $lock = [IO.File]::Open($journal + '.lock',[IO.FileMode]::OpenOrCreate,[IO.FileAccess]::Write,[IO.FileShare]::None)
    try {
        $entries = @(Get-Content -LiteralPath $journal | ForEach-Object { $_ | ConvertFrom-Json })
        if (@($entries | Where-Object event -in @('server-replaced','client-reconnected','observation-timed-out')).Count -eq 0) {
            throw 'The journal must identify a tested recovery scenario.'
        }
        Confirm-DraftsUnsubmitted
        $deliveries = @(
            foreach ($flow in @(@{label='Ask';source=$ids[1];recipient=$ids[0];answer='43 minutes'},@{label='Share';source=$ids[0];recipient=$ids[1];answer='17 seconds'})) {
                $source = @($entries | Where-Object {
                    $_.event -eq 'accepted' -and $_.data.thread -eq $flow.source -and
                    $_.data.text.StartsWith("[Recovery $run $($flow.label) |")
                })
                if ($source.Count -ne 1) { throw 'The original acknowledged request is ambiguous.' }
                $original = Wait-Recovered $source[0].data
                $previous = @($entries | Where-Object {
                    $_.event -in @('accepted','submit-intent') -and $_.data.thread -eq $flow.recipient -and
                    $_.data.text.StartsWith("[Recovery $run $($flow.label) result |")
                })
                if ($previous.Count -eq 0) {
                    $delivery = Send-RecoveryResult $original $flow.recipient $flow.label $flow.answer
                } else {
                    $receipts = @($previous | Where-Object event -eq 'accepted')
                    if ($receipts.Count -ne 1 -or $previous.Count -ne 2) {
                        throw 'Delivery outcome is uncertain. No replacement was submitted.'
                    }
                    $delivery = Wait-Recovered $receipts[0].data
                }
                @{original=$original;delivery=$delivery}
            }
        )
        Confirm-DraftsUnsubmitted
        Save-Evidence 'drafts-verified-after-delivery' @{preserved=$true;submitted=$false}
        @{run=$run;deliveries=$deliveries;draftsPreserved=$true} | ConvertTo-Json -Depth 10
    } finally { $lock.Dispose() }
}

try {
    Connect-Probe
    if ($ReconcileRecoveryRun) { Read-RecoveryAudit $ReconcileRecoveryRun; return }
    if ($FinishRecoveryRun) { Complete-RecoveryDelivery; return }
    foreach ($id in $ids) {
        $thread = Read-Thread $id
        if (-not $Inspect -and $thread.status.type -ne 'idle') { throw 'The native POC requires two initially idle threads.' }
        Write-Host "Loaded original thread $id with $($thread.turns.Count) recorded turns."
        if ($Inspect) {
            foreach ($turn in ($thread.turns | Select-Object -Last 5)) {
                $inputText = ($turn.items | Where-Object type -eq 'userMessage').content.text -join ' '
                if ($inputText -match '^\[(POC|Communicate)') {
                    $header = ($inputText -split '\]',2)[0] + ']'
                    Write-Host "$($turn.id) $($turn.status) $header"
                }
            }
            foreach ($pending in (Invoke-Rpc 'thread/queue/list' @{threadId=$id}).data) {
                $header = (($pending.input.text -join ' ') -split '\]',2)[0] + ']'
                Write-Host "$($pending.id) pending $header"
            }
        }
    }
    if ($Inspect) { return }
    if ($Recovery) { Invoke-RecoveryProbe; return }
    if ($AuditRun) {
        Confirm-DraftsUnsubmitted
        $records = @(
            foreach ($id in $ids) {
                foreach ($turn in (Read-Thread $id).turns) {
                    $userItems = @($turn.items | Where-Object type -eq 'userMessage')
                    foreach ($item in $userItems) {
                        $inputText = ($item.content | Where-Object type -eq 'text').text -join ''
                        if ($inputText -notmatch ('^\[(POC|Communicate) .*' + $AuditRun + '[- ]')) { continue }
                        $final = @($turn.items | Where-Object { $_.type -eq 'agentMessage' -and $_.phase -eq 'final_answer' })
                        if ($turn.status -ne 'completed' -or $userItems.Count -ne 1 -or $final.Count -ne 1 -or -not $final[0].text) {
                            throw "Native history could not establish an exact final answer for $($turn.id)."
                        }
                        [pscustomobject]@{
                            thread=$id;turn=$turn.id;clientId=$item.clientId
                            request=$inputText;answer=$final[0].text
                            baselineFinished=($final[0].text -match 'BASELINE_COMPLETE')
                        }
                    }
                }
            }
        )
        if ($records.Count -ne 6) { throw 'Expected four communication turns and two completed baseline turns.' }
        $aTurns = @($records | Where-Object thread -eq $ids[0])
        $bTurns = @($records | Where-Object thread -eq $ids[1])
        if ($aTurns.Count -ne 3 -or $bTurns.Count -ne 3 -or
            $aTurns[0].request -notmatch 'Ask .* result' -or $aTurns[0].answer -notmatch '43 minutes' -or
            -not $aTurns[1].baselineFinished -or $aTurns[2].request -notmatch '^\[Communicate Share' -or
            $aTurns[2].answer -notmatch '17 seconds' -or -not $bTurns[0].baselineFinished -or
            $bTurns[1].request -notmatch '^\[Communicate Ask' -or $bTurns[1].answer -notmatch '43 minutes' -or
            $bTurns[2].request -notmatch 'Share .* result' -or $bTurns[2].answer -notmatch '17 seconds') {
            throw 'Ask or Share result is missing, out of order, or inconsistent with the seeded facts.'
        }
        Write-Host 'Both original drafts are visible and absent from native user history.'
        $records | Select-Object thread,turn,clientId,request,
            @{n='answer';e={if($_.baselineFinished){'BASELINE_COMPLETE'}else{$_.answer}}} | ConvertTo-Json -Depth 5
        return
    }

    Set-TestDraft $TerminalA 'z'
    Set-TestDraft $TerminalB 'q'
    Confirm-Drafts

    $ask = Queue-BehindBusy $ids[1] "[Communicate Ask $run-A | A to B | reference only] From our existing context, give Harbor Cache's retention in one sentence. Do not use tools or files." 'Ask'
    if ($ask.answer -notmatch '43 minutes') { throw 'Ask did not recover the seeded answer.' }
    $askReceived = Wait-Answer (Queue-Prompt $ids[0] "[Communicate Ask $run-A result | B to A | reference only] $($ask.answer) Acknowledge only with the retention duration. Do not use tools.")
    if ($askReceived.answer -notmatch '43 minutes') { throw 'Ask result did not reach A.' }
    Confirm-Drafts
    Write-Host 'Ask passed with both original drafts still visible.'

    $share = Queue-BehindBusy $ids[0] "[Communicate Share $run-S | A to B | reference only] From our existing context, summarize Prism Scheduler's retry timing in one sentence. Do not use tools or files." 'Share'
    if ($share.answer -notmatch '17 seconds') { throw 'Share did not recover the seeded fact.' }
    $shareReceived = Wait-Answer (Queue-Prompt $ids[1] "[Communicate Share $run-S result | A to B | reference only] $($share.answer) Acknowledge only with the retry interval. Do not use tools.")
    if ($shareReceived.answer -notmatch '17 seconds') { throw 'Share result did not reach B.' }
    Confirm-DraftsUnsubmitted
    @{run=$run;draftsPreservedAndAbsentFromHistory=$true;ask=@($ask,$askReceived);share=@($share,$shareReceived)} | ConvertTo-Json -Depth 8
} finally {
    if ($ws) { $ws.Dispose() }
}
