$ErrorActionPreference = 'Stop'

function Invoke-Foundry {
    param([string]$Executable, [string[]]$Arguments)

    $output = & $Executable @Arguments
    if ($LASTEXITCODE -ne 0) {
        throw "$(Split-Path -Leaf $Executable) $($Arguments[0]) failed with exit code $LASTEXITCODE."
    }
    $output
}

$projectRoot = Split-Path -Parent $PSScriptRoot
$configPath = Join-Path $projectRoot 'config/anvil.example.json'
$network = Get-Content -Raw -LiteralPath $configPath | ConvertFrom-Json
$rpc = [uri]$network.rpcUrl
if (-not $rpc.IsLoopback -or $rpc.Scheme -ne 'http') {
    throw 'The Anvil test configuration must use a local HTTP endpoint.'
}
if (Get-NetTCPConnection -LocalPort $rpc.Port -State Listen -ErrorAction SilentlyContinue) {
    throw "Port $($rpc.Port) is already in use. Stop that Anvil instance before running this check."
}

$foundryDirectory = Join-Path $env:LOCALAPPDATA 'FuelTrace\foundry\v1.10.1'
if (Test-Path -LiteralPath (Join-Path $foundryDirectory 'forge.exe')) {
    $env:Path = "$foundryDirectory;$env:Path"
}
$forge = (Get-Command forge.exe -CommandType Application).Source
$cast = (Get-Command cast.exe -CommandType Application).Source
$anvil = (Get-Command anvil.exe -CommandType Application).Source

$node = $null
Push-Location -LiteralPath $projectRoot
try {
    Invoke-Foundry $forge @('fmt', '--check')
    Invoke-Foundry $forge @('build')
    Invoke-Foundry $forge @('test')

    $node = Start-Process -FilePath $anvil -ArgumentList @(
        '--host', $rpc.Host, '--port', $rpc.Port, '--chain-id', $network.chainId,
        '--hardfork', 'cancun', '--quiet'
    ) -WindowStyle Hidden -PassThru

    $listener = $null
    for ($attempt = 0; $attempt -lt 20; $attempt++) {
        $listener = Get-NetTCPConnection -LocalPort $rpc.Port -OwningProcess $node.Id -State Listen -ErrorAction SilentlyContinue
        if ($listener -or $node.HasExited) { break }
        Start-Sleep -Milliseconds 250
    }
    if (-not $listener) { throw "Anvil did not start at $rpc." }

    $rpcUrl = $network.rpcUrl
    $chainId = Invoke-Foundry $cast @('chain-id', '--rpc-url', $rpcUrl)
    if ($chainId -ne [string]$network.chainId) { throw 'Anvil chain ID mismatch.' }

    $accounts = Invoke-Foundry $cast @('rpc', '--rpc-url', $rpcUrl, 'eth_accounts') | ConvertFrom-Json
    $probe = Invoke-Foundry $forge @(
        'create', 'test/Environment.t.sol:EnvironmentProbe', '--rpc-url', $rpcUrl,
        '--from', $accounts[0], '--unlocked', '--broadcast', '--json'
    ) | ConvertFrom-Json
    $address = $probe.deployedTo

    function Read-ProbeNumber([string]$signature) {
        $encoded = Invoke-Foundry $cast @('call', '--rpc-url', $rpcUrl, $address, $signature)
        [long](Invoke-Foundry $cast @('to-dec', $encoded))
    }

    if ((Read-ProbeNumber 'chainId()') -ne [long]$chainId) { throw 'Probe reports a different chain ID.' }
    Write-Output "Anvil chain ID: $chainId"
    Write-Output "EnvironmentProbe: $address"

    $start = Read-ProbeNumber 'chainTime()'
    foreach ($seconds in 7199, 7200, 7201) {
        Invoke-Foundry $cast @('rpc', '--rpc-url', $rpcUrl, 'evm_setNextBlockTimestamp', ($start + $seconds)) | Out-Null
        Invoke-Foundry $cast @('rpc', '--rpc-url', $rpcUrl, 'evm_mine') | Out-Null
        $elapsed = (Read-ProbeNumber 'chainTime()') - $start
        if ($elapsed -ne $seconds) { throw "Expected $seconds seconds, got $elapsed." }
        Write-Output "Chain time advanced by $elapsed seconds."
    }
} finally {
    if ($node -and -not $node.HasExited) {
        Stop-Process -InputObject $node
        if (-not $node.WaitForExit(5000)) { throw 'The test Anvil process did not stop.' }
    }
    Pop-Location
}
Write-Output 'FuelTrace environment check passed.'
