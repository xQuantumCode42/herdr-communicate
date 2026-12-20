function Open-CodexConnection {
    param([Parameter(Mandatory)]$Endpoint)

    $uri = [uri]$Endpoint.Endpoint
    if (-not $uri.IsAbsoluteUri -or $uri.Scheme -ne 'ws' -or $uri.Host -ne '127.0.0.1' -or
        $uri.UserInfo -or $uri.Query -or $uri.Fragment -or -not $Endpoint.TokenFile) {
        throw 'An authenticated loopback Codex App Server endpoint is required.'
    }
    $token = (Get-Content -Raw -LiteralPath $Endpoint.TokenFile -ErrorAction Stop).Trim()
    if (-not $token -or $token -match '\s') { throw 'Invalid endpoint token file.' }

    $socket = [Net.WebSockets.ClientWebSocket]::new()
    $connection = @{ socket = $socket; nextId = 0 }
    $deadline = [Threading.CancellationTokenSource]::new(5000)
    try {
        $socket.Options.SetRequestHeader('Authorization', 'Bearer ' + $token)
        try {
            $socket.ConnectAsync($uri, $deadline.Token).GetAwaiter().GetResult() | Out-Null
        } catch {
            throw [InvalidOperationException]::new(
                'Could not connect to the configured local Codex App Server. Check that it is running and reopen Communicate.',
                $_.Exception
            )
        }
        $null = Invoke-CodexRpc $connection 'initialize' @{
            clientInfo = @{ name = 'herdr_communicate'; version = '0.1.0' }
            capabilities = @{ experimentalApi = $true }
        }
        Write-CodexFrame $socket @{ method = 'initialized' } $deadline.Token
        return $connection
    } catch {
        $socket.Dispose()
        throw
    } finally {
        $deadline.Dispose()
    }
}

function Write-CodexFrame($Socket, $Message, $Cancellation) {
    $body = [Text.Encoding]::UTF8.GetBytes(($Message | ConvertTo-Json -Depth 20 -Compress))
    $Socket.SendAsync(
        [ArraySegment[byte]]::new($body), [Net.WebSockets.WebSocketMessageType]::Text, $true, $Cancellation
    ).GetAwaiter().GetResult() | Out-Null
}

function Invoke-CodexRpc {
    param([Parameter(Mandatory)]$Connection, [Parameter(Mandatory)][string]$Method, [hashtable]$Parameters)

    $id = ++$Connection.nextId
    $deadline = [Threading.CancellationTokenSource]::new(10000)
    $buffer = [byte[]]::new(32768)
    try {
        Write-CodexFrame $Connection.socket @{ id = $id; method = $Method; params = $Parameters } $deadline.Token
        do {
            $message = [IO.MemoryStream]::new()
            try {
                do {
                    $frame = $Connection.socket.ReceiveAsync(
                        [ArraySegment[byte]]::new($buffer), $deadline.Token
                    ).GetAwaiter().GetResult()
                    if ($frame.MessageType -ne [Net.WebSockets.WebSocketMessageType]::Text) {
                        throw 'The Codex connection closed before returning a response.'
                    }
                    $message.Write($buffer, 0, $frame.Count)
                    if ($message.Length -gt 8388608) { throw 'Codex response exceeds the reader limit.' }
                } until ($frame.EndOfMessage)
                $reply = [Text.Encoding]::UTF8.GetString($message.ToArray()) | ConvertFrom-Json -AsHashtable -Depth 60
            } finally {
                $message.Dispose()
            }
        } until ($reply.id -eq $id -and ($reply.Contains('result') -or $reply.Contains('error')))
        if ($reply.error) { throw "Codex RPC $Method failed with code $($reply.error.code)." }
        return $reply.result
    } finally {
        $deadline.Dispose()
    }
}

function Get-CodexPages($Connection, [string]$Method, [hashtable]$Parameters) {
    $cursors = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    do {
        $page = Invoke-CodexRpc $Connection $Method $Parameters
        if ($null -eq $page.data) { throw "Invalid page from $Method." }
        $page.data
        if ($page.nextCursor -and -not $cursors.Add($page.nextCursor)) { throw "Repeated cursor from $Method." }
        $Parameters.cursor = $page.nextCursor
    } while ($page.nextCursor)
}

function Submit-CodexPhase {
    param([Parameter(Mandatory)]$Connection, [Parameter(Mandatory)]$Phase)

    $receipt = (Invoke-CodexRpc $Connection 'thread/queue/add' @{
        threadId = $Phase.thread
        clientUserMessageId = $Phase.clientId
        input = @(@{ type = 'text'; text = $Phase.payload; text_elements = @() })
    }).queuedSubmission
    if (-not $receipt.id -or $receipt.clientUserMessageId -cne $Phase.clientId -or
        (Join-CodexText $receipt.input) -cne $Phase.payload) {
        throw 'The returned queue receipt did not match the original send intent.'
    }
    return $receipt.id
}

function Join-CodexText($Items) {
    return ($Items | Where-Object type -eq 'text' | ForEach-Object text) -join ''
}

function Find-CodexPhase {
    param([Parameter(Mandatory)]$Connection, [Parameter(Mandatory)]$Phase)

    $queued = @(Get-CodexPages $Connection 'thread/queue/list' @{ threadId = $Phase.thread; limit = 50 } |
        Where-Object { $_.clientUserMessageId -ceq $Phase.clientId -or ($Phase.queueId -and $_.id -ceq $Phase.queueId) -or
            (Join-CodexText $_.input) -ceq $Phase.payload })
    $matches = @(
        foreach ($turn in (Get-CodexPages $Connection 'thread/turns/list' @{
            threadId = $Phase.thread; limit = 25; itemsView = 'full'; deferImages = $true
        })) {
            foreach ($item in $turn.items) {
                if ($item.type -eq 'userMessage' -and
                    ($item.clientId -ceq $Phase.clientId -or (Join-CodexText $item.content) -ceq $Phase.payload)) {
                    @{ turn = $turn; item = $item }
                }
            }
        }
    )
    if ($queued.Count -gt 1 -or $matches.Count -gt 1) { throw 'Multiple native records match this send intent.' }
    $queueId = $Phase.queueId
    if ($queued.Count -eq 1) {
        $item = $queued[0]
        if (-not $item.id -or $item.clientUserMessageId -cne $Phase.clientId -or
            (Join-CodexText $item.input) -cne $Phase.payload -or ($queueId -and $item.id -cne $queueId)) {
            throw 'A native queue item conflicts with the persisted identity.'
        }
        $queueId = $item.id
    }
    if ($matches.Count -eq 0) {
        return @{ state = $(if ($queued.Count) { 'queued' } else { 'unconfirmed' }); queueId = $queueId }
    }

    $match = $matches[0]
    if ($match.item.clientId -cne $Phase.clientId -or (Join-CodexText $match.item.content) -cne $Phase.payload) {
        throw 'A native history item conflicts with the persisted identity.'
    }
    $turn = $match.turn
    if ($turn.status -ne 'completed') {
        $state = if ($turn.status -eq 'inProgress') { 'processing' } else { 'unconfirmed' }
        return @{ state = $state; queueId = $queueId; turnId = $turn.id; nativeStatus = $turn.status }
    }
    $answers = @($turn.items | Where-Object { $_.type -eq 'agentMessage' -and $_.phase -eq 'final_answer' })
    if ($answers.Count -ne 1 -or -not $answers[0].text -or $queued.Count) {
        return @{ state = 'unconfirmed'; queueId = $queueId; turnId = $turn.id; nativeStatus = $turn.status }
    }
    return @{ state = 'completed'; queueId = $queueId; turnId = $turn.id; nativeStatus = $turn.status; answer = $answers[0].text }
}

function New-CommunicateCodexThread($Connection, [string]$Directory) {
    $thread = (Invoke-CodexRpc $Connection 'thread/start' @{ cwd = $Directory; ephemeral = $false }).thread
    $threadId = [guid]$thread.id
    if ($threadId -eq [guid]::Empty) { throw 'Codex did not return a usable session ID.' }
    # Record a connection marker so the new session can be resumed before its first turn.
    $null = Invoke-CodexRpc $Connection 'thread/inject_items' @{
        threadId = $threadId.ToString()
        items = @(@{ type = 'message'; role = 'user'; content = @(
            @{ type = 'input_text'; text = '[Herdr Communicate setup] This new Codex session is connected.' }
        ) })
    }
    return $threadId
}

Export-ModuleMember -Function Open-CodexConnection, Invoke-CodexRpc, Submit-CodexPhase, Find-CodexPhase, New-CommunicateCodexThread
