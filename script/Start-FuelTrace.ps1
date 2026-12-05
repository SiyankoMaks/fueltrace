$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
$anvilProcess = $null
$appProcess = $null
$browserProcess = $null
$sessionDirectory = $null
$failure = $null
$launcher = [Threading.Mutex]::new($false, 'Local\FuelTrace.Launcher')
$ownsLauncher = $false

function Wait-UntilReady([Diagnostics.Process]$Process, [scriptblock]$Probe, [string]$Name) {
    $timer = [Diagnostics.Stopwatch]::StartNew()
    while ($timer.Elapsed.TotalSeconds -lt 30 -and !$Process.HasExited) {
        try {
            $result = & $Probe
            if ($result) { return $result }
        } catch {
            # The endpoint or window may take a moment to start.
        }
        Start-Sleep -Milliseconds 250
    }
    throw "$Name did not start."
}

Push-Location -LiteralPath $projectRoot
try {
    try { $ownsLauncher = $launcher.WaitOne(0) } catch [Threading.AbandonedMutexException] { $ownsLauncher = $true }
    if (!$ownsLauncher) { return }

    $network = Get-Content -Raw -LiteralPath 'config/anvil.example.json' | ConvertFrom-Json
    $rpc = [uri]$network.rpcUrl
    if ($rpc.Scheme -ne 'http' -or $rpc.Host -ne '127.0.0.1') { throw 'Use an Anvil HTTP endpoint on 127.0.0.1.' }
    $appPort = 4173
    $appUrl = "http://127.0.0.1:$appPort"

    foreach ($port in @($rpc.Port, $appPort)) {
        $listener = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, $port)
        try {
            $listener.Start()
        } catch {
            throw "Port $port is in use. Close the other FuelTrace window or stop the service on that port."
        } finally {
            $listener.Stop()
        }
    }

    $foundryDirectory = Join-Path $env:LOCALAPPDATA 'FuelTrace/foundry/v1.10.1'
    if (Test-Path -LiteralPath (Join-Path $foundryDirectory 'anvil.exe')) {
        $env:Path = "$foundryDirectory;$env:Path"
    }
    $anvil = (Get-Command anvil.exe -CommandType Application | Select-Object -First 1).Source
    $node = (Get-Command node.exe -CommandType Application | Select-Object -First 1).Source
    $edge = @(${env:ProgramFiles(x86)}, $env:ProgramFiles) |
        Where-Object { $_ } |
        ForEach-Object { Join-Path $_ 'Microsoft/Edge/Application/msedge.exe' } |
        Where-Object { Test-Path -LiteralPath $_ } |
        Select-Object -First 1
    if (!$edge) { throw 'Microsoft Edge is required to open the FuelTrace window.' }

    if (!(Test-Path -LiteralPath 'node_modules/ethers/package.json')) {
        $npm = (Get-Command npm.cmd -CommandType Application | Select-Object -First 1).Source
        & $npm ci
        if ($LASTEXITCODE -ne 0) { throw 'npm ci failed.' }
    }

    Add-Type -Namespace FuelTrace -Name WindowState -MemberDefinition @'
        [System.Runtime.InteropServices.DllImport("user32.dll")]
        public static extern bool IsWindow(System.IntPtr handle);
'@

    $anvilProcess = Start-Process -FilePath $anvil -ArgumentList @(
        '--host', $rpc.Host, '--port', $rpc.Port, '--chain-id', $network.chainId, '--hardfork', 'cancun', '--quiet'
    ) -WindowStyle Hidden -PassThru
    $null = Wait-UntilReady $anvilProcess {
        $response = Invoke-RestMethod -Uri $rpc -Method Post -ContentType 'application/json' -TimeoutSec 2 `
            -Body '{"jsonrpc":"2.0","id":1,"method":"eth_chainId","params":[]}'
        $response.result -eq ('0x{0:x}' -f [long]$network.chainId)
    } 'Anvil'

    $powershell = (Get-Command powershell.exe -CommandType Application | Select-Object -First 1).Source
    & $powershell -NoProfile -ExecutionPolicy RemoteSigned -File ./script/Deploy-Local.ps1
    if ($LASTEXITCODE -ne 0) { throw 'Registry deployment failed.' }

    $env:FUELTRACE_DEPLOYMENT = Join-Path $projectRoot 'deployments/local.json'
    $env:FUELTRACE_APP_PORT = [string]$appPort
    & $node script/emulator.js mixed
    if ($LASTEXITCODE -ne 0) { throw 'The demo data could not be published.' }

    $appProcess = Start-Process -FilePath $node -WorkingDirectory $projectRoot -ArgumentList 'app/server.js' `
        -WindowStyle Hidden -PassThru
    $null = Wait-UntilReady $appProcess {
        $state = Invoke-RestMethod -Uri "$appUrl/api/stations" -TimeoutSec 2
        $state.chainId -eq $network.chainId
    } 'The FuelTrace server'

    $sessionDirectory = Join-Path ([IO.Path]::GetTempPath()) ('FuelTrace-' + [guid]::NewGuid().ToString('N'))
    [IO.Directory]::CreateDirectory($sessionDirectory) | Out-Null
    $browserProcess = Start-Process -FilePath $edge -ArgumentList @(
        "--app=$appUrl", ('--user-data-dir="' + $sessionDirectory + '"'),
        '--guest', '--no-first-run', '--no-default-browser-check', '--disable-background-mode'
    ) -WindowStyle Normal -PassThru
    $window = Wait-UntilReady $browserProcess {
        $browserProcess.Refresh()
        if ($browserProcess.MainWindowHandle -ne [IntPtr]::Zero) { $browserProcess.MainWindowHandle }
    } 'The FuelTrace window'

    while (!$browserProcess.HasExited -and [FuelTrace.WindowState]::IsWindow($window)) {
        if ($appProcess.HasExited -or $anvilProcess.HasExited) { throw 'A FuelTrace service stopped unexpectedly.' }
        Start-Sleep -Milliseconds 350
    }
} catch {
    $failure = $_.Exception.Message
} finally {
    foreach ($process in @($appProcess, $anvilProcess)) {
        if ($process -and !$process.HasExited) {
            Stop-Process -InputObject $process -ErrorAction SilentlyContinue
            $null = $process.WaitForExit(3000)
        }
    }
    if ($ownsLauncher) { $launcher.ReleaseMutex() }
    $launcher.Dispose()
    Pop-Location
}

if ($failure) {
    if ($browserProcess -and !$browserProcess.HasExited) {
        Stop-Process -InputObject $browserProcess -ErrorAction SilentlyContinue
    }
    Add-Type -AssemblyName System.Windows.Forms
    [System.Windows.Forms.MessageBox]::Show($failure, 'FuelTrace', 'OK', 'Error') | Out-Null
}

if ($sessionDirectory) {
    if ($browserProcess) { $browserProcess.WaitForExit() }
    $profile = Get-Item -LiteralPath $sessionDirectory -ErrorAction SilentlyContinue
    if ($profile -and $profile.FullName -eq $sessionDirectory -and !($profile.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        Remove-Item -LiteralPath $profile.FullName -Recurse -Force -ErrorAction SilentlyContinue
    }
}

if ($failure) { exit 1 }
