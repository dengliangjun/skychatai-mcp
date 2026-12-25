<#
.SYNOPSIS
Safely commit local changes and synchronize the current branch with GitHub.

.DESCRIPTION
Runs project checks, commits pending changes, fetches the selected remote, uses a
fast-forward update when the local branch is behind, and pushes without force.

.PARAMETER Message
Commit message used when the working tree has changes.

.PARAMETER Remote
Git remote name. Defaults to origin.

.PARAMETER SkipChecks
Skip pytest, Ruff, and mypy before creating the commit.

.PARAMETER DryRun
Show whether a commit and push would be needed without changing Git state.

.PARAMETER RetryCount
Number of attempts for network Git operations. Defaults to 3.

.EXAMPLE
powershell -ExecutionPolicy Bypass -File .\scripts\sync-github.ps1 -Message "docs: update README"
#>
[CmdletBinding()]
param(
    [string]$Message = "",
    [string]$Remote = "origin",
    [switch]$SkipChecks,
    [switch]$DryRun,

    [ValidateRange(1, 10)]
    [int]$RetryCount = 3
)

$ErrorActionPreference = "Stop"

function Invoke-Checked {
    param(
        [Parameter(Mandatory = $true)]
        [string]$FilePath,

        [Parameter(Mandatory = $true)]
        [string[]]$Arguments
    )

    & $FilePath @Arguments
    if ($LASTEXITCODE -ne 0) {
        throw "$FilePath $($Arguments -join ' ') failed with exit code $LASTEXITCODE"
    }
}

function Invoke-NetworkGit {
    param(
        [Parameter(Mandatory = $true)]
        [string[]]$Arguments,

        [Parameter(Mandatory = $true)]
        [int]$Attempts
    )

    for ($attempt = 1; $attempt -le $Attempts; $attempt++) {
        & git @Arguments
        if ($LASTEXITCODE -eq 0) {
            return
        }

        if ($attempt -lt $Attempts) {
            $delaySeconds = 2 * $attempt
            Write-Warning "Network Git command failed. Retrying in $delaySeconds seconds ($attempt/$Attempts)..."
            Start-Sleep -Seconds $delaySeconds
        }
    }

    throw "git $($Arguments -join ' ') failed after $Attempts attempts."
}

$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
Set-Location -LiteralPath $repoRoot

$insideWorkTree = (& git rev-parse --is-inside-work-tree 2>$null | Out-String).Trim()
if ($LASTEXITCODE -ne 0 -or $insideWorkTree -ne "true") {
    throw "Current directory is not a Git working tree: $repoRoot"
}

$branch = (& git rev-parse --abbrev-ref HEAD | Out-String).Trim()
if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($branch) -or $branch -eq "HEAD") {
    throw "A named Git branch must be checked out before synchronization."
}

& git remote get-url $Remote *> $null
if ($LASTEXITCODE -ne 0) {
    throw "Git remote '$Remote' does not exist."
}

$userName = (& git config user.name 2>$null | Out-String).Trim()
$userEmail = (& git config user.email 2>$null | Out-String).Trim()
if ([string]::IsNullOrWhiteSpace($userName) -or [string]::IsNullOrWhiteSpace($userEmail)) {
    throw "Configure Git identity first: git config user.name ... and git config user.email ..."
}

if (-not $SkipChecks) {
    Write-Host "[1/5] Running quality checks..."
    Invoke-Checked "uv" @("sync", "--locked", "--dev")
    Invoke-Checked "uv" @("run", "pytest")
    Invoke-Checked "uv" @("run", "ruff", "check", ".")
    Invoke-Checked "uv" @("run", "mypy", "src")
}
else {
    Write-Host "[1/5] Skipping quality checks."
}

$statusLines = @(& git status --porcelain)
if ($LASTEXITCODE -ne 0) {
    throw "Unable to read Git working tree status."
}
$hasChanges = $statusLines.Count -gt 0

if ([string]::IsNullOrWhiteSpace($Message)) {
    $Message = "chore: sync local changes"
}

if ($DryRun) {
    if ($hasChanges) {
        Write-Host "[dry-run] Changes would be committed with message: $Message"
    }
    else {
        Write-Host "[dry-run] No local changes to commit."
    }
    Write-Host "[dry-run] Current branch '$branch' would be synchronized with '$Remote'."
    exit 0
}

if ($hasChanges) {
    Write-Host "[2/5] Staging and committing local changes..."
    Invoke-Checked "git" @("add", "--all")
    Invoke-Checked "git" @("commit", "-m", $Message)
}
else {
    Write-Host "[2/5] No local changes to commit."
}

Write-Host "[3/5] Fetching '$Remote'..."
Invoke-NetworkGit -Arguments @("fetch", $Remote) -Attempts $RetryCount

$remoteTrackingRef = "refs/remotes/$Remote/$branch"
& git show-ref --verify --quiet $remoteTrackingRef
$remoteBranchExists = $LASTEXITCODE -eq 0

if ($remoteBranchExists) {
    $remoteRef = "$Remote/$branch"

    & git merge-base --is-ancestor $remoteRef $branch
    $localContainsRemote = $LASTEXITCODE -eq 0

    if (-not $localContainsRemote) {
        & git merge-base --is-ancestor $branch $remoteRef
        $localBehindRemote = $LASTEXITCODE -eq 0

        if (-not $localBehindRemote) {
            throw "Local '$branch' and '$remoteRef' have diverged. Rebase or merge manually, then rerun this script."
        }

        Write-Host "[4/5] Fast-forwarding local branch from '$remoteRef'..."
        Invoke-Checked "git" @("merge", "--ff-only", $remoteRef)
    }
    else {
        Write-Host "[4/5] Local branch already contains '$remoteRef'."
    }
}
else {
    Write-Host "[4/5] Remote branch '$branch' does not exist yet; it will be created."
}

Write-Host "[5/5] Pushing '$branch' to '$Remote'..."
Invoke-NetworkGit -Arguments @("push", "-u", $Remote, $branch) -Attempts $RetryCount

$remoteUrl = (& git remote get-url $Remote | Out-String).Trim()
Write-Host "Synchronization completed: $branch -> $RemoteUrl"
