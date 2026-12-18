<#
.SYNOPSIS
Installs, updates, or uninstalls the ai-dotfiles Claude Code configuration.

.DESCRIPTION
Synchronizes files from the claude/ directory of this repository into ~/.claude:
  claude/CLAUDE.md  -> ~/.claude/CLAUDE.md
  claude/rules/**   -> ~/.claude/rules/**
  claude/skills/**  -> ~/.claude/skills/**

Only files recorded in the manifest (~/.claude/.ai-dotfiles-manifest.json) are
ever overwritten or removed. Unrelated Claude Code files (settings.json,
settings.local.json, credentials, projects, history, user rules and skills,
etc.) are never modified.

Compatible with Windows PowerShell 5.1 and PowerShell 7+.

.PARAMETER Mode
Copy (default) copies files into the target directory. Symlink creates symbolic
links to this repository; it requires a local clone and, on Windows, Developer
Mode or an elevated prompt.

.PARAMETER Target
Target Claude Code directory. Defaults to ~/.claude.

.PARAMETER DryRun
Show the planned actions without changing anything.

.PARAMETER Uninstall
Remove only the files managed by this repository.

.PARAMETER SourceRoot
Repository root containing the claude/ directory. Defaults to the parent of
this script's directory.

.EXAMPLE
.\install.ps1

.EXAMPLE
.\install.ps1 -Mode Symlink -DryRun

.EXAMPLE
.\install.ps1 -Uninstall
#>
[CmdletBinding()]
param(
    [ValidateSet('Copy', 'Symlink')]
    [string]$Mode = 'Copy',

    [string]$Target,

    [switch]$DryRun,

    [switch]$Uninstall,

    [string]$SourceRoot
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

$script:ToolName = 'ai-dotfiles'
$script:ManifestName = '.ai-dotfiles-manifest.json'

#region Helpers

function Write-Step {
    param(
        [string]$Tag,
        [string]$Message
    )
    Write-Host ("[{0}] {1}" -f $Tag, $Message)
}

function Get-NormalizedDirPath {
    param([string]$Path)

    $resolved = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path)
    $full = [System.IO.Path]::GetFullPath($resolved)
    $root = [System.IO.Path]::GetPathRoot($full)
    if ($full.Length -gt $root.Length) {
        $full = $full.TrimEnd('\', '/')
    }
    return $full
}

function Test-PathEntry {
    param([string]$Path)

    if ([System.IO.File]::Exists($Path) -or [System.IO.Directory]::Exists($Path)) {
        return $true
    }
    # Catch dangling symlinks, which File.Exists/Directory.Exists report as absent.
    try {
        $null = Get-Item -LiteralPath $Path -Force -ErrorAction Stop
        return $true
    } catch {
        return $false
    }
}

function Test-IsSymlink {
    param([string]$Path)

    try {
        $item = Get-Item -LiteralPath $Path -Force -ErrorAction Stop
        return (($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0)
    } catch {
        try {
            $attrs = [System.IO.File]::GetAttributes($Path)
            return (($attrs -band [System.IO.FileAttributes]::ReparsePoint) -ne 0)
        } catch {
            return $false
        }
    }
}

function Get-LinkTargetPath {
    param([string]$Path)

    try {
        $item = Get-Item -LiteralPath $Path -Force -ErrorAction Stop
        if (($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -eq 0) {
            return $null
        }
        $targetProp = $item.PSObject.Properties['Target']
        if ($null -eq $targetProp -or $null -eq $targetProp.Value) {
            return $null
        }
        $value = $targetProp.Value
        if ($value -is [System.Array]) {
            if ($value.Length -eq 0) { return $null }
            $value = $value[0]
        }
        return [string]$value
    } catch {
        return $null
    }
}

function Test-SymlinkPointsTo {
    param(
        [string]$Path,
        [string]$ExpectedTarget
    )

    $target = Get-LinkTargetPath -Path $Path
    if ($null -eq $target) {
        return $false
    }
    if (-not [System.IO.Path]::IsPathRooted($target)) {
        $target = Join-Path (Split-Path -Parent $Path) $target
    }
    try {
        $resolved = [System.IO.Path]::GetFullPath($target) -replace '^\\\\\?\\', ''
        $expected = [System.IO.Path]::GetFullPath($ExpectedTarget)
    } catch {
        return $false
    }
    return [string]::Equals($resolved, $expected, [System.StringComparison]::OrdinalIgnoreCase)
}

function Get-Sha256 {
    param([string]$Path)

    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $stream = [System.IO.File]::OpenRead($Path)
        try {
            $hash = $sha.ComputeHash($stream)
            return ([System.BitConverter]::ToString($hash) -replace '-', '').ToLowerInvariant()
        } finally {
            $stream.Dispose()
        }
    } finally {
        $sha.Dispose()
    }
}

function Remove-FileEntry {
    param([string]$Path)

    if (Test-IsSymlink -Path $Path) {
        # Remove the link itself, never its target.
        if ([System.IO.Directory]::Exists($Path)) {
            [System.IO.Directory]::Delete($Path, $false)
        } else {
            [System.IO.File]::Delete($Path)
        }
    } elseif ([System.IO.Directory]::Exists($Path)) {
        throw ("Refusing to remove directory '{0}'; expected a file or symlink." -f $Path)
    } elseif ([System.IO.File]::Exists($Path)) {
        [System.IO.File]::Delete($Path)
    }
}

function New-BackupPath {
    param([string]$Path)

    $dir = Split-Path -Parent $Path
    $leaf = Split-Path -Leaf $Path
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $candidate = Join-Path $dir ($leaf + '.bak.' + $stamp)
    $n = 1
    while (Test-PathEntry -Path $candidate) {
        $candidate = Join-Path $dir ($leaf + '.bak.' + $stamp + '-' + $n)
        $n++
    }
    return $candidate
}

function Backup-Existing {
    param([string]$Path)

    $backup = New-BackupPath -Path $Path
    if (Test-IsSymlink -Path $Path) {
        if ([System.IO.File]::Exists($Path)) {
            Copy-Item -LiteralPath $Path -Destination $backup -Force
        } else {
            $target = Get-LinkTargetPath -Path $Path
            if (-not $target) { $target = '<unknown>' }
            $note = "dangling symlink originally pointed to: $target`n"
            [System.IO.File]::WriteAllText($backup, $note, (New-Object System.Text.UTF8Encoding($false)))
        }
    } else {
        Copy-Item -LiteralPath $Path -Destination $backup -Force
    }
    return $backup
}

function Remove-EmptyParentDirs {
    param(
        [string]$FilePath,
        [string]$TargetDir
    )

    $sep = [System.IO.Path]::DirectorySeparatorChar
    $rulesDir = [System.IO.Path]::GetFullPath((Join-Path $TargetDir 'rules'))
    $skillsDir = [System.IO.Path]::GetFullPath((Join-Path $TargetDir 'skills'))

    $dir = Split-Path -Parent $FilePath
    while ($dir) {
        $full = [System.IO.Path]::GetFullPath($dir)
        # Never remove rules/ or skills/ themselves, only subdirectories such as skills/<name>.
        if ($full -eq $rulesDir -or $full -eq $skillsDir) { break }
        $inRules = $full.StartsWith($rulesDir + $sep, [System.StringComparison]::OrdinalIgnoreCase)
        $inSkills = $full.StartsWith($skillsDir + $sep, [System.StringComparison]::OrdinalIgnoreCase)
        if (-not ($inRules -or $inSkills)) { break }
        if (-not [System.IO.Directory]::Exists($full)) { break }
        $remaining = @(Get-ChildItem -LiteralPath $full -Force)
        if ($remaining.Count -gt 0) { break }
        [System.IO.Directory]::Delete($full, $false)
        $dir = Split-Path -Parent $full
    }
}

function Resolve-ManagedPath {
    param(
        [string]$TargetDir,
        [string]$Relative
    )

    if ([string]::IsNullOrWhiteSpace($Relative)) {
        throw 'Invalid manifest entry: empty path.'
    }
    if ([System.IO.Path]::IsPathRooted($Relative)) {
        throw ("Invalid manifest entry '{0}': absolute paths are not allowed." -f $Relative)
    }
    $normalized = $Relative.Replace('\', '/')
    if ($normalized.StartsWith('/') -or $normalized -match '(^|/)\.\.(/|$)') {
        throw ("Invalid manifest entry '{0}': path traversal is not allowed." -f $Relative)
    }
    $combined = [System.IO.Path]::GetFullPath((Join-Path $TargetDir $normalized))
    $targetFull = [System.IO.Path]::GetFullPath($TargetDir)
    if (-not $targetFull.EndsWith([System.IO.Path]::DirectorySeparatorChar)) {
        $targetFull += [System.IO.Path]::DirectorySeparatorChar
    }
    if (-not $combined.StartsWith($targetFull, [System.StringComparison]::OrdinalIgnoreCase)) {
        throw ("Invalid manifest entry '{0}': resolves outside the target directory." -f $Relative)
    }
    return $combined
}

function Read-Manifest {
    param([string]$Path)

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        return $null
    }
    try {
        $raw = [System.IO.File]::ReadAllText($Path, [System.Text.Encoding]::UTF8)
        $data = $raw | ConvertFrom-Json
    } catch {
        throw ("Manifest '{0}' is not valid JSON. Refusing to continue; fix or remove the file and re-run." -f $Path)
    }
    $propNames = @()
    if ($null -ne $data) { $propNames = @($data.PSObject.Properties.Name) }
    if (-not ($propNames -contains 'tool') -or [string]$data.tool -ne $script:ToolName) {
        throw ("Manifest '{0}' was not created by {1}. Refusing to continue." -f $Path, $script:ToolName)
    }
    $mode = ''
    if (($propNames -contains 'mode') -and $null -ne $data.mode) {
        $mode = [string]$data.mode
    }
    $managed = @()
    if (($propNames -contains 'managedFiles') -and $null -ne $data.managedFiles) {
        foreach ($entry in @($data.managedFiles)) {
            $managed += [string]$entry
        }
    }
    return [PSCustomObject]@{
        Mode         = $mode
        ManagedFiles = $managed
    }
}

function Write-Manifest {
    param(
        [string]$Path,
        [string]$Mode,
        [string[]]$ManagedFiles
    )

    $toolLine = '  "tool": "' + $script:ToolName + '",'
    $modeLine = '  "mode": "' + $Mode + '",'
    $lines = @(
        '{',
        $toolLine,
        '  "schemaVersion": 1,',
        $modeLine,
        '  "managedFiles": ['
    )
    for ($i = 0; $i -lt $ManagedFiles.Count; $i++) {
        $escaped = $ManagedFiles[$i].Replace('\', '\\').Replace('"', '\"')
        $comma = ''
        if ($i -lt $ManagedFiles.Count - 1) { $comma = ',' }
        $lines += ('    "' + $escaped + '"' + $comma)
    }
    $lines += @('  ]', '}')
    $text = ($lines -join "`n") + "`n"
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($Path, $text, $utf8NoBom)
}

function Get-SourceFiles {
    param([string]$ClaudeDir)

    $claudeFull = [System.IO.Path]::GetFullPath($ClaudeDir)
    $result = @()

    $claudeMd = Join-Path $claudeFull 'CLAUDE.md'
    if (Test-Path -LiteralPath $claudeMd -PathType Leaf) {
        $result += [PSCustomObject]@{ Relative = 'CLAUDE.md'; Source = $claudeMd }
    }

    foreach ($sub in @('rules', 'skills')) {
        $dir = Join-Path $claudeFull $sub
        if (-not (Test-Path -LiteralPath $dir -PathType Container)) { continue }
        $files = Get-ChildItem -LiteralPath $dir -Recurse -File | Sort-Object FullName
        foreach ($file in $files) {
            $rel = $file.FullName.Substring($claudeFull.Length).TrimStart('\', '/').Replace('\', '/')
            $result += [PSCustomObject]@{ Relative = $rel; Source = $file.FullName }
        }
    }
    return $result
}

function Get-FileAction {
    param(
        [string]$Dest,
        [string]$Source,
        [string]$Mode,
        [bool]$IsManaged
    )

    if (-not (Test-PathEntry -Path $Dest)) {
        return 'create'
    }
    $isLink = Test-IsSymlink -Path $Dest
    if ([System.IO.Directory]::Exists($Dest) -and -not $isLink) {
        throw ("Cannot install '{0}': a directory exists at that path." -f $Dest)
    }
    $pointsToSource = $false
    if ($isLink) {
        $pointsToSource = Test-SymlinkPointsTo -Path $Dest -ExpectedTarget $Source
    }

    if ($Mode -eq 'Symlink') {
        if ($isLink -and $pointsToSource) { return 'unchanged' }
        if ($IsManaged -or $pointsToSource) { return 'update' }
        return 'backup-and-create'
    }

    # Copy mode
    if ($isLink) {
        if ($IsManaged -or $pointsToSource) { return 'update' }
        return 'backup-and-create'
    }
    if ((Get-Sha256 -Path $Dest) -eq (Get-Sha256 -Path $Source)) {
        return 'unchanged'
    }
    if ($IsManaged) { return 'update' }
    return 'backup-and-create'
}

function Test-CanCreateSymlink {
    $probeRoot = Join-Path ([System.IO.Path]::GetTempPath()) ('ai-dotfiles-linktest-' + [System.Guid]::NewGuid().ToString('N'))
    try {
        [void][System.IO.Directory]::CreateDirectory($probeRoot)
        $probeSrc = Join-Path $probeRoot 'source.txt'
        $probeLink = Join-Path $probeRoot 'link.txt'
        [System.IO.File]::WriteAllText($probeSrc, 'probe')
        try {
            $null = New-Item -ItemType SymbolicLink -Path $probeLink -Target $probeSrc -ErrorAction Stop
            return (Test-IsSymlink -Path $probeLink)
        } catch {
            return $false
        }
    } finally {
        Remove-Item -LiteralPath $probeRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}

#endregion Helpers

# --- Resolve target ---------------------------------------------------------
$targetInput = $Target
if ([string]::IsNullOrWhiteSpace($targetInput)) {
    $homeDir = $HOME
    if (-not $homeDir) {
        $homeDir = [System.Environment]::GetFolderPath('UserProfile')
    }
    $targetInput = Join-Path $homeDir '.claude'
}
$targetFull = Get-NormalizedDirPath -Path $targetInput
$manifestPath = Join-Path $targetFull $script:ManifestName

if ([System.IO.File]::Exists($targetFull)) {
    throw ("Target '{0}' is a file, not a directory." -f $targetFull)
}

# --- Uninstall --------------------------------------------------------------
if ($Uninstall) {
    $manifest = Read-Manifest -Path $manifestPath
    if ($null -eq $manifest) {
        Write-Host ("No manifest found at {0}. Nothing to uninstall." -f $manifestPath)
        return
    }
    # Validate every manifest entry before removing anything.
    $entries = @()
    foreach ($rel in @($manifest.ManagedFiles)) {
        $full = Resolve-ManagedPath -TargetDir $targetFull -Relative $rel
        $entries += [PSCustomObject]@{ Relative = $rel; Full = $full }
    }

    $removed = 0
    foreach ($entry in $entries) {
        if (Test-PathEntry -Path $entry.Full) {
            if ($DryRun) {
                Write-Step -Tag 'dry-run' -Message ('remove ' + $entry.Relative)
            } else {
                Remove-FileEntry -Path $entry.Full
                Remove-EmptyParentDirs -FilePath $entry.Full -TargetDir $targetFull
                Write-Step -Tag 'remove' -Message $entry.Relative
            }
            $removed++
        }
    }

    if ($DryRun) {
        Write-Step -Tag 'dry-run' -Message ('remove ' + $script:ManifestName)
        Write-Host 'Dry run complete. No changes were made.'
    } else {
        [System.IO.File]::Delete($manifestPath)
        Write-Step -Tag 'remove' -Message $script:ManifestName
        Write-Host ("Uninstalled {0} managed file(s) from {1}." -f $removed, $targetFull)
    }
    return
}

# --- Install / update -------------------------------------------------------
$sourceInput = $SourceRoot
if ([string]::IsNullOrWhiteSpace($sourceInput) -and $PSScriptRoot) {
    $sourceInput = Split-Path -Parent $PSScriptRoot
}
if ([string]::IsNullOrWhiteSpace($sourceInput)) {
    throw 'Cannot determine the repository location. Run this script from a clone of the ai-dotfiles repository.'
}
$sourceRootFull = Get-NormalizedDirPath -Path $sourceInput
$claudeDir = Join-Path $sourceRootFull 'claude'
$sourceClaudeMd = Join-Path $claudeDir 'CLAUDE.md'
if (-not (Test-Path -LiteralPath $sourceClaudeMd -PathType Leaf)) {
    throw ("Cannot find '{0}'. Run this script from a clone of the ai-dotfiles repository (or use install.ps1 / install.sh)." -f $sourceClaudeMd)
}

$sourceFiles = @(Get-SourceFiles -ClaudeDir $claudeDir)
if ($sourceFiles.Count -eq 0) {
    throw ("No source files found under '{0}'." -f $claudeDir)
}

$oldManifest = Read-Manifest -Path $manifestPath
$oldManaged = @()
if ($null -ne $oldManifest) {
    $oldManaged = @($oldManifest.ManagedFiles)
    foreach ($rel in $oldManaged) {
        $null = Resolve-ManagedPath -TargetDir $targetFull -Relative $rel
    }
}

$modeValue = $Mode.ToLowerInvariant()

if ($Mode -eq 'Symlink' -and -not $DryRun) {
    if (-not (Test-CanCreateSymlink)) {
        throw 'Symlink mode requires permission to create symbolic links. On Windows, enable Developer Mode or run as Administrator, or use -Mode Copy. On Linux/macOS, check filesystem permissions.'
    }
}

Write-Host 'ai-dotfiles - Claude Code installer'
Write-Host ("  source : {0}" -f $sourceRootFull)
Write-Host ("  target : {0}" -f $targetFull)
Write-Host ("  mode   : {0}" -f $modeValue)
if ($DryRun) { Write-Host '  dry-run: yes' } else { Write-Host '  dry-run: no' }

if (-not $DryRun) {
    if (-not (Test-Path -LiteralPath $targetFull -PathType Container)) {
        [void][System.IO.Directory]::CreateDirectory($targetFull)
    }
}

$created = 0
$updated = 0
$unchanged = 0
$backedUp = 0
$removed = 0
$newManaged = New-Object 'System.Collections.Generic.List[string]'

foreach ($entry in $sourceFiles) {
    $rel = $entry.Relative
    $src = $entry.Source
    $dest = Join-Path $targetFull $rel
    $parent = Split-Path -Parent $dest
    $isManaged = ($oldManaged -contains $rel)

    $action = Get-FileAction -Dest $dest -Source $src -Mode $Mode -IsManaged $isManaged
    $newManaged.Add($rel)

    if ($action -eq 'unchanged') {
        if ($DryRun) {
            Write-Step -Tag 'dry-run' -Message ('unchanged ' + $rel)
        } else {
            Write-Step -Tag 'unchanged' -Message $rel
        }
        $unchanged++
        continue
    }

    if ($DryRun) {
        if ($action -eq 'backup-and-create') {
            $plannedBackup = New-BackupPath -Path $dest
            Write-Step -Tag 'dry-run' -Message ('backup {0} -> {1}' -f $rel, (Split-Path -Leaf $plannedBackup))
        }
        if ($action -eq 'update') {
            Write-Step -Tag 'dry-run' -Message ('update ' + $rel)
        } else {
            Write-Step -Tag 'dry-run' -Message ('create ' + $rel)
        }
        continue
    }

    if (-not (Test-Path -LiteralPath $parent -PathType Container)) {
        [void][System.IO.Directory]::CreateDirectory($parent)
    }

    if ($action -eq 'backup-and-create') {
        $backup = Backup-Existing -Path $dest
        Write-Step -Tag 'backup' -Message ('{0} -> {1}' -f $rel, (Split-Path -Leaf $backup))
        $backedUp++
        Remove-FileEntry -Path $dest
        Write-Step -Tag 'create' -Message $rel
        $created++
    } elseif ($action -eq 'update') {
        Remove-FileEntry -Path $dest
        Write-Step -Tag 'update' -Message $rel
        $updated++
    } else {
        Write-Step -Tag 'create' -Message $rel
        $created++
    }

    if ($Mode -eq 'Symlink') {
        try {
            $null = New-Item -ItemType SymbolicLink -Path $dest -Target $src -ErrorAction Stop
        } catch {
            throw ("Failed to create symbolic link '{0}': {1}" -f $dest, $_.Exception.Message)
        }
    } else {
        Copy-Item -LiteralPath $src -Destination $dest -Force
    }
}

# Remove files that were managed by a previous run but no longer exist in the repository.
foreach ($rel in $oldManaged) {
    if ($newManaged.Contains($rel)) { continue }
    $dest = Resolve-ManagedPath -TargetDir $targetFull -Relative $rel
    if (-not (Test-PathEntry -Path $dest)) { continue }
    if ($DryRun) {
        Write-Step -Tag 'dry-run' -Message ('remove ' + $rel)
    } else {
        Remove-FileEntry -Path $dest
        Remove-EmptyParentDirs -FilePath $dest -TargetDir $targetFull
        Write-Step -Tag 'remove' -Message ($rel + ' (no longer in repository)')
    }
    $removed++
}

if ($DryRun) {
    Write-Step -Tag 'dry-run' -Message ('write manifest ' + $script:ManifestName)
    Write-Host ("Dry run complete. {0} file(s) would be managed." -f $newManaged.Count)
} else {
    Write-Manifest -Path $manifestPath -Mode $modeValue -ManagedFiles $newManaged.ToArray()
    Write-Step -Tag 'manifest' -Message ('{0} ({1} managed files)' -f $script:ManifestName, $newManaged.Count)
    Write-Host ("Done. {0} created, {1} updated, {2} unchanged, {3} backed up, {4} removed." -f $created, $updated, $unchanged, $backedUp, $removed)
}
