<#
.SYNOPSIS
Validate, build, and optionally publish the Python package with uv.

.DESCRIPTION
The script is safe by default: it runs checks, builds the current version,
validates artifacts, performs a clean-wheel import test, and executes
`uv publish --dry-run`. Nothing is uploaded unless -Publish is provided.

.PARAMETER Target
Publishing target: testpypi or pypi. Defaults to testpypi.

.PARAMETER Publish
Perform the real upload after all checks and the dry run succeed.

.PARAMETER SkipChecks
Skip pytest, Ruff, and mypy.

.PARAMETER SkipInstallTest
Skip installing the built wheel into a temporary clean virtual environment.

.PARAMETER AllowDirty
Allow publishing from a working tree with uncommitted changes.

.PARAMETER AllowUnsynced
Allow publishing when the current commit differs from origin/<branch>.

.PARAMETER SkipGitChecks
Skip clean-tree and remote synchronization checks.

.EXAMPLE
powershell -ExecutionPolicy Bypass -File .\scripts\publish-package.ps1

.EXAMPLE
$env:UV_PUBLISH_TOKEN = "<testpypi-token>"
powershell -ExecutionPolicy Bypass -File .\scripts\publish-package.ps1 -Target testpypi -Publish
#>
[CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = "High")]
param(
    [ValidateSet("testpypi", "pypi")]
    [string]$Target = "testpypi",

    [switch]$Publish,
    [switch]$SkipChecks,
    [switch]$SkipInstallTest,
    [switch]$AllowDirty,
    [switch]$AllowUnsynced,
    [switch]$SkipGitChecks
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

function Remove-SafeTempDirectory {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path
    )

    if (-not (Test-Path -LiteralPath $Path)) {
        return
    }

    $trimChars = [char[]]@(
        [System.IO.Path]::DirectorySeparatorChar,
        [System.IO.Path]::AltDirectorySeparatorChar
    )
    $tempRoot = [System.IO.Path]::GetFullPath(
        [System.IO.Path]::GetTempPath()
    ).TrimEnd($trimChars)
    $resolvedPath = (Resolve-Path -LiteralPath $Path).Path
    $separator = [System.IO.Path]::DirectorySeparatorChar
    $expectedPrefix = $tempRoot + $separator

    if (-not $resolvedPath.StartsWith(
        $expectedPrefix,
        [System.StringComparison]::OrdinalIgnoreCase
    )) {
        throw "Refusing to remove a directory outside the system temp directory: $resolvedPath"
    }

    Remove-Item -LiteralPath $resolvedPath -Recurse -Force
}

$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
Set-Location -LiteralPath $repoRoot

if (-not $SkipGitChecks) {
    $insideWorkTree = (& git rev-parse --is-inside-work-tree 2>$null | Out-String).Trim()
    if ($LASTEXITCODE -ne 0 -or $insideWorkTree -ne "true") {
        throw "Current directory is not a Git working tree: $repoRoot"
    }

    $branch = (& git rev-parse --abbrev-ref HEAD | Out-String).Trim()
    if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($branch) -or $branch -eq "HEAD") {
        throw "A named Git branch must be checked out before publishing."
    }

    $statusLines = @(& git status --porcelain)
    if ($LASTEXITCODE -ne 0) {
        throw "Unable to read Git working tree status."
    }
    if (-not $AllowDirty -and $statusLines.Count -gt 0) {
        throw "Working tree is dirty. Commit and push changes first, or pass -AllowDirty."
    }

    if (-not $AllowUnsynced) {
        Invoke-Checked "git" @("fetch", "origin", $branch)

        $localSha = (& git rev-parse HEAD | Out-String).Trim()
        $remoteSha = (& git rev-parse "origin/$branch" | Out-String).Trim()
        if ($LASTEXITCODE -ne 0) {
            throw "Unable to resolve origin/$branch."
        }
        if ($localSha -ne $remoteSha) {
            throw "Local '$branch' is not synchronized with origin/$branch. Run scripts/sync-github.ps1 first, or pass -AllowUnsynced."
        }
    }
}

if (-not $SkipChecks) {
    Write-Host "[1/6] Running quality checks..."
    Invoke-Checked "uv" @("sync", "--locked", "--dev")
    Invoke-Checked "uv" @("run", "pytest")
    Invoke-Checked "uv" @("run", "ruff", "check", ".")
    Invoke-Checked "uv" @("run", "mypy", "src")
}
else {
    Write-Host "[1/6] Skipping quality checks."
}

$projectNameRaw = & uv run --no-sync python -c "import tomllib; print(tomllib.load(open('pyproject.toml', 'rb'))['project']['name'])"
if ($LASTEXITCODE -ne 0) {
    throw "Unable to read project.name from pyproject.toml."
}
$projectName = ($projectNameRaw | Out-String).Trim()
if ([string]::IsNullOrWhiteSpace($projectName)) {
    throw "project.name in pyproject.toml is empty."
}

$versionRaw = & uv version --short
if ($LASTEXITCODE -ne 0) {
    throw "Unable to read the project version."
}
$version = ($versionRaw | Out-String).Trim()
if ([string]::IsNullOrWhiteSpace($version)) {
    throw "The project version is empty."
}

Write-Host "[2/6] Building $projectName $version..."
$distDir = Join-Path $repoRoot "dist"
if (-not (Test-Path -LiteralPath $distDir)) {
    New-Item -ItemType Directory -Path $distDir | Out-Null
}
Invoke-Checked "uv" @("build", "--out-dir", $distDir)

$distributionPrefix = $projectName.Replace("-", "_")
$artifactPattern = "^" + [regex]::Escape($distributionPrefix) + "-" +
    [regex]::Escape($version) + "(?:-.*\.whl|\.tar\.gz)$"
$artifacts = @(
    Get-ChildItem -LiteralPath $distDir -File |
        Where-Object { $_.Name -match $artifactPattern }
)
$wheels = @($artifacts | Where-Object Extension -eq ".whl")
$sdists = @($artifacts | Where-Object Name -Like "*.tar.gz")

if ($wheels.Count -ne 1 -or $sdists.Count -ne 1) {
    throw "Expected one wheel and one sdist for version $version in $distDir."
}

$artifactPaths = @($artifacts | ForEach-Object { $_.FullName })

Write-Host "[3/6] Validating package metadata..."
Invoke-Checked "uvx" (@("twine", "check") + $artifactPaths)

if (-not $SkipInstallTest) {
    Write-Host "[4/6] Testing installation from the built wheel..."
    $venvDir = Join-Path (
        [System.IO.Path]::GetTempPath()
    ) ("skychatai-mcp-install-" + [guid]::NewGuid().ToString("N"))

    try {
        Invoke-Checked "uv" @("venv", "--python", "3.12", $venvDir)

        $windowsPython = Join-Path $venvDir "Scripts\python.exe"
        $unixPython = Join-Path $venvDir "bin/python"
        if (Test-Path -LiteralPath $windowsPython) {
            $venvPython = $windowsPython
        }
        else {
            $venvPython = $unixPython
        }

        Invoke-Checked "uv" @(
            "pip",
            "install",
            "--python",
            $venvPython,
            $wheels[0].FullName
        )
        Invoke-Checked $venvPython @(
            "-c",
            "import skychatai_mcp; print('skychatai_mcp import ok')"
        )
    }
    finally {
        Remove-SafeTempDirectory $venvDir
    }
}
else {
    Write-Host "[4/6] Skipping clean-wheel installation test."
}

if ($Target -eq "testpypi") {
    $publishUrl = "https://test.pypi.org/legacy/"
}
else {
    $publishUrl = "https://upload.pypi.org/legacy/"
}

Write-Host "[5/6] Running uv publish dry-run for $Target..."
Invoke-Checked "uv" (
    @("publish", "--publish-url", $publishUrl, "--dry-run") + $artifactPaths
)

if (-not $Publish) {
    Write-Host "[6/6] Dry-run complete. Nothing was uploaded."
    Write-Host "To upload to $Target, rerun with -Target $Target -Publish."
    exit 0
}

if (
    [string]::IsNullOrWhiteSpace($env:UV_PUBLISH_TOKEN) -and
    $env:GITHUB_ACTIONS -ne "true"
) {
    throw "UV_PUBLISH_TOKEN is required for local publishing. Do not pass tokens on the command line."
}

$description = "Upload $projectName $version to $Target ($publishUrl)"
if ($PSCmdlet.ShouldProcess($description, "Publish package")) {
    Write-Host "[6/6] Publishing $projectName $version to $Target..."
    Invoke-Checked "uv" (@("publish", "--publish-url", $publishUrl) + $artifactPaths)
    Write-Host "Publish completed: $description"
}
