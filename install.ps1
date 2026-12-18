<#
.SYNOPSIS
Installs or updates the ai-dotfiles Claude Code configuration.

.DESCRIPTION
Thin wrapper around scripts/install-claude.ps1.

Local clone:
  .\install.ps1

Remote one-liner:
  irm https://raw.githubusercontent.com/leomachadop/ai-dotfiles/main/install.ps1 | iex

When run outside a local clone, the repository archive is downloaded to a
temporary folder, the installer runs from there, and the folder is removed.

.PARAMETER Mode
Copy (default) or Symlink. Symlink requires a local clone.

.PARAMETER Target
Target Claude Code directory. Defaults to ~/.claude.

.PARAMETER DryRun
Show the planned actions without changing anything.

.PARAMETER Uninstall
Remove only the files managed by this repository.
#>
[CmdletBinding()]
param(
    [ValidateSet('Copy', 'Symlink')]
    [string]$Mode = 'Copy',

    [string]$Target,

    [switch]$DryRun,

    [switch]$Uninstall
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

$repoSlug = 'leomachadop/ai-dotfiles'
$branch = 'main'

$invokeArgs = @{}
if ($PSBoundParameters.ContainsKey('Mode')) { $invokeArgs['Mode'] = $Mode }
if ($PSBoundParameters.ContainsKey('Target')) { $invokeArgs['Target'] = $Target }
if ($DryRun) { $invokeArgs['DryRun'] = $true }
if ($Uninstall) { $invokeArgs['Uninstall'] = $true }

function Find-LocalInner {
    param([string]$Root)

    if ([string]::IsNullOrWhiteSpace($Root)) { return $null }
    $inner = Join-Path (Join-Path $Root 'scripts') 'install-claude.ps1'
    $claudeMd = Join-Path (Join-Path $Root 'claude') 'CLAUDE.md'
    if ((Test-Path -LiteralPath $inner -PathType Leaf) -and (Test-Path -LiteralPath $claudeMd -PathType Leaf)) {
        return $inner
    }
    return $null
}

function Invoke-Download {
    param(
        [string]$Uri,
        [string]$Destination
    )

    try {
        [System.Net.ServicePointManager]::SecurityProtocol = [System.Net.ServicePointManager]::SecurityProtocol -bor [System.Net.SecurityProtocolType]::Tls12
    } catch { }

    $previousProgress = $ProgressPreference
    $ProgressPreference = 'SilentlyContinue'
    try {
        $iwrArgs = @{ Uri = $Uri; OutFile = $Destination }
        if ($PSVersionTable.PSVersion.Major -lt 6) {
            $iwrArgs['UseBasicParsing'] = $true
        }
        Invoke-WebRequest @iwrArgs
    } finally {
        $ProgressPreference = $previousProgress
    }
}

# 1. Local checkout next to this script (when run as a file).
$inner = $null
if ($PSScriptRoot) {
    $inner = Find-LocalInner -Root $PSScriptRoot
}
# 1b. Local checkout in the current directory (for example: irm ... | iex inside a clone).
if (-not $inner) {
    $inner = Find-LocalInner -Root (Get-Location).Path
}

if ($inner) {
    & $inner @invokeArgs
    return
}

# 2. Remote bootstrap.
if ($Mode -eq 'Symlink') {
    throw 'Symlink mode requires a local clone of the repository. Clone it and run .\install.ps1 -Mode Symlink, or use -Mode Copy.'
}

$archiveUrl = $env:AI_DOTFILES_ARCHIVE_URL
if ([string]::IsNullOrWhiteSpace($archiveUrl)) {
    $archiveUrl = 'https://github.com/' + $repoSlug + '/archive/refs/heads/' + $branch + '.zip'
}

$tempRoot = Join-Path ([System.IO.Path]::GetTempPath()) ('ai-dotfiles-' + [System.Guid]::NewGuid().ToString('N'))
try {
    [void][System.IO.Directory]::CreateDirectory($tempRoot)
    $zipPath = Join-Path $tempRoot 'ai-dotfiles.zip'
    $extractDir = Join-Path $tempRoot 'repo'

    Write-Host ("Downloading {0} ..." -f $archiveUrl)
    Invoke-Download -Uri $archiveUrl -Destination $zipPath

    try {
        Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction Stop
    } catch { }
    [System.IO.Compression.ZipFile]::ExtractToDirectory($zipPath, $extractDir)

    $repoRoot = $null
    foreach ($dir in @(Get-ChildItem -LiteralPath $extractDir -Directory)) {
        if (Find-LocalInner -Root $dir.FullName) {
            $repoRoot = $dir.FullName
            break
        }
    }
    if (-not $repoRoot) {
        throw 'Downloaded archive does not contain scripts/install-claude.ps1.'
    }

    $remoteInner = Find-LocalInner -Root $repoRoot
    & $remoteInner @invokeArgs
} finally {
    Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
}
