[CmdletBinding()]
param(
    [switch]$NoBrowser,
    [switch]$NoDialog,
    [switch]$Restart,
    [switch]$Demo
)

$ErrorActionPreference = 'Stop'
$taskRoot = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$taskWeb = Join-Path $taskRoot 'web'
$taskRuntime = Join-Path $taskRoot '.bombai-runtime'
[void](New-Item -ItemType Directory -Path $taskRuntime -Force)
$taskNodeCommand = Get-Command node.exe -ErrorAction Stop
$taskNode = $taskNodeCommand.Source
$taskUrl = 'http://127.0.0.1:3187/function/blueprints'
$taskHealthUrl = 'http://127.0.0.1:3190/health'
$taskLog = Join-Path $taskRuntime 'bombai-launch.log'
$taskErrorLog = Join-Path $taskRuntime 'bombai-launch-error.log'
$taskModePath = Join-Path $taskRuntime 'bombai-launch-mode.txt'
$taskPidPath = Join-Path $taskRuntime 'bombai-launch.pid'
$taskMutex = New-Object System.Threading.Mutex($false, 'Local\BombAI.QuickLaunch')
$taskOwnsMutex = $false

function Test-BombAIReady {
    try {
        $taskHealth = Invoke-RestMethod -Uri $taskHealthUrl -TimeoutSec 2
        if (-not $taskHealth.ok -or $taskHealth.mode -ne 'live-public-html-css') { return $false }
        $taskPage = Invoke-WebRequest -Uri $taskUrl -UseBasicParsing -TimeoutSec 3
        return ($taskPage.StatusCode -eq 200 -and $taskPage.Content -match 'BombAI')
    } catch { return $false }
}

function Test-BombAIPort([int]$Port) {
    $taskSocket = New-Object System.Net.Sockets.TcpClient
    try {
        $taskConnect = $taskSocket.ConnectAsync('127.0.0.1', $Port)
        return ($taskConnect.Wait(500) -and $taskSocket.Connected)
    } catch { return $false }
    finally { $taskSocket.Dispose() }
}

try {
    try { $taskOwnsMutex = $taskMutex.WaitOne(60000) }
    catch [System.Threading.AbandonedMutexException] { $taskOwnsMutex = $true }
    if (-not $taskOwnsMutex) { throw 'BombAI is still starting. Try the shortcut again shortly.' }

    $taskMode = if ($Demo) { 'demo' } else { 'backend' }
    if (-not $Demo) {
        try { $taskBackendHealth = Invoke-RestMethod -Uri 'http://127.0.0.1:8787/api/health' -TimeoutSec 3 }
        catch { throw 'The task backend is offline. Start the BombAI Docker stack, or use -Demo for synthetic task APIs.' }
        if (-not $taskBackendHealth.ok) { throw 'The task backend is not healthy.' }
    }
    $env:NEXT_PUBLIC_MOCK = if ($taskMode -eq 'backend') { '0' } else { '1' }
    $env:AUTOPENTEST_API = 'http://127.0.0.1:8787'
    $taskReused = Test-BombAIReady
    $taskExistingMode = if (Test-Path -LiteralPath $taskModePath) { (Get-Content -LiteralPath $taskModePath -Raw).Trim() } else { $taskMode }
    if ($taskReused -and ($Restart -or $taskExistingMode -ne $taskMode)) {
        if (-not (Test-Path -LiteralPath $taskPidPath)) { throw 'The running BombAI launcher was not recorded; close it before restarting.' }
        $taskLauncherId = [int](Get-Content -LiteralPath $taskPidPath -Raw).Trim()
        $taskLauncher = Get-Process -Id $taskLauncherId -ErrorAction SilentlyContinue
        $taskPidTime = (Get-Item -LiteralPath $taskPidPath).LastWriteTime
        if (-not $taskLauncher -or $taskLauncher.ProcessName -ne 'node' -or
            $taskLauncher.Path -ne $taskNode -or
            [Math]::Abs(($taskLauncher.StartTime - $taskPidTime).TotalSeconds) -gt 10) {
            throw 'The recorded PID no longer identifies the BombAI launcher; close the previous launcher manually.'
        }
        & $taskLauncher.Path -e "process.kill(Number(process.argv[1]), 'SIGTERM')" $taskLauncherId
        if ($LASTEXITCODE -ne 0) { throw 'The previous BombAI launcher could not be stopped.' }
        $taskStopDeadline = [DateTime]::UtcNow.AddSeconds(15)
        while ((Test-BombAIPort 3187) -or (Test-BombAIPort 3190)) {
            if ([DateTime]::UtcNow -gt $taskStopDeadline) { throw 'The previous BombAI processes did not stop in time.' }
            Start-Sleep -Milliseconds 250
        }
        $taskReused = $false
    }
    if (-not $taskReused) {
        if ((Test-BombAIPort 3187) -or (Test-BombAIPort 3190)) {
            throw "BombAI is partly running, or another app is using port 3187 or 3190. Close the previous BombAI launcher and try again. Startup details: $taskErrorLog"
        }
        if (-not (Test-Path -LiteralPath (Join-Path $taskWeb 'node_modules\next\dist\bin\next'))) {
            throw 'BombAI dependencies are missing. Run npm ci in the project web folder first.'
        }
        if (-not (Test-Path -LiteralPath $taskNode)) { throw 'Node.js is required to launch BombAI.' }

        # These child processes use the signed-in user's normal network access.
        $env:BOMBAI_WEB_PORT = '3187'
        $env:BOMBAI_ANALYZER_PORT = '3190'
        $taskProcess = Start-Process -FilePath $taskNode -ArgumentList 'scripts/bombai-dev.mjs' -WorkingDirectory $taskWeb -WindowStyle Hidden -PassThru -RedirectStandardOutput $taskLog -RedirectStandardError $taskErrorLog
        Set-Content -LiteralPath $taskPidPath -Value $taskProcess.Id
        Set-Content -LiteralPath $taskModePath -Value $taskMode
        $taskDeadline = [DateTime]::UtcNow.AddSeconds(90)
        while (-not (Test-BombAIReady)) {
            $taskProcess.Refresh()
            if ($taskProcess.HasExited) { throw "BombAI could not start. Startup details: $taskErrorLog" }
            if ([DateTime]::UtcNow -gt $taskDeadline) { throw "BombAI did not become ready within 90 seconds. Startup details: $taskErrorLog" }
            Start-Sleep -Milliseconds 500
        }
    }
    if (-not $NoBrowser) { Start-Process -FilePath $taskUrl }
    [PSCustomObject]@{ Ready = $true; ReusedExisting = $taskReused; Mode = $taskMode; Url = $taskUrl }
} catch {
    if (-not $NoDialog) {
        Add-Type -AssemblyName System.Windows.Forms
        [void][System.Windows.Forms.MessageBox]::Show($_.Exception.Message, 'BombAI could not launch', 'OK', 'Error')
    }
    Write-Error $_
    exit 1
} finally {
    if ($taskOwnsMutex) { $taskMutex.ReleaseMutex() }
    $taskMutex.Dispose()
}
