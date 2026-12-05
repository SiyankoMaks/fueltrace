param([string]$ConfigPath = (Join-Path $PSScriptRoot '../config/anvil.example.json'))

$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot

function Invoke-Foundry {
    param([string]$Executable, [string[]]$Arguments)

    $result = & $Executable @Arguments
    if ($LASTEXITCODE -ne 0) {
        throw "$(Split-Path -Leaf $Executable) $($Arguments[0]) failed with exit code $LASTEXITCODE."
    }
    $result
}

$network = Get-Content -Raw -LiteralPath $ConfigPath | ConvertFrom-Json
$rpc = [uri]$network.rpcUrl
if (-not $rpc.IsAbsoluteUri -or -not $rpc.IsLoopback -or $rpc.Scheme -ne 'http') {
    throw 'The Anvil deployment requires a local HTTP endpoint.'
}
$chainId = 0L
if (-not [long]::TryParse([string]$network.chainId, [ref]$chainId) -or $chainId -le 0) {
    throw 'The configuration must specify a positive integer chain ID.'
}
if ($env:LOCALAPPDATA) {
    $foundryDirectory = Join-Path $env:LOCALAPPDATA 'FuelTrace/foundry/v1.10.1'
    if (Test-Path -LiteralPath (Join-Path $foundryDirectory 'forge.exe')) {
        $env:Path = "$foundryDirectory;$env:Path"
    }
}
$forge = (Get-Command forge -CommandType Application).Source
$cast = (Get-Command cast -CommandType Application).Source
$rpcUrl = $network.rpcUrl
if ((Invoke-Foundry $cast @('chain-id', '--rpc-url', $rpcUrl)) -ne [string]$chainId) {
    throw 'Anvil chain ID mismatch.'
}
$accounts = Invoke-Foundry $cast @('rpc', '--rpc-url', $rpcUrl, 'eth_accounts') | ConvertFrom-Json
if (-not $accounts -or @($accounts)[0] -notmatch '^0x[0-9a-fA-F]{40}$') {
    throw 'Anvil did not return a deployment account.'
}
$deployer = @($accounts)[0]
$broadcastMode = @()
if ((Invoke-Foundry $cast @('block-number', '--rpc-url', $rpcUrl)) -eq '0') {
    # A new Anvil chain has no transactions from an earlier broadcast.
    $broadcastMode = @('--start-fresh')
}

Push-Location -LiteralPath $projectRoot
try {
    $arguments = @(
        'script', 'script/Deploy.s.sol:Deploy', '--sig', 'run(uint256)', [string]$chainId,
        '--rpc-url', $rpcUrl, '--sender', $deployer, '--unlocked', '--broadcast', '--slow'
    ) + $broadcastMode
    Invoke-Foundry $forge $arguments | Out-Host

    $broadcastPath = Join-Path $projectRoot "broadcast/Deploy.s.sol/$chainId/run-latest.json"
    $broadcast = Get-Content -Raw -LiteralPath $broadcastPath | ConvertFrom-Json

    function Read-Deployment([string]$ContractName) {
        $transactions = @($broadcast.transactions | Where-Object {
            $_.contractName -eq $ContractName -and $_.transactionType -eq 'CREATE'
        })
        if ($transactions.Count -ne 1 -or $transactions[0].hash -notmatch '^0x[0-9a-fA-F]{64}$') {
            throw "Missing deployment transaction for $ContractName."
        }
        $receipt = Invoke-Foundry $cast @('rpc', '--rpc-url', $rpcUrl, 'eth_getTransactionReceipt', $transactions[0].hash) |
            ConvertFrom-Json
        $address = $receipt.contractAddress
        if ($receipt.status -ne '0x1' -or $address -notmatch '^0x[0-9a-fA-F]{40}$' -or
            $address -ne $transactions[0].contractAddress -or $receipt.from -ne $deployer -or
            (Invoke-Foundry $cast @('code', '--rpc-url', $rpcUrl, $address)) -eq '0x') {
            throw "Could not verify the deployment of $ContractName."
        }
        [pscustomobject]@{
            Address = $address
            Block = [long](Invoke-Foundry $cast @('to-dec', $receipt.blockNumber))
        }
    }

    $participants = Read-Deployment 'ParticipantRegistry'
    $trace = Read-Deployment 'FuelTraceRegistry'
    if ((Invoke-Foundry $cast @('call', '--rpc-url', $rpcUrl, $participants.Address, 'admin()(address)')) -ne $deployer -or
        (Invoke-Foundry $cast @('call', '--rpc-url', $rpcUrl, $trace.Address, 'participantRegistry()(address)')) -ne $participants.Address) {
        throw 'Registry administrator or registry link mismatch.'
    }

    $deployment = [ordered]@{
        rpcUrl = $rpcUrl
        chainId = $chainId
        participantRegistry = $participants.Address
        fuelTraceRegistry = $trace.Address
        deploymentBlock = [Math]::Min($participants.Block, $trace.Block)
    }
    $directory = Join-Path $projectRoot 'deployments'
    New-Item -ItemType Directory -Force -Path $directory | Out-Null
    $destination = Join-Path $directory 'local.json'
    $pending = Join-Path $directory ('.local-' + [guid]::NewGuid().ToString('N') + '.tmp')
    $backup = "$pending.bak"
    try {
        [IO.File]::WriteAllText($pending, ($deployment | ConvertTo-Json) + [Environment]::NewLine)
        if (Test-Path -LiteralPath $destination) {
            [IO.File]::Replace($pending, $destination, $backup)
        } else {
            [IO.File]::Move($pending, $destination)
        }
    } finally {
        if (Test-Path -LiteralPath $pending) { Remove-Item -LiteralPath $pending }
        if (Test-Path -LiteralPath $backup) { Remove-Item -LiteralPath $backup }
    }
    Write-Output "Deployment saved to $destination"
} finally {
    Pop-Location
}
