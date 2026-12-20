$transport = Join-Path $PSScriptRoot 'src/CodexTransport.psm1'
if (-not (Test-Path -LiteralPath $transport)) { $transport = Join-Path $PSScriptRoot '../src/CodexTransport.psm1' }
Import-Module $transport

function Test-ManagedConnection($Endpoint) {
    try {
        $connection = Open-CodexConnection $Endpoint
        $connection.socket.Dispose()
        return $true
    } catch {
        return $false
    }
}

function Initialize-CommunicateServer {
    param([Parameter(Mandatory)][string]$Directory)

    $null = [IO.Directory]::CreateDirectory($Directory)
    $path = Join-Path $Directory 'endpoint.json'
    $lock = $null
    $lockPath = Join-Path $Directory 'startup.lock'
    for ($attempt = 0; $attempt -lt 30 -and -not $lock; $attempt++) {
        try {
            $lock = [IO.File]::Open($lockPath, [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::Write, [IO.FileShare]::None)
        } catch [IO.IOException] {
            if ($attempt -eq 29) { throw }
            Start-Sleep -Milliseconds 150
        }
    }
    try {
        if (Test-Path -LiteralPath $path) {
            $endpoint = Get-Content -Raw -LiteralPath $path | ConvertFrom-Json
        } else {
            $codex = (Get-Command codex.exe -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
            $tokenFile = Join-Path $Directory 'capability-token'
            if (-not (Test-Path -LiteralPath $tokenFile)) {
                [IO.File]::WriteAllText($tokenFile, [Convert]::ToHexString([Security.Cryptography.RandomNumberGenerator]::GetBytes(32)))
            }
            $listener = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, 0)
            try {
                $listener.Start()
                $port = $listener.LocalEndpoint.Port
            } finally { $listener.Stop() }
            $endpoint = [pscustomobject]@{ Endpoint = "ws://127.0.0.1:$port"; TokenFile = $tokenFile; Codex = $codex }
            $temporary = "$path.$([guid]::NewGuid().ToString('N')).tmp"
            try {
                [IO.File]::WriteAllText($temporary, ($endpoint | ConvertTo-Json))
                [IO.File]::Move($temporary, $path)
            } finally {
                if ([IO.File]::Exists($temporary)) { [IO.File]::Delete($temporary) }
            }
        }
        $uri = [uri]$endpoint.Endpoint
        if (-not $uri.IsAbsoluteUri -or $uri.Scheme -cne 'ws' -or $uri.Host -cne '127.0.0.1' -or
            $uri.AbsolutePath -ne '/' -or $uri.UserInfo -or $uri.Query -or $uri.Fragment -or
            $endpoint.TokenFile -ine (Join-Path $Directory 'capability-token') -or -not $endpoint.Codex) {
            throw 'The managed Codex endpoint settings are invalid.'
        }
        if (Test-ManagedConnection $endpoint) { return $path }
        if (-not (Test-Path -LiteralPath $endpoint.Codex -PathType Leaf)) {
            $endpoint.Codex = (Get-Command codex.exe -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
        }
        $logId = [guid]::NewGuid().ToString('N')
        $server = Start-Process -FilePath $endpoint.Codex -WindowStyle Hidden -PassThru -ArgumentList @(
            'app-server', '--listen', $endpoint.Endpoint, '--ws-auth', 'capability-token',
            '--ws-token-file', ('"' + $endpoint.TokenFile + '"')
        ) -RedirectStandardError (Join-Path $Directory "$logId.stderr.log") -RedirectStandardOutput (Join-Path $Directory "$logId.stdout.log")
        for ($attempt = 0; $attempt -lt 12 -and -not $server.HasExited; $attempt++) {
            Start-Sleep -Milliseconds 250
            if (Test-ManagedConnection $endpoint) { return $path }
        }
        throw "The managed Codex App Server did not become ready. See the startup logs in $Directory."
    } finally {
        $lock.Dispose()
    }
}

Export-ModuleMember -Function Initialize-CommunicateServer
