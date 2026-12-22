# Safe automatic sync from GitHub (origin/main) into this local workspace.
# Designed to run at Windows logon so edits made remotely from Android/Cloud
# are pulled down automatically once the PC powers back on.

$ErrorActionPreference = 'Stop'
$RepoRoot = Split-Path -Parent $PSScriptRoot
$LogFile = Join-Path $PSScriptRoot 'sync-from-cloud.log'

function Write-SyncLog {
    param([string]$Message)
    $ts = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
    Add-Content -Path $LogFile -Value "[$ts] $Message"
}

try {
    Set-Location -Path $RepoRoot
    $branch = (git rev-parse --abbrev-ref HEAD).Trim()
    if ($branch -ne 'main') {
        Write-SyncLog "Skipped sync: currently on branch '$branch' (expected 'main')."
        exit 0
    }

    Write-SyncLog 'Fetching origin/main...'
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    $fetchOut = (git fetch origin main 2>&1 | Out-String).Trim()
    $fetchCode = $LASTEXITCODE
    $ErrorActionPreference = $prevEap
    if ($fetchCode -ne 0) {
        Write-SyncLog "Fetch failed (offline?): $fetchOut"
        exit 0
    }

    $counts = (git rev-list --left-right --count HEAD...origin/main).Trim() -split '\s+'
    $ahead = [int]$counts[0]
    $behind = [int]$counts[1]

    if ($behind -eq 0) {
        Write-SyncLog "Already up to date (ahead=$ahead, behind=0)."
        exit 0
    }

    Write-SyncLog "Pulling $behind new commit(s) from origin/main (ahead=$ahead)..."
    $ErrorActionPreference = 'Continue'
    $pullOut = (git pull --rebase --autostash origin main 2>&1 | Out-String).Trim()
    $pullCode = $LASTEXITCODE
    $ErrorActionPreference = $prevEap
    if ($pullCode -ne 0) {
        Write-SyncLog "Pull FAILED (needs manual check): $pullOut"
        exit 1
    }

    $headSha = (git rev-parse --short HEAD).Trim()
    Write-SyncLog "Sync complete. Local main is now at $headSha."
} catch {
    Write-SyncLog "Error: $($_.Exception.Message)"
    exit 1
}
