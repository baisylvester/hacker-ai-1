# One-click Mode B launcher: start Docker Desktop and the full BombAI engine
# containers, then open the BombAI website. Reuses the tested startup helpers in
# Start-BombAIBackend.ps1; loading that file never starts services on its own.
#
# This is the "full engine" path (Docker on port 8787). For the lightweight
# public analyzer that needs only Node, use Launch-BombAI.ps1 instead.
[CmdletBinding()]
param(
    [switch]$NoBrowser,
    [switch]$NoDialog,
    [string]$RuntimeDirectory
)

$ErrorActionPreference = 'Stop'
$taskRoot = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$taskRuntime = if ($RuntimeDirectory) { [System.IO.Path]::GetFullPath($RuntimeDirectory) } else { Join-Path $taskRoot '.bombai-runtime' }
[void](New-Item -ItemType Directory -Path $taskRuntime -Force)
$taskUrl = 'http://127.0.0.1:8787'
$taskStatusPath = Join-Path $taskRuntime 'bombai-full-launch-status.json'
. (Join-Path $PSScriptRoot 'Start-BombAIBackend.ps1')

# One launch at a time: a second double-click opens the site if it is already up
# instead of racing a second Docker startup.
$taskMutex = New-Object System.Threading.Mutex($false, 'Local\BombAI.FullLaunch')
$taskOwnsMutex = $false
$taskProgressForm = $null
$script:BombAIStartupProgress = $null

try {
    try { $taskOwnsMutex = $taskMutex.WaitOne(0) }
    catch [System.Threading.AbandonedMutexException] { $taskOwnsMutex = $true }
    if (-not $taskOwnsMutex) {
        $taskAlready = Test-BombAIBackendReady
        if ($taskAlready -and -not $NoBrowser) { Start-Process -FilePath $taskUrl }
        Write-BombAIStartupLog -RuntimePath $taskRuntime -Message 'Another launch is already starting the BombAI engine; this duplicate click did not start a second one.'
        [PSCustomObject]@{ Ready = $taskAlready; Starting = $true; Url = $taskUrl }
        return
    }

    if (-not $NoDialog) {
        Add-Type -AssemblyName System.Windows.Forms
        $taskProgressForm = New-Object System.Windows.Forms.Form
        $taskProgressForm.Text = 'Starting BombAI (Full Engine)'
        $taskProgressForm.Width = 520
        $taskProgressForm.Height = 190
        $taskProgressForm.StartPosition = 'CenterScreen'
        $taskProgressForm.FormBorderStyle = 'FixedDialog'
        $taskProgressForm.MaximizeBox = $false
        $taskProgressLabel = New-Object System.Windows.Forms.Label
        $taskProgressLabel.SetBounds(18, 18, 470, 55)
        $taskProgressLabel.Text = 'Starting Docker and the BombAI engine...'
        $taskProgressBar = New-Object System.Windows.Forms.ProgressBar
        $taskProgressBar.SetBounds(18, 80, 470, 20)
        $taskProgressBar.Style = 'Marquee'
        $taskProgressNote = New-Object System.Windows.Forms.Label
        $taskProgressNote.SetBounds(18, 110, 470, 35)
        $taskProgressNote.Text = 'Docker can take a few minutes after a reboot. Closing this window keeps startup running.'
        $taskProgressForm.Controls.AddRange(@($taskProgressLabel, $taskProgressBar, $taskProgressNote))
        $taskProgressForm.Show()
        [System.Windows.Forms.Application]::DoEvents()
        $script:BombAIStartupProgress = { param($Message)
            if (-not $taskProgressForm.IsDisposed) {
                if ($Message) { $taskProgressLabel.Text = $Message }
                [System.Windows.Forms.Application]::DoEvents()
            }
        }.GetNewClosure()
    }

    @{ state = 'starting'; pid = $PID; updated_at = (Get-Date).ToString('o') } | ConvertTo-Json | Set-Content -LiteralPath $taskStatusPath -Encoding UTF8

    # Start-BombAIBackend brings up Docker Desktop if needed, runs `docker compose
    # ... up -d --wait` for the installed engine stack, checks the model, and waits
    # for the backend health endpoint on port 8787. It throws a descriptive error
    # (pointing at docs/bombai/deployment.md) when a prerequisite is missing.
    Start-BombAIBackend -RepoPath $taskRoot -RuntimePath $taskRuntime

    Write-BombAIStartupLog -RuntimePath $taskRuntime -Message 'BombAI engine is ready. Opening the website.'
    @{ state = 'ready'; pid = $PID; url = $taskUrl; updated_at = (Get-Date).ToString('o') } | ConvertTo-Json | Set-Content -LiteralPath $taskStatusPath -Encoding UTF8
    if ($taskProgressForm -and -not $taskProgressForm.IsDisposed) { $taskProgressForm.Close() }
    if (-not $NoBrowser) { Start-Process -FilePath $taskUrl }
    [PSCustomObject]@{ Ready = $true; Url = $taskUrl }
} catch {
    $taskFailure = $_.Exception.Message
    @{ state = 'failed'; pid = $PID; error = $taskFailure; updated_at = (Get-Date).ToString('o') } | ConvertTo-Json | Set-Content -LiteralPath $taskStatusPath -Encoding UTF8
    # Release before the dialog so a later click is not locked out by this failure.
    if ($taskOwnsMutex) { $taskMutex.ReleaseMutex(); $taskOwnsMutex = $false }
    if ($taskProgressForm -and -not $taskProgressForm.IsDisposed) { $taskProgressForm.Close() }
    if (-not $NoDialog) {
        $taskShell = New-Object -ComObject WScript.Shell
        [void]$taskShell.Popup(('Launch failed at {0:t}. {1}' -f (Get-Date), $taskFailure), 20, 'BombAI could not launch', 16)
    }
    Write-Error -Message $taskFailure -ErrorAction Continue
    exit 1
} finally {
    $script:BombAIStartupProgress = $null
    if ($taskProgressForm) { $taskProgressForm.Dispose() }
    if ($taskOwnsMutex) { $taskMutex.ReleaseMutex() }
    $taskMutex.Dispose()
}
