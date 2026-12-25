# Manage-CampaignFiles.ps1
# Script to manage source/deploy workflow for Battlezone 98 Redux: Campaign Reimagined
# The repo root is canonical source. Development deploy/sync targets the GOG
# working copy only. Steam is verified only after a Workshop upload/download.
$ScriptDir = $PSScriptRoot
$RepoRoot = $ScriptDir

Set-Location $RepoRoot

$SourceDir = $RepoRoot
$CurrentDir = $RepoRoot
$CampaignModId = "3686673790"
$WorkshopAppId = "301650"
$WorkshopPublishedFileId = "3686673790"
$WorkshopLocalRoot = Join-Path $RepoRoot "Local\Workshop"
# Explicit portability overrides may use either layout. Automatic local
# deployment uses the exact GOG testing path below and never falls back to a
# Steam install or Steam's subscribed Workshop download cache.
$RuntimeModParentDirNames = @("mods", "packaged_mods")
$DefaultTestingGameRoot = "C:\Program Files (x86)\GOG Galaxy\Games\Battlezone 98 Redux"
$DefaultTestingRuntimeDir = Join-Path $DefaultTestingGameRoot "mods\$CampaignModId"

# ---------------------------------------------------------------- elevation --
#
# Only live-install operations touch the game folder at all; Workshop builds and
# uploads use an isolated staging directory and must never raise a UAC prompt.
#
# Those that do touch it still only need elevation when the destination is
# actually write-protected, which it usually is not. Both storefronts open their
# game folders to ordinary users on purpose -- GOG Galaxy stamps
# Everyone:(OI)(CI)(F) on the install and Steam grants BUILTIN\Users:(F) --
# because games have always written configs and saves beside themselves. Being
# under Program Files is not the same as needing an administrator; only the
# DEFAULT ACL is, and neither of these has it.
#
# Elevating anyway is not free. Start-Process -Verb RunAs opens a NEW console,
# so the deploy's output, its exit code and its post-deploy verify verdict all
# land somewhere the caller cannot see -- which is why a cancelled prompt and a
# clean run have always looked identical from the shell that started them.
#
# So probe, and elevate only when the probe fails. The probe fails safe: any
# error at all, including a path this script resolved wrongly, means elevate.
$requestedAction = if ($args.Count -gt 0) { [string]$args[0] } else { "" }
$ShowShippingDetails = $args -contains "-verbose"
$elevatedActions = @("", "-deploy", "-deploy-files", "-fromsource", "-release")
$requiresElevation = $elevatedActions -contains $requestedAction.ToLowerInvariant()

function Test-DeployTargetWritable([string]$targetPath) {
    if (-not $targetPath) { return $true }

    # Walk up to the nearest directory that exists. A destination that is not
    # there yet gets created by the deploy, so what matters is whether we can
    # write to the closest ancestor that does exist.
    $probeDir = $targetPath
    while ($probeDir -and -not (Test-Path -LiteralPath $probeDir -PathType Container)) {
        $parent = Split-Path $probeDir -Parent
        if (-not $parent -or $parent -eq $probeDir) { return $false }
        $probeDir = $parent
    }
    if (-not $probeDir) { return $false }

    # An actual write. Effective access through group membership, inherited
    # ACEs, deny entries and read-only attributes is not something an ACL
    # reading can be trusted to reproduce.
    $probeFile = Join-Path $probeDir (".bzr-write-probe-" + [Guid]::NewGuid().ToString("N"))
    try {
        [System.IO.File]::WriteAllText($probeFile, "")
        Remove-Item -LiteralPath $probeFile -Force -ErrorAction SilentlyContinue
        return $true
    } catch {
        return $false
    }
}

if ($requiresElevation) {
    $probeGameRoot = if ($env:BZR_BATTLEZONE_ROOT) { $env:BZR_BATTLEZONE_ROOT } else { $DefaultTestingGameRoot }
    $probeTargets = [System.Collections.Generic.List[string]]::new()
    if ($requestedAction -eq '-deploy-files') {
        $contentTarget = if ($env:BZR_CAMPAIGN_RUNTIME_DIR) { $env:BZR_CAMPAIGN_RUNTIME_DIR }
            elseif ($env:BZR_CAMPAIGN_ADDON_DIR) { $env:BZR_CAMPAIGN_ADDON_DIR }
            else { Join-Path $probeGameRoot "mods\$CampaignModId" }
        [void]$probeTargets.Add($contentTarget)
    }
    else {
        [void]$probeTargets.Add($probeGameRoot)
        foreach ($parentDir in $RuntimeModParentDirNames) {
            [void]$probeTargets.Add((Join-Path $probeGameRoot $parentDir))
        }
    }
    if ($env:BZR_CAMPAIGN_RUNTIME_DIR) { [void]$probeTargets.Add($env:BZR_CAMPAIGN_RUNTIME_DIR) }
    if ($env:BZR_CAMPAIGN_ADDON_DIR) { [void]$probeTargets.Add($env:BZR_CAMPAIGN_ADDON_DIR) }

    # Every target, not the first one that answers. A deploy able to write the
    # mod folder but not the game root would install half of itself and then
    # report success, which is the exact failure -deploy now verifies against.
    $requiresElevation = $false
    foreach ($probeTarget in $probeTargets) {
        if (-not (Test-DeployTargetWritable $probeTarget)) {
            $requiresElevation = $true
            Write-Host "Elevating: '$probeTarget' is not writable by this account." -ForegroundColor DarkGray
            break
        }
    }
}

if ($requiresElevation -and
    -not ([Security.Principal.WindowsPrincipal] [Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole] "Administrator")) {
    $arguments = "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`""
    if ($args) { $arguments += " $args" }
    Start-Process powershell -Verb RunAs -ArgumentList $arguments
    Exit
}
$StructuredRuntimeDirs = @(
    "flags",
    "OverlayFont",
    "chunkMeshes",
    "openshim",
    "BZ_ASSETS_CORE",
    "OpenShimPayload"
)
# Authoring-only trees. These are development inputs -- CI definitions, the
# scripts that generate assets, and the shipping lock itself -- not mod content.
$SourceExcludedRelativePaths = @(
    ".git",
    ".github",
    # Local agent notes and settings; never mod content.
    ".claude",
    # Legacy byte-identical copies; OpenShimPayload\ui is the runtime source.
    "Assets\CustomWidgets",
    # OpenShim generates most chunk meshes at runtime, but CR ships its own chunklet
    # payload (top-level chunkMeshes\, built by Tools\Assets\Build-ChunkVariations.py).
    # The old Assets\chunkMeshes trees stay excluded so they are never shipped.
    "Assets\chunkMeshes",
    "Assets\chunkMeshes_capped",
    # Repository branding (the GitHub repo icon), not runtime mod content.
    "branding",
    "Docs",
    "Local",
    "References",
    "Shipping",
    # Engine-mock fixtures are repository validation, not runtime missions.
    "Tests",
    "Tools"
)
$SourceExcludedRootFiles = @(
    # Build inputs and faithful-port test fixtures kept in the repo but never shipped:
    # their stock names shadow the Chronology campaign maps (#746).
    "Missions\misn16b.bzn",
    "Missions\misns4.bzn",
    "Missions\misns6.bzn",
    "Scripts\misns4.lua",
    "Scripts\misns6.lua",
    ".gitignore",
    ".gitattributes",
    "AGENTS.md",
    "CLAUDE.md",
    "CHANGELOG.md",
    "Config\net.ini",
    "LICENSE.md",
    "Manage-CampaignFiles.ps1",
    "NOTICE.md",
    "Open_Community_Patch_rel.svg",  # README logo, not game content
    # Runtime copies can be left at the repository root by older deploy flows.
    # InstallerPayload/Bin are authoritative; ignoring these avoids collisions
    # when rebuilding the shipping lock from a working tree with legacy files.
    "openshim_net.ini.payload",
    "openshim_patches.json.payload",
    "openshim_early_addresses.ini.payload",
    "README.md",
    "winmm.dll",
    "workshop_build.vdf",
    "workshop.config.json",
    "workshop.config.example.json"
)

function Is-PreservedRuntimeRelativePath($relativePath) {
    if (-not $relativePath) {
        return $false
    }

    $normalized = $relativePath -replace '/', '\'
    $leafName = [System.IO.Path]::GetFileName($normalized)

    if ($normalized.Equals("bzfile_replace_helper.exe", [System.StringComparison]::OrdinalIgnoreCase) -or
        $normalized.Equals("bzfile_replace_helper.pdb", [System.StringComparison]::OrdinalIgnoreCase)) {
        return $true
    }

    # bzloader.log: written into the Steam Workshop copy when bzfile_replace_helper.exe runs from there.
    if ($normalized.Equals("bzloader.log", [System.StringComparison]::OrdinalIgnoreCase) -or
        $leafName.Equals("winmm.dll.pending", [System.StringComparison]::OrdinalIgnoreCase) -or
        $leafName.EndsWith("_replace.log", [System.StringComparison]::OrdinalIgnoreCase)) {
        return $true
    }

    if ($leafName.StartsWith("openshim_suite_", [System.StringComparison]::OrdinalIgnoreCase) -and
        $leafName.Contains(".pending.")) {
        return $true
    }

    if ($normalized.StartsWith("OverlayFont\", [System.StringComparison]::OrdinalIgnoreCase)) {
        $overlayRelative = $normalized.Substring("OverlayFont\".Length)
        if ($overlayRelative.Contains("\")) {
            return $true
        }
    }

    return $false
}


# Global error trap to keep window open on crash
trap {
    Write-Error $_
    if ($requestedAction -eq "") { Read-Host "An error occurred. Press Enter to exit..." }
    exit 1
}

function Get-RuntimeModDirCandidates {
    $candidates = [System.Collections.Generic.List[string]]::new()

    $explicitRuntime = Resolve-PathIfRelative $env:BZR_CAMPAIGN_RUNTIME_DIR
    if ($explicitRuntime) {
        [void]$candidates.Add($explicitRuntime)
    }

    # Backward compatibility with the old environment variable name.
    $explicitAddon = Resolve-PathIfRelative $env:BZR_CAMPAIGN_ADDON_DIR
    if ($explicitAddon) {
        [void]$candidates.Add($explicitAddon)
    }

    $explicitGameRoot = Resolve-PathIfRelative $env:BZR_BATTLEZONE_ROOT
    if ($explicitGameRoot) {
        foreach ($parentDir in $RuntimeModParentDirNames) {
            [void]$candidates.Add((Join-Path $explicitGameRoot "$parentDir\$CampaignModId"))
        }
    }

    [void]$candidates.Add($DefaultTestingRuntimeDir)

    $candidates | Where-Object { $_ } | Select-Object -Unique
}

function Resolve-RuntimeModDir {
    foreach ($candidate in Get-RuntimeModDirCandidates) {
        if (Test-Path $candidate) {
            return $candidate
        }
    }

    return $null
}

function Ensure-RuntimeModDir {
    $existing = Resolve-RuntimeModDir
    if ($existing) {
        return $existing
    }

    foreach ($candidate in Get-RuntimeModDirCandidates) {
        $parent = Split-Path $candidate -Parent
        if (Test-Path $parent) {
            New-Item -ItemType Directory -Path $candidate -Force | Out-Null
            return $candidate
        }
    }

    Write-Warning "No GOG testing runtime could be resolved. Expected '$DefaultTestingRuntimeDir'. Set BZR_CAMPAIGN_RUNTIME_DIR only for an intentional non-Steam override."
    return $null
}

function Get-ManagedFlatFiles($pathValue) {
    if (-not (Test-Path $pathValue)) {
        return @()
    }

    Get-ChildItem -Path $pathValue -File -ErrorAction SilentlyContinue | Where-Object {
        $_.Name -ne "desktop.ini" -and
        $_.Name -ne "thumbs.db" -and
        -not $_.Name.StartsWith(".")
    }
}

function Get-StructuredRuntimeFiles($pathValue) {
    if (-not (Test-Path $pathValue)) {
        return @()
    }

    foreach ($dirName in $StructuredRuntimeDirs) {
        $dirPath = Join-Path $pathValue $dirName
        if (Test-Path $dirPath) {
            Get-ChildItem -Path $dirPath -Recurse -File -ErrorAction SilentlyContinue | Where-Object {
                $_.Name -ne "desktop.ini" -and
                $_.Name -ne "thumbs.db" -and
                -not $_.Name.StartsWith(".")
            }
        }
    }
}

function Get-RelativePathFromBase($basePath, $fullPath) {
    $resolvedBase = (Resolve-Path $basePath).Path
    if ($fullPath.StartsWith($resolvedBase, [System.StringComparison]::OrdinalIgnoreCase)) {
        return $fullPath.Substring($resolvedBase.Length).TrimStart('\')
    }

    return $null
}

function Is-StructuredRuntimeRelativePath($relativePath) {
    foreach ($dirName in $StructuredRuntimeDirs) {
        if ($relativePath.Equals($dirName, [System.StringComparison]::OrdinalIgnoreCase) -or
            $relativePath.StartsWith($dirName + "\", [System.StringComparison]::OrdinalIgnoreCase)) {
            return $true
        }
    }

    return $false
}

function TryMapSourceRelativePathToRuntimeRelativePath($sourceRelativePath) {
    if (-not $sourceRelativePath) {
        return $null
    }

    $normalized = $sourceRelativePath -replace '/', '\'

    if (Is-StructuredRuntimeRelativePath $normalized) {
        return $normalized
    }

    return $null
}

function TryMapRuntimeRelativePathToSourceRelativePath($runtimeRelativePath) {
    if (-not $runtimeRelativePath) {
        return $null
    }

    $normalized = $runtimeRelativePath -replace '/', '\'
    if (Is-StructuredRuntimeRelativePath $normalized) {
        return $normalized
    }

    return $null
}

function Is-ExcludedSourceRelativePath($relativePath) {
    if (-not $relativePath) {
        return $false
    }

    $leafName = [System.IO.Path]::GetFileName($relativePath)
    if ($leafName -match '(?i)\.bak(?:[._-]|$)|\.pending(?:\.|$)|\.previous$') {
        return $true
    }

    foreach ($dirName in $SourceExcludedRelativePaths) {
        if ($relativePath.Equals($dirName, [System.StringComparison]::OrdinalIgnoreCase) -or
            $relativePath.StartsWith($dirName + "\", [System.StringComparison]::OrdinalIgnoreCase)) {
            return $true
        }
    }

    foreach ($fileName in $SourceExcludedRootFiles) {
        if ($relativePath.Equals($fileName, [System.StringComparison]::OrdinalIgnoreCase)) {
            return $true
        }
    }

    return $false
}

# The committed copy of every shipping binary under Bin\ is authoritative (only
# -refresh-natives rewrites it). A runtime copy must never sync back over it,
# and a deploy must always push it out.
$SourceAuthoritativeFlatFileNames = @(
    "winmm.dll",
    "exu.dll",
    "bzfile.dll",
    "bzfile_replace_helper.exe"
)

function Is-SourceAuthoritativeFlatFile($fileName) {
    if (-not $fileName) {
        return $false
    }

    foreach ($authoritativeName in $SourceAuthoritativeFlatFileNames) {
        if ($fileName.Equals($authoritativeName, [System.StringComparison]::OrdinalIgnoreCase)) {
            return $true
        }
    }

    return $false
}

function Get-Sha256Hex($path) {
    if (-not (Test-Path $path)) {
        return $null
    }

    try {
        return (Get-FileHash -Algorithm SHA256 -LiteralPath $path).Hash.ToLowerInvariant()
    }
    catch {
        Write-Warning "Hash check failed for '$path': $_"
        return $null
    }
}

function Test-FilesMatchByHash($leftPath, $rightPath) {
    $leftHash = Get-Sha256Hex $leftPath
    $rightHash = Get-Sha256Hex $rightPath

    if ($leftHash -and $rightHash) {
        return $leftHash -eq $rightHash
    }

    return $null
}

# Every file in the repo that deploy *could* ship. This is a candidate set, not
# the shipping set: what actually ships is the intersection with the shipping
# lock (see Get-ShippingLock). Committing a file no longer puts it in players'
# installs by itself.
function Get-ManagedSourceFilesUnfiltered {
    if (-not (Test-Path $SourceDir)) {
        return @()
    }

    Get-ChildItem -Path $SourceDir -Recurse -File | Where-Object {
        $relativePath = Get-RelativePathFromBase $SourceDir $_.FullName
        -not (Is-ExcludedSourceRelativePath $relativePath) -and
        $_.Extension -ne ".pdb"
    }
}

$ShippingLockRelativePath = "Shipping\shipping.lock.json"

function Get-ShippingLockPath {
    return (Join-Path $SourceDir $ShippingLockRelativePath)
}

# The shipping lock is the explicit list of what this mod installs. It records
# membership only -- source path and the runtime path it lands on -- never
# content hashes, so editing a texture or a mission script needs no ceremony.
# Adding or removing a *file* does, and shows up as a reviewable diff. That is
# the whole point: an unrelated commit cannot quietly grow the install.
function Get-ShippingLock {
    $lockPath = Get-ShippingLockPath
    if (-not (Test-Path -LiteralPath $lockPath)) {
        return $null
    }

    try {
        $raw = Get-Content -LiteralPath $lockPath -Raw -Encoding UTF8 | ConvertFrom-Json
    }
    catch {
        throw "Shipping lock '$lockPath' is unreadable: $_"
    }

    $bySource = @{}
    foreach ($entry in @($raw.files)) {
        $bySource[$entry.source] = $entry.runtime
    }

    return [pscustomobject]@{
        Path     = $lockPath
        BySource = $bySource
        Count    = $bySource.Count
    }
}

# Resolve the candidate set against the lock and report the ways they disagree.
# Unblessed files are skipped rather than shipped, and files the lock names but
# the repo no longer has are called out instead of silently vanishing.
function Resolve-ShippingSet {
    $candidates = @(Get-ManagedSourceFilesUnfiltered)
    $lock = Get-ShippingLock

    if (-not $lock) {
        return [pscustomobject]@{
            Files = $candidates; Unblessed = @(); Missing = @(); HasLock = $false
        }
    }

    $shipped = New-Object System.Collections.Generic.List[object]
    $unblessed = New-Object System.Collections.Generic.List[string]
    $seen = @{}

    foreach ($file in $candidates) {
        $relativePath = Get-RelativePathFromBase $SourceDir $file.FullName
        if ($lock.BySource.ContainsKey($relativePath)) {
            $shipped.Add($file)
            $seen[$relativePath] = $true
        }
        else {
            $unblessed.Add($relativePath)
        }
    }

    $missing = New-Object System.Collections.Generic.List[string]
    foreach ($relativePath in $lock.BySource.Keys) {
        if (-not $seen.ContainsKey($relativePath)) {
            $missing.Add($relativePath)
        }
    }

    return [pscustomobject]@{
        Files     = $shipped.ToArray()
        Unblessed = ($unblessed | Sort-Object)
        Missing   = ($missing | Sort-Object)
        HasLock   = $true
    }
}

function Write-ShippingSetReport($resolved) {
    if (-not $resolved.HasLock) {
        Write-Host ("No shipping lock at $ShippingLockRelativePath - shipping every candidate file. " +
            "Run -bless to create one.") -ForegroundColor Yellow
        return
    }

    if ($resolved.Unblessed.Count -gt 0) {
        Write-Host ""
        Write-Host ("NOT SHIPPED - $($resolved.Unblessed.Count) file(s) are in the repo but not in " +
            "the shipping lock:") -ForegroundColor Yellow
        if ($ShowShippingDetails) {
            foreach ($relativePath in $resolved.Unblessed) {
                Write-Host "    $relativePath" -ForegroundColor DarkYellow
            }
        }
        else {
            Write-Host "  File list hidden; add -verbose to show it." -ForegroundColor DarkGray
        }
        Write-Host "  Review them, then run -bless to add them to the lock." -ForegroundColor Yellow
    }

    if ($resolved.Missing.Count -gt 0) {
        Write-Host ""
        Write-Host ("LOCKED BUT ABSENT - $($resolved.Missing.Count) file(s) are in the shipping lock " +
            "but not in the repo:") -ForegroundColor Red
        foreach ($relativePath in $resolved.Missing) {
            Write-Host "    $relativePath" -ForegroundColor Red
        }
        Write-Host "  Restore them, or run -bless to drop them from the lock." -ForegroundColor Red
    }
}

function Get-ManagedSourceFiles {
    $resolved = Resolve-ShippingSet
    Write-ShippingSetReport $resolved
    return $resolved.Files
}

function Get-DeployRelativePathFromSourcePath($sourceFileFullName) {
    $sourceRelativePath = Get-RelativePathFromBase $SourceDir $sourceFileFullName
    $mappedRuntimeRelativePath = TryMapSourceRelativePathToRuntimeRelativePath $sourceRelativePath
    if ($mappedRuntimeRelativePath) {
        return $mappedRuntimeRelativePath
    }

    return [System.IO.Path]::GetFileName($sourceFileFullName)
}

function Get-DeployRelativePathsFromSourcePath($sourceFileFullName) {
    return @(Get-DeployRelativePathFromSourcePath $sourceFileFullName)
}

# A build output older than this is probably not the build being shipped. This
# only warns: bzfile in particular can legitimately go months without a rebuild.
$ShippingBinaryStaleWarningDays = 120

function Resolve-SiblingRepoRoot($environmentVariableName, $defaultRelativePath) {
    $configuredPath = [Environment]::GetEnvironmentVariable($environmentVariableName)
    if ($configuredPath) {
        return Resolve-PathIfRelative $configuredPath
    }

    return Join-Path ([Environment]::GetFolderPath("MyDocuments")) $defaultRelativePath
}

function Assert-NativeMissionText {
    foreach ($file in @(Get-ManagedSourceFiles | Where-Object Extension -eq '.bzn')) {
        $text = [System.IO.File]::ReadAllText($file.FullName)
        # Binary saves share the text version header. Their typed payload may
        # contain arbitrary 0x0A bytes; only binarySave=false is a text BZN.
        $isTextSave = $text -match '\Aversion \[1\] =\r?\n\d+\r?\nbinarySave \[1\] =\r?\nfalse\r?\n'
        if ($isTextSave -and $text -match '(?<!\r)\n') {
            throw "Text BZN '$($file.FullName)' has a bare LF. Normalize every line to CRLF before deployment or staging; the native game reader can fail or terminate on mixed endings."
        }
    }
}

# The six binaries Campaign Reimagined ships, and the sibling build output each
# one comes from. Bin\ is a cache of these outputs, never an independent source.
function Get-ShippingBinaryPlan {
    $definitions = @(
        @{ Project = "OpenShim"; Variable = "BZR_OPENSHIM_REPO"; Default = "GIT\BZR-OpenShim"; BuildRelativePath = "bin\Release\winmm.dll" },
        @{ Project = "OpenShim"; Variable = "BZR_OPENSHIM_REPO"; Default = "GIT\BZR-OpenShim"; BuildRelativePath = "bin\Release\bzloader.dll" },
        @{ Project = "OpenShim"; Variable = "BZR_OPENSHIM_REPO"; Default = "GIT\BZR-OpenShim"; BuildRelativePath = "bin\Release\plugins\openshim.dll" },
        @{ Project = "EXU"; Variable = "BZR_EXU_REPO"; Default = "GIT\ExtraUtilities"; BuildRelativePath = "Release\exu.dll" },
        @{ Project = "bzfile"; Variable = "BZR_BZFILE_REPO"; Default = "GIT\bzfile"; BuildRelativePath = "Release\bzfile.dll" },
        @{ Project = "bzfile"; Variable = "BZR_BZFILE_REPO"; Default = "GIT\bzfile"; BuildRelativePath = "Release\bzfile_replace_helper.exe" }
    )

    return @($definitions | ForEach-Object {
        $repoRoot = Resolve-SiblingRepoRoot $_.Variable $_.Default
        $buildPath = Join-Path $repoRoot $_.BuildRelativePath
        $fileName = [System.IO.Path]::GetFileName($buildPath)
        $bundledPath = Join-Path $SourceDir (Join-Path "Bin" $fileName)

        [pscustomobject]@{
            Project = $_.Project
            EnvironmentVariable = $_.Variable
            RepoRoot = $repoRoot
            FileName = $fileName
            BuildPath = $buildPath
            BundledPath = $bundledPath
            SymbolBuildPath = [System.IO.Path]::ChangeExtension($buildPath, ".pdb")
            SymbolBundledPath = [System.IO.Path]::ChangeExtension($bundledPath, ".pdb")
        }
    })
}

function Copy-BundledFileIfDifferent($sourcePath, $destinationPath, $description) {
    $needsCopy = -not (Test-Path -LiteralPath $destinationPath)
    if (-not $needsCopy) {
        $needsCopy = (Get-FileHash -LiteralPath $sourcePath -Algorithm SHA256).Hash -ne
            (Get-FileHash -LiteralPath $destinationPath -Algorithm SHA256).Hash
    }
    if (-not $needsCopy) {
        return $false
    }

    [System.IO.Directory]::CreateDirectory((Split-Path $destinationPath -Parent)) | Out-Null
    [System.IO.File]::Copy($sourcePath, $destinationPath, $true)
    Write-Host "Refreshed bundled $description from $sourcePath" -ForegroundColor Yellow
    return $true
}

function Sync-ShippingBinaries {
    Assert-NativeMissionText
    $plan = Get-ShippingBinaryPlan

    # Fail before copying anything, so a half-refreshed Bin\ is never left behind.
    foreach ($binary in $plan) {
        if (-not (Test-Path -LiteralPath $binary.BuildPath)) {
            throw ("Cannot refresh bundled '$($binary.FileName)' because the $($binary.Project) build " +
                "output '$($binary.BuildPath)' does not exist. Build $($binary.Project), or point " +
                "`$env:$($binary.EnvironmentVariable) at the repository that produces it.")
        }
    }

    foreach ($binary in $plan) {
        [void](Copy-BundledFileIfDifferent `
            $binary.BuildPath $binary.BundledPath "$($binary.Project) $($binary.FileName)")

        # Bin\*.pdb never reaches the Workshop payload, but a .pdb that does not
        # describe the .dll beside it misleads every later crash symbolization.
        if (Test-Path -LiteralPath $binary.SymbolBundledPath) {
            if (-not (Test-Path -LiteralPath $binary.SymbolBuildPath)) {
                throw ("Bundled symbols '$($binary.SymbolBundledPath)' cannot be matched to the current " +
                    "$($binary.Project) build because '$($binary.SymbolBuildPath)' does not exist.")
            }

            [void](Copy-BundledFileIfDifferent `
                $binary.SymbolBuildPath $binary.SymbolBundledPath `
                "$($binary.Project) symbols for $($binary.FileName)")
        }

        $buildAgeDays = ([DateTime]::Now - (Get-Item -LiteralPath $binary.BuildPath).LastWriteTime).TotalDays
        if ($buildAgeDays -gt $ShippingBinaryStaleWarningDays) {
            Write-Warning ("$($binary.Project) build output '$($binary.BuildPath)' is " +
                "$([int]$buildAgeDays) days old; confirm it is the build you intend to ship.")
        }
    }

    return $plan
}

# Proves the staged payload carries exactly the committed Bin\ natives, and that
# Scripts\OpenShimManifest.lua attests those same bytes. Bin\ and the manifest are
# committed together (pinned by openshim\OPENSHIM_PIN.txt); only -refresh-natives
# changes them, so staging never silently swaps in a sibling build.
function Assert-StagedShippingBinaries($contentFolder) {
    $manifestPath = Join-Path $contentFolder "OpenShimManifest.lua"
    if (-not (Test-Path -LiteralPath $manifestPath)) {
        throw "Workshop staging is missing OpenShimManifest.lua."
    }
    $manifestText = Get-Content -Raw -LiteralPath $manifestPath
    $manifestKeys = @{
        "winmm.dll" = "winmm"
        "bzloader.dll" = "loader"
        "openshim.dll" = "plugin"
        "bzfile_replace_helper.exe" = "helper"
    }

    foreach ($fileName in @("winmm.dll", "bzloader.dll", "openshim.dll", "exu.dll", "bzfile.dll", "bzfile_replace_helper.exe")) {
        $stagedPath = Join-Path $contentFolder $fileName
        if (-not (Test-Path -LiteralPath $stagedPath)) {
            throw "Workshop staging is missing shipping binary '$fileName'."
        }

        $committedHash = Get-Sha256Hex (Join-Path $SourceDir (Join-Path "Bin" $fileName))
        $stagedHash = Get-Sha256Hex $stagedPath
        if (-not $committedHash -or $committedHash -ne $stagedHash) {
            throw ("Workshop staging does not ship the committed '$fileName': staged $stagedHash, " +
                "committed Bin\$fileName $committedHash.")
        }

        $key = $manifestKeys[$fileName]
        if ($key) {
            $pattern = "(?m)^\s*$key = \{[^\r\n]*?sha256 = `"([0-9a-f]{64})`""
            $match = [regex]::Match($manifestText, $pattern)
            if (-not $match.Success -or $match.Groups[1].Value -ne $stagedHash) {
                throw ("Scripts/OpenShimManifest.lua does not attest the committed '$fileName' " +
                    "(manifest '$key' sha256 is '$($match.Groups[1].Value)', file is $stagedHash). " +
                    "Run -refresh-natives and commit the result.")
            }
        }

        Write-Host "  ${fileName}: $stagedHash" -ForegroundColor DarkGray
    }
}

# The opt-in session log uploader. Campaign Reimagined ships a copy so a
# Workshop subscriber on the test crew does not have to fetch it from GitHub
# separately, but openshim\support\ is a cache of the OpenShim repository's
# upload\ directory, never an independent source -- same rule as Bin\.
#
# Shipping these files activates nothing. The wrapper only ever runs if it is
# in the Steam launch options, and it only ever uploads if a webhook has been
# configured locally. Neither is done by installing the mod, and no webhook is
# in this repository or in the payload.
function Sync-SupportWrapper {
    $openShimRepo = Resolve-SiblingRepoRoot "BZR_OPENSHIM_REPO" "GIT\BZR-OpenShim"
    $sourceDirUpload = Join-Path $openShimRepo "upload"
    $destDir = Join-Path $SourceDir "openshim\support"
    $wrapperFiles = @("openshim_wrap.ps1", "openshim_wrap.bat", "openshim_wrap.sh")

    # Fail before copying anything, so a half-refreshed support folder is never
    # left behind for the payload to pick up.
    foreach ($name in $wrapperFiles) {
        $src = Join-Path $sourceDirUpload $name
        if (-not (Test-Path -LiteralPath $src)) {
            throw ("Cannot refresh the bundled support wrapper because '$src' does not exist. " +
                "Point `$env:BZR_OPENSHIM_REPO at the OpenShim repository that provides upload\.")
        }
    }

    foreach ($name in $wrapperFiles) {
        [void](Copy-BundledFileIfDifferent `
            (Join-Path $sourceDirUpload $name) (Join-Path $destDir $name) "OpenShim support wrapper $name")
    }

    # openshim\ is a committed cache of OpenShim files (see -refresh-natives),
    # so the README's source of truth stays in Docs\, which is excluded from the
    # payload; this copy is what subscribers actually get.
    $readmeSource = Join-Path $SourceDir "Docs\openshim_support_README.txt"
    if (-not (Test-Path -LiteralPath $readmeSource)) {
        throw "Cannot stage the support wrapper without its README: '$readmeSource' is missing."
    }
    [void](Copy-BundledFileIfDifferent $readmeSource (Join-Path $destDir "README.txt") "OpenShim support README")

    # A webhook must never reach the payload. upload.conf is where the wrapper
    # stores one locally, so refuse to ship anything by that name.
    $leaked = Get-ChildItem -Path $destDir -Recurse -File -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -eq "upload.conf" }
    if ($leaked) {
        throw "Refusing to stage '$($leaked[0].FullName)': a saved webhook must never ship."
    }

    # Match a real webhook (numeric id + token), not the bare /api/webhooks/
    # prefix: the wrapper legitimately contains that prefix in its own URL
    # validation regex and in a help string.
    foreach ($f in (Get-ChildItem -Path $destDir -Recurse -File -ErrorAction SilentlyContinue)) {
        if (Select-String -LiteralPath $f.FullName -Pattern 'discord(app)?\.com/api/webhooks/[0-9]{5,}/[A-Za-z0-9_-]{20,}' -Quiet) {
            throw "Refusing to stage '$($f.FullName)': it contains a Discord webhook URL."
        }
    }
}
# UI-set files the game would parse or index if it met them in the mod folder.
# They are stored as "<name>.payload"; OpenShim installs them under the plain name.
$UiPayloadExtensions = @('.dds', '.hlsl', '.material', '.mesh', '.program')

function Get-OpenShimAssetSet {
    # Hashes the files of one asset set as copied into the package. RelativePaths
    # limits the set to named files; otherwise every file under Root is included.
    # StoredSuffix names files that are packaged as "<path><suffix>" but listed
    # (and installed by OpenShim) as "<path>".
    # The set hash covers "<lowercased path>|<sha256>|<size>\n" lines sorted by
    # ordinal comparison, so OpenShim can recompute it without culture rules.
    param(
        [Parameter(Mandatory)][string]$Root,
        [string[]]$RelativePaths,
        [string]$StoredSuffix = "",
        # Extensions packaged as "<path>.payload" while the rest keep their plain name.
        [string[]]$PayloadExtensions = @()
    )

    if (-not $RelativePaths) {
        $rootFull = [System.IO.Path]::GetFullPath($Root).TrimEnd('\') + '\'
        $RelativePaths = @(Get-ChildItem -LiteralPath $Root -Recurse -File | ForEach-Object {
            $relative = $_.FullName.Substring($rootFull.Length)
            if ($StoredSuffix) {
                if (-not $relative.EndsWith($StoredSuffix, [System.StringComparison]::OrdinalIgnoreCase)) {
                    throw "Asset '$relative' under '$Root' is not stored with the '$StoredSuffix' suffix."
                }
                $relative = $relative.Substring(0, $relative.Length - $StoredSuffix.Length)
            }
            $relative
        })
    }

    $entries = New-Object 'System.Collections.Generic.List[object]'
    foreach ($relativePath in $RelativePaths) {
        $path = $relativePath.Replace('/', '\')
        if ($path -notmatch '^[A-Za-z0-9_.\\-]+$' -or $path -match '(^|\\)\.\.?(\\|$)' -or $path.StartsWith('\')) {
            throw "Asset path '$relativePath' under '$Root' contains characters OpenShim asset sets do not allow."
        }
        $suffix = if ([System.IO.Path]::GetExtension($path) -in $PayloadExtensions) { ".payload" } else { $StoredSuffix }
        $item = Get-Item -LiteralPath (Join-Path $Root ($path + $suffix))
        $entries.Add([pscustomobject]@{
            Path = $path
            Key = $path.ToLowerInvariant()
            Sha256 = (Get-FileHash -LiteralPath $item.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
            Size = $item.Length
        })
    }

    $entries.Sort([System.Comparison[object]]{
        param($left, $right)
        [string]::CompareOrdinal($left.Key, $right.Key)
    })
    $sorted = $entries.ToArray()

    $text = New-Object System.Text.StringBuilder
    foreach ($entry in $sorted) {
        [void]$text.Append("$($entry.Key)|$($entry.Sha256)|$($entry.Size)`n")
    }
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $setHash = ([System.BitConverter]::ToString(
            $sha.ComputeHash([System.Text.Encoding]::ASCII.GetBytes($text.ToString()))
        ) -replace '-', '').ToLowerInvariant()
    } finally {
        $sha.Dispose()
    }
    return [pscustomobject]@{ Sha256 = $setHash; Files = $sorted }
}

# Explicit -refresh-natives only: -deploy, -release and Workshop staging ship the
# committed Bin\, InstallerPayload\, openshim\ and OpenShimManifest.lua bytes as-is.
function Update-OpenShimManifest {
    Sync-ShippingBinaries | Out-Null
    Sync-SupportWrapper

    $shimPath = Join-Path $SourceDir "Bin\winmm.dll"
    $loaderPath = Join-Path $SourceDir "Bin\bzloader.dll"
    $pluginPath = Join-Path $SourceDir "Bin\openshim.dll"
    $helperPath = Join-Path $SourceDir "Bin\bzfile_replace_helper.exe"
    $openShimRepo = Resolve-SiblingRepoRoot "BZR_OPENSHIM_REPO" "GIT\BZR-OpenShim"
    $playerConfigSourcePath = Join-Path $openShimRepo "openshim.ini"
    $networkSourcePath = Join-Path $openShimRepo "net.ini"
    $patchesSourcePath = Join-Path $openShimRepo "scripts\patches.json"
    $assetManifestSourcePath = Join-Path $openShimRepo "resources\openshim\OpenShimAssets.ini"
    $rendererSourceDir = Join-Path $openShimRepo "resources\renderer\enhanced"
    $uiSourceDir = Join-Path $openShimRepo "resources\ui\custom_widgets"
    $payloadDir = Join-Path $SourceDir "InstallerPayload"
    $playerConfigPayloadPath = Join-Path $payloadDir "openshim.ini.payload"
    $networkPayloadPath = Join-Path $payloadDir "openshim_net.ini.payload"
    $patchesPayloadPath = Join-Path $payloadDir "openshim_patches.json.payload"
    # OpenShim only reports its asset pack when <game>\openshim\OpenShimAssets.ini
    # exists; setup copies this sentinel there because the bundle ships every asset.
    $assetManifestPayloadPath = Join-Path $payloadDir "OpenShimAssets.ini.payload"
    # Read by OpenShim only at <game>\openshim\early_addresses.ini; always overwritten.
    $earlyAddressesSourcePath = Join-Path $openShimRepo "scripts\early_addresses.ini"
    $earlyAddressesPayloadPath = Join-Path $payloadDir "openshim_early_addresses.ini.payload"
    $rendererPayloadDir = Join-Path $SourceDir "openshim\renderer\enhanced"
    $uiPayloadDir = Join-Path $SourceDir "OpenShimPayload\ui"
    $manifestPath = Join-Path $SourceDir "Scripts\OpenShimManifest.lua"
    # The UI image list follows the OpenShim repo (new screens add new osh_*
    # images), so a hard-coded list can never silently omit one.
    $uiBaseNames = @("uiline.png", "uiplate.png", "uibtn.png", "uibtnhv.png")
    if (-not (Test-Path -LiteralPath $uiSourceDir)) {
        throw "Cannot generate OpenShim suite manifest because '$uiSourceDir' does not exist."
    }
    # *.ogv: the TRO main-menu banner movie (odyssey.ogv) lives beside the images.
    # The 1998 intro cockpit's model, material, shaders and textures live there too.
    $uiFileNames = [string[]]@(Get-ChildItem -LiteralPath $uiSourceDir -File |
        Where-Object { $_.Extension -in (@('.png', '.ogv') + $UiPayloadExtensions) } |
        ForEach-Object { $_.Name })
    [System.Array]::Sort($uiFileNames, [System.StringComparer]::Ordinal)
    foreach ($uiBaseName in $uiBaseNames) {
        if ($uiFileNames -cnotcontains $uiBaseName) {
            throw "Cannot generate OpenShim suite manifest because '$uiBaseName' is missing from '$uiSourceDir'."
        }
    }
    if (-not ($uiFileNames | Where-Object { $_ -clike 'osh_*' })) {
        throw "Cannot generate OpenShim suite manifest because '$uiSourceDir' has no osh_*.png images."
    }

    $requiredPaths = @(
        $playerConfigSourcePath,
        $networkSourcePath,
        $patchesSourcePath,
        $assetManifestSourcePath,
        (Join-Path $rendererSourceDir "resources.version")
    )
    $requiredPaths += $uiFileNames | ForEach-Object { Join-Path $uiSourceDir $_ }
    foreach ($requiredPath in $requiredPaths) {
        if (-not (Test-Path -LiteralPath $requiredPath)) {
            throw "Cannot generate OpenShim suite manifest because '$requiredPath' does not exist."
        }
    }

    [System.IO.Directory]::CreateDirectory($payloadDir) | Out-Null
    [System.IO.File]::Copy($playerConfigSourcePath, $playerConfigPayloadPath, $true)
    # CR ships ODF AI gameplay tuning on; standalone OpenShim keeps it off.
    $playerConfigText = [System.IO.File]::ReadAllText($playerConfigPayloadPath)
    $tunedConfigText = [regex]::Replace($playerConfigText, '(?m)^(AiOdfGameplayTuning\s*=\s*)0\b', '${1}1')
    if ($tunedConfigText -eq $playerConfigText -and $playerConfigText -notmatch '(?m)^AiOdfGameplayTuning\s*=\s*1\b') {
        throw "Cannot enable AiOdfGameplayTuning: key not found in '$playerConfigSourcePath'."
    }
    [System.IO.File]::WriteAllText($playerConfigPayloadPath, $tunedConfigText, (New-Object System.Text.UTF8Encoding $false))
    [System.IO.File]::Copy($networkSourcePath, $networkPayloadPath, $true)
    [System.IO.File]::Copy($patchesSourcePath, $patchesPayloadPath, $true)
    [System.IO.File]::Copy($assetManifestSourcePath, $assetManifestPayloadPath, $true)
    # Optional: older OpenShim checkouts lack early_addresses.ini; skip the payload then.
    $hasEarlyAddresses = Test-Path -LiteralPath $earlyAddressesSourcePath
    if ($hasEarlyAddresses) {
        [System.IO.File]::Copy($earlyAddressesSourcePath, $earlyAddressesPayloadPath, $true)
    } else {
        Write-Host "OpenShim early_addresses.ini not found at '$earlyAddressesSourcePath'; skipping the earlyAddresses payload." -ForegroundColor Yellow
    }

    # The renderer set is only a source for OpenShim's asset sync, which installs
    # it into <game>\openshim\renderer\enhanced; OpenShim's own resource group
    # is the one copy Ogre parses. The game indexes the whole Workshop item, so
    # every file is staged as "<name>.payload" to keep a second copy of the
    # programs, shaders and textures out of Ogre. The directory is rebuilt so a
    # file dropped from OpenShim does not linger in the set.
    if (Test-Path -LiteralPath $rendererPayloadDir) {
        Remove-Item -LiteralPath $rendererPayloadDir -Recurse -Force
    }
    [System.IO.Directory]::CreateDirectory($rendererPayloadDir) | Out-Null
    foreach ($rendererFile in Get-ChildItem -LiteralPath $rendererSourceDir -File) {
        [System.IO.File]::Copy(
            $rendererFile.FullName,
            (Join-Path $rendererPayloadDir ($rendererFile.Name + ".payload")),
            $true)
    }

    [System.IO.Directory]::CreateDirectory($uiPayloadDir) | Out-Null
    foreach ($uiFileName in $uiFileNames) {
        $uiStoredName = if ([System.IO.Path]::GetExtension($uiFileName) -in $UiPayloadExtensions) { "$uiFileName.payload" } else { $uiFileName }
        [System.IO.File]::Copy(
            (Join-Path $uiSourceDir $uiFileName),
            (Join-Path $uiPayloadDir $uiStoredName),
            $true)
    }

    $shimItem = Get-Item -LiteralPath $shimPath
    $loaderItem = Get-Item -LiteralPath $loaderPath
    $pluginItem = Get-Item -LiteralPath $pluginPath
    $helperItem = Get-Item -LiteralPath $helperPath
    $playerConfigItem = Get-Item -LiteralPath $playerConfigPayloadPath
    $networkItem = Get-Item -LiteralPath $networkPayloadPath
    $patchesItem = Get-Item -LiteralPath $patchesPayloadPath
    $assetManifestItem = Get-Item -LiteralPath $assetManifestPayloadPath
    $shimHash = (Get-FileHash -LiteralPath $shimPath -Algorithm SHA256).Hash.ToLowerInvariant()
    $loaderHash = (Get-FileHash -LiteralPath $loaderPath -Algorithm SHA256).Hash.ToLowerInvariant()
    $pluginHash = (Get-FileHash -LiteralPath $pluginPath -Algorithm SHA256).Hash.ToLowerInvariant()
    # OpenShim's Workshop updater launches the replacement helper from the
    # item, so the helper is attested like a payload; a manifest without this
    # entry is refused by OpenShim builds after 1.0.0.33.
    $helperHash = (Get-FileHash -LiteralPath $helperPath -Algorithm SHA256).Hash.ToLowerInvariant()
    $playerConfigHash = (Get-FileHash -LiteralPath $playerConfigPayloadPath -Algorithm SHA256).Hash.ToLowerInvariant()
    $networkHash = (Get-FileHash -LiteralPath $networkPayloadPath -Algorithm SHA256).Hash.ToLowerInvariant()
    $patchesHash = (Get-FileHash -LiteralPath $patchesPayloadPath -Algorithm SHA256).Hash.ToLowerInvariant()
    $assetManifestHash = (Get-FileHash -LiteralPath $assetManifestPayloadPath -Algorithm SHA256).Hash.ToLowerInvariant()
    $shimVersion = $shimItem.VersionInfo.FileVersion
    if (-not $shimVersion) {
        throw "Cannot generate OpenShim manifest because winmm.dll has no file version."
    }
    if ($loaderItem.VersionInfo.FileVersion -ne $shimVersion -or
        $pluginItem.VersionInfo.FileVersion -ne $shimVersion) {
        throw "OpenShim bootstrap, loader and plugin versions must match before packaging."
    }
    & (Join-Path $openShimRepo "scripts\Test-PackageShape.ps1") -Root $openShimRepo -Layout Build -ExpectedVersion $shimVersion

    $rendererSet = Get-OpenShimAssetSet $rendererPayloadDir -StoredSuffix ".payload"
    $widgetSet = Get-OpenShimAssetSet $uiPayloadDir $uiFileNames -PayloadExtensions $UiPayloadExtensions
    $assetFileLines = @()
    foreach ($setEntry in @(@("renderer", $rendererSet), @("customWidgets", $widgetSet))) {
        foreach ($file in $setEntry[1].Files) {
            $escapedPath = $file.Path.Replace('\', '\\')
            $assetFileLines += "        { set = `"$($setEntry[0])`", path = `"$escapedPath`", sha256 = `"$($file.Sha256)`", size = $($file.Size) },"
        }
    }

    $earlyAddressesLines = @()
    if ($hasEarlyAddresses) {
        $earlyAddressesItem = Get-Item -LiteralPath $earlyAddressesPayloadPath
        $earlyAddressesHash = (Get-FileHash -LiteralPath $earlyAddressesPayloadPath -Algorithm SHA256).Hash.ToLowerInvariant()
        $earlyAddressesLines = @("        earlyAddresses = { source = `"openshim_early_addresses.ini.payload`", destination = `"openshim\\early_addresses.ini`", sha256 = `"$earlyAddressesHash`", size = $($earlyAddressesItem.Length) },")
    }

    $manifest = @(
        "-- Generated by Manage-CampaignFiles.ps1 from the managed OpenShim suite."
        "-- Do not edit payload metadata by hand."
        "return {"
        "    formatVersion = 3,"
        "    version = `"$shimVersion`","
        "    sha256 = `"$shimHash`","
        "    size = $($shimItem.Length),"
        "    architecture = `"x86`","
        "    payloads = {"
        "        winmm = { source = `"winmm.dll`", destination = `"winmm.dll`", sha256 = `"$shimHash`", size = $($shimItem.Length), version = `"$shimVersion`", architecture = `"x86`" },"
        "        loader = { source = `"bzloader.dll`", destination = `"bzloader.dll`", sha256 = `"$loaderHash`", size = $($loaderItem.Length), version = `"$shimVersion`", architecture = `"x86`" },"
        "        plugin = { source = `"openshim.dll`", destination = `"plugins\\openshim.dll`", sha256 = `"$pluginHash`", size = $($pluginItem.Length), version = `"$shimVersion`", architecture = `"x86`" },"
        "        network = { source = `"openshim_net.ini.payload`", destination = `"net.ini`", sha256 = `"$networkHash`", size = $($networkItem.Length) },"
        "        patches = { source = `"openshim_patches.json.payload`", destination = `"scripts\\patches.json`", sha256 = `"$patchesHash`", size = $($patchesItem.Length) },"
        "        playerConfig = { source = `"openshim.ini.payload`", destination = `"openshim.ini`", sha256 = `"$playerConfigHash`", size = $($playerConfigItem.Length), overwrite = false },"
        "        assetManifest = { source = `"OpenShimAssets.ini.payload`", destination = `"openshim\\OpenShimAssets.ini`", sha256 = `"$assetManifestHash`", size = $($assetManifestItem.Length) },"
        $earlyAddressesLines
        "        helper = { source = `"bzfile_replace_helper.exe`", sha256 = `"$helperHash`", size = $($helperItem.Length) },"
        "    },"
        "    assetSets = {"
        "        renderer = { source = `"openshim\\renderer\\enhanced`", destination = `"openshim\\renderer\\enhanced`", sha256 = `"$($rendererSet.Sha256)`", files = $($rendererSet.Files.Count) },"
        "        customWidgets = { source = `"OpenShimPayload\\ui`", destination = `"openshim\\ui`", sha256 = `"$($widgetSet.Sha256)`", files = $($widgetSet.Files.Count) },"
        "    },"
        "    assetFiles = {"
        $assetFileLines
        "    },"
        "}"
        ""
    ) -join "`r`n"

    [System.IO.File]::WriteAllText($manifestPath, $manifest, [System.Text.UTF8Encoding]::new($false))
    Write-Host "OpenShim suite manifest: version=$shimVersion winmm=$shimHash ini=$playerConfigHash net=$networkHash patches=$patchesHash helper=$helperHash" -ForegroundColor DarkGray
}

# Re-pins the committed natives/payloads to the sibling repos' current builds
# (BZR_OPENSHIM_REPO / BZR_EXU_REPO / BZR_BZFILE_REPO). Writes only inside this repo.
function Invoke-RefreshNatives {
    Update-OpenShimManifest

    $openShimRepo = Resolve-SiblingRepoRoot "BZR_OPENSHIM_REPO" "GIT\BZR-OpenShim"
    $head = (& git -C $openShimRepo rev-parse HEAD 2>&1 | Out-String).Trim()
    if ($LASTEXITCODE -ne 0 -or $head -notmatch '^[0-9a-f]{40}$') {
        throw "Cannot pin OpenShim: 'git -C $openShimRepo rev-parse HEAD' failed: $head"
    }
    [System.IO.File]::WriteAllText((Join-Path $SourceDir "openshim\OPENSHIM_PIN.txt"), "$head`n", [System.Text.UTF8Encoding]::new($false))
    Write-Host "Pinned openshim\OPENSHIM_PIN.txt to OpenShim $head" -ForegroundColor Cyan
    Write-Host "Review 'git status' / 'git diff --stat' and commit Bin\, InstallerPayload\, openshim\, OpenShimPayload\ and Scripts/OpenShimManifest.lua together." -ForegroundColor Yellow
}

function Sync-ToSource {
    Write-Host "Syncing files from the GOG working runtime to $SourceDir..." -ForegroundColor Cyan

    $runtimeDir = Resolve-RuntimeModDir
    if (-not $runtimeDir) {
        $checked = (Get-RuntimeModDirCandidates | ForEach-Object { "  - $_" }) -join "`n"
        Write-Warning "No GOG working runtime found. Checked:`n$checked"
        return
    }

    # Index existing source files for update (Name -> FullPath)
    $sourceMap = @{}
    if (Test-Path $SourceDir) {
        $sourceFiles = Get-ManagedSourceFiles
        foreach ($file in $sourceFiles) {
            if (-not $sourceMap.ContainsKey($file.Name)) {
                $sourceMap[$file.Name] = $file.FullName
            }
        }
    }

    $runtimeFiles = @(
        Get-ManagedFlatFiles $runtimeDir
        Get-StructuredRuntimeFiles $runtimeDir
    )
    
    $updated = 0
    $added = 0
    $skipped = 0
    
    foreach ($file in $runtimeFiles) {
        $runtimeRelativePath = Get-RelativePathFromBase $runtimeDir $file.FullName
        if (-not $runtimeRelativePath) {
            continue
        }

        # Runtime-only artifacts (deploy backups, pending swaps) never belong
        # in the source tree.
        if ($file.Name -match '(?i)\.bak(?:[._-]|$)|\.pending(?:\.|$)|\.previous$') {
            $skipped++
            continue
        }

        if ($runtimeRelativePath -and (Is-StructuredRuntimeRelativePath $runtimeRelativePath)) {
            $sourceRelativePath = TryMapRuntimeRelativePathToSourceRelativePath $runtimeRelativePath
            $targetPath = if ($sourceRelativePath) {
                Join-Path $SourceDir $sourceRelativePath
            }
            else {
                Join-Path $SourceDir $runtimeRelativePath
            }
            $targetDir = Split-Path $targetPath -Parent

            if (-not (Test-Path $targetDir)) {
                New-Item -ItemType Directory -Path $targetDir -Force | Out-Null
            }

            if (Test-Path $targetPath) {
                $srcItem = Get-Item $targetPath
                if ($file.LastWriteTime -gt $srcItem.LastWriteTime) {
                    Copy-Item -Path $file.FullName -Destination $targetPath -Force
                    Write-Host "Updated: $runtimeRelativePath" -ForegroundColor Yellow
                    $updated++
                }
                else {
                    $skipped++
                }
            }
            else {
                Copy-Item -Path $file.FullName -Destination $targetPath -Force
                Write-Host "Added: $runtimeRelativePath" -ForegroundColor Green
                $added++
            }
        }
        elseif ($sourceMap.ContainsKey($file.Name)) {
            # File exists in source - check if deployed version is newer
            $targetPath = $sourceMap[$file.Name]
            $srcItem = Get-Item $targetPath

            if (Is-SourceAuthoritativeFlatFile $file.Name) {
                $skipped++
            }
            elseif ($file.LastWriteTime -gt $srcItem.LastWriteTime) {
                Copy-Item -Path $file.FullName -Destination $targetPath -Force
                Write-Host "Updated: $($file.Name)" -ForegroundColor Yellow
                $updated++
            }
            else {
                $skipped++
            }
        }
        else {
            # New file - determine target subfolder
            $subfolder = Get-TargetSubfolder $file.Name
            $targetDir = if ($subfolder) { Join-Path $SourceDir $subfolder } else { $SourceDir }
            
            if (-not (Test-Path $targetDir)) {
                New-Item -ItemType Directory -Path $targetDir -Force | Out-Null
            }
            
            $targetPath = Join-Path $targetDir $file.Name
            Copy-Item -Path $file.FullName -Destination $targetPath -Force
            Write-Host "Added: $($file.Name) -> $subfolder" -ForegroundColor Green
            $added++
        }
    }
    
    Write-Host "`nSync complete from ${runtimeDir}: $added added, $updated updated, $skipped unchanged" -ForegroundColor Cyan
}

function Deploy-PackagedMod {
    Write-Host "Deploying files FROM $SourceDir to the GOG working runtime..." -ForegroundColor Cyan

    if (-not (Test-Path $SourceDir)) {
        Write-Error "Source directory '$SourceDir' not found!"
        return
    }

    $runtimeDir = Ensure-RuntimeModDir
    if (-not $runtimeDir) {
        return
    }

    $sourceFiles = Get-ManagedSourceFiles
    $desiredRuntimePaths = @{}
    foreach ($file in $sourceFiles) {
        foreach ($deployRelativePath in Get-DeployRelativePathsFromSourcePath $file.FullName) {
            $desiredRuntimePaths[$deployRelativePath] = $true
        }
    }

    $runtimeFiles = @(
        Get-ManagedFlatFiles $runtimeDir
        Get-StructuredRuntimeFiles $runtimeDir
    )

    foreach ($runtimeFile in $runtimeFiles) {
        $runtimeRelativePath = Get-RelativePathFromBase $runtimeDir $runtimeFile.FullName
        if ($runtimeRelativePath -and -not $desiredRuntimePaths.ContainsKey($runtimeRelativePath)) {
            if (Is-PreservedRuntimeRelativePath $runtimeRelativePath) {
                Write-Host "Preserved runtime-only file: $runtimeRelativePath" -ForegroundColor DarkGray
            }
            else {
                Remove-Item -LiteralPath $runtimeFile.FullName -Force
                Write-Host "Removed stale runtime file: $runtimeRelativePath" -ForegroundColor DarkYellow
            }
        }
    }
    
    # Deleting the files leaves their directories behind; an upgrade from a
    # release that shipped chunkMeshes would keep an empty folder forever.
    # Only managed structured dirs are touched, and only when empty.
    foreach ($dirName in $StructuredRuntimeDirs) {
        $dirPath = Join-Path $runtimeDir $dirName
        if (-not (Test-Path -LiteralPath $dirPath)) { continue }
        $subDirs = @(Get-ChildItem -LiteralPath $dirPath -Recurse -Directory -Force -ErrorAction SilentlyContinue |
            Sort-Object { $_.FullName.Length } -Descending)
        foreach ($subDir in @($subDirs) + @(Get-Item -LiteralPath $dirPath)) {
            if (-not (Get-ChildItem -LiteralPath $subDir.FullName -Force -ErrorAction SilentlyContinue)) {
                Remove-Item -LiteralPath $subDir.FullName -Force
                Write-Host "Removed empty runtime folder: $(Get-RelativePathFromBase $runtimeDir $subDir.FullName)" -ForegroundColor DarkYellow
            }
        }
    }

    $updated = 0
    $added = 0
    $skipped = 0
    
    foreach ($file in $sourceFiles) {
        foreach ($deployRelativePath in Get-DeployRelativePathsFromSourcePath $file.FullName) {
            $runtimePath = Join-Path $runtimeDir $deployRelativePath
            $runtimePathParent = Split-Path $runtimePath -Parent
            if (-not (Test-Path $runtimePathParent)) {
                New-Item -ItemType Directory -Path $runtimePathParent -Force | Out-Null
            }

            $displayPath = if ($deployRelativePath -eq $file.Name) { $file.Name } else { $deployRelativePath }

            if (Test-Path $runtimePath) {
                # Compare by content, never by timestamp. A modification time
                # records when a file was written locally -- a fresh checkout, a
                # Drive sync, a deploy from the wrong tree -- not which copy is
                # correct. The old "source is newer" rule silently refused to
                # repair an install that had been written from a stale clone,
                # because those wrong files carried the newer timestamps.
                $hashMatch = Test-FilesMatchByHash $file.FullName $runtimePath

                if ($hashMatch -ne $true) {
                    Copy-Item -Path $file.FullName -Destination $runtimePath -Force
                    Write-Host "Updated: $displayPath" -ForegroundColor Yellow
                    $updated++
                }
                else {
                    $skipped++
                }
            }
            else {
                # New file in source, copy to the deployed runtime
                Copy-Item -Path $file.FullName -Destination $runtimePath -Force
                Write-Host "Added: $displayPath" -ForegroundColor Green
                $added++
            }
        }
    }
    
    Write-Host "`nDeploy complete to ${runtimeDir}: $added added, $updated updated, $skipped unchanged" -ForegroundColor Cyan
}

function Deploy-SelectedContent {
    param([string[]]$RelativePaths)
    if (-not $RelativePaths -or $RelativePaths.Count -eq 0) {
        throw 'Use -deploy-files <source-relative file> [more files]. Files must already be blessed.'
    }
    $lock = Get-ShippingLock
    if (-not $lock) { throw 'Selected content deployment requires a shipping lock.' }
    $runtimeDir = Ensure-RuntimeModDir
    if (-not $runtimeDir) { throw 'No development runtime is available.' }
    $sourcePrefix = [IO.Path]::GetFullPath($SourceDir).TrimEnd([char[]]'\/') + [IO.Path]::DirectorySeparatorChar
    $runtimePrefix = [IO.Path]::GetFullPath($runtimeDir).TrimEnd([char[]]'\/') + [IO.Path]::DirectorySeparatorChar
    $allowed = @('.act', '.lum', '.odf', '.mesh', '.skeleton', '.vdf', '.sdf', '.geo', '.material', '.dds', '.png', '.bmp', '.lua')
    $plan = @()
    # Preflight every request before writing anything. This path never refreshes
    # native binaries/manifests, removes runtime files, or restages other content.
    foreach ($relative in $RelativePaths) {
        $source = [IO.Path]::GetFullPath((Join-Path $SourceDir $relative))
        if (-not $source.StartsWith($sourcePrefix, [StringComparison]::OrdinalIgnoreCase)) {
            throw "Source escapes the checkout: $relative"
        }
        $key = $source.Substring($sourcePrefix.Length).Replace('/', '\')
        if (-not $lock.BySource.ContainsKey($key)) { throw "Not in the shipping lock: $key. Run -bless first." }
        if ([IO.Path]::GetExtension($source).ToLowerInvariant() -notin $allowed) {
            throw "Selected deployment is for content only, not native binaries: $key"
        }
        if (-not (Test-Path -LiteralPath $source -PathType Leaf)) { throw "Source is missing: $key" }
        $destination = [IO.Path]::GetFullPath((Join-Path $runtimeDir $lock.BySource[$key]))
        if (-not $destination.StartsWith($runtimePrefix, [StringComparison]::OrdinalIgnoreCase)) {
            throw "Runtime path escapes the development mod: $key"
        }
        $plan += [pscustomobject]@{Source=$source; Destination=$destination; Relative=$key}
    }
    foreach ($entry in $plan) {
        $parent = Split-Path $entry.Destination -Parent
        if (-not (Test-Path -LiteralPath $parent)) { New-Item -ItemType Directory -Path $parent -Force | Out-Null }
        Copy-Item -LiteralPath $entry.Source -Destination $entry.Destination -Force
        if (-not (Test-FilesMatchByHash $entry.Source $entry.Destination)) { throw "Content hash verification failed: $($entry.Relative)" }
        Write-Host "Deployed and verified: $($entry.Relative)" -ForegroundColor Green
    }
    Write-Host "Selected content deployment complete: $($plan.Count) file(s) to $runtimeDir. Reload the mission to load changed assets."
}

function Get-TargetSubfolder($fileName) {
    $normalizedName = $fileName.ToLowerInvariant()
    switch -Regex ($normalizedName) {
        '^bzogrelogfile\.log$' { return "Local/Logs" }
        '^winmm_shim\.log$' { return "Local/Logs" }
        '^[^\\]+_replace\.log$' { return "Local/Logs" }
        '^winmm\.dll$' { return "Bin" }
        '^winmm\.dll\.pending$' { return "Local/Bin" }
        '^bzfile_replace_helper\.exe$' { return "Bin" }
        '^bzfile_replace_helper\.pdb$' { return "Local/Bin" }
        '^n64\.code-workspace$' { return "Local/Workspace" }
        '^cpp_lua_mission_flow_report\.md$' { return "Local/Reports" }
        '^bzplyr\.def$' { return "Local/Config" }
        '^exu_backup_.*\.(dll|pdb)$' { return "Local/Bin" }
        '^exu\.pdb$' { return "Local/Bin" }
        '^exu-og\.dll$' { return "Local/Bin" }
        '^subtitles(-og)?\.dll$' { return "Local/Bin" }
        '^subtitles\.pdb$' { return "Local/Bin" }
        '^exu_callconv_test\.cod$' { return "Local/Tests" }
        '^bzlogger\.txt$' { return "Local/Logs" }
    }

    $ext = [System.IO.Path]::GetExtension($fileName).ToLower()
    
    switch ($ext) {
        ".lua" { return "Scripts" }
        ".odf" { return "ODF" }
        ".bzn" { return "Missions" }
        ".csv" { return "Config" }
        ".ini" { return "Config" }
        ".ttf" { return "OverlayFont" }
        ".otf" { return "OverlayFont" }
        ".fontdef" { return "OverlayFont" }
        ".material" { return "Materials" }
        ".program" { return "Shaders" }
        ".shader" { return "Shaders" }
        ".fx" { return "Shaders" }
        ".hlsl" { return "Shaders" }
        ".glsl" { return "Shaders" }
        ".cg" { return "Shaders" }
        ".act" { return "Assets/ACT" }
        ".dds" { return "Assets/Textures" }
        ".mesh" { return "Assets/ModelFixes" }
        ".skeleton" { return "Assets/ModelFixes" }
        ".jpg" { return "Assets" }
        ".tga" { return "Assets" }
        ".bmp" { return "Assets" }
        ".png" { return "Assets" }
        ".wav" { return "Assets/Audio" }
        ".ogv" { return "Assets/Movies" }
        ".pvi" { return "Assets/Movies" }
        ".lgt" { return "Local/Missions" }
        ".trn" { return "Local/Missions" }
        ".hg2" { return "Local/Missions" }
        ".log" { return "Local/Logs" }
        ".code-workspace" { return "Local/Workspace" }
        ".cod" { return "Local/Tests" }
        ".txt" {
            if ($fileName.StartsWith("EXU_")) { return "Config" }
            return "Text"
        }
        default { return "" }
    }
}

function Sync-FromSource {
    Deploy-PackagedMod
}

function Sync-FromRuntime {
    Sync-ToSource
}

function Build-Release {
    Write-Warning "Build-Release is deprecated. Deploying the GOG working runtime instead."
    Deploy-PackagedMod
}

function Resolve-PathIfRelative($pathValue) {
    if (-not $pathValue) { return $null }
    if ([System.IO.Path]::IsPathRooted($pathValue)) { return $pathValue }
    return (Join-Path $RepoRoot $pathValue)
}

function Escape-VdfValue($text) {
    if ($null -eq $text) { return "" }
    return ($text -replace '"', '\"')
}

# Prepares free-text (description, changenote) for a KeyValues quoted value.
#
# SteamCMD's KeyValues parser does NOT process escape sequences in this file.
# Writing \" does not produce a quote -- the backslash is literal and the quote
# still closes the value, after which the parser hits the closing brace and
# fails with "got } in key in file workshopitem". Backslash escaping is wrong
# for the same reason: \\ would show up as two backslashes in the published
# text, and single backslashes (as in a Windows path) already pass through
# untouched, which is why the contentfolder value works.
#
# Raw newlines inside a quoted value ARE legal and are preserved, so multi-line
# descriptions need no transformation. The one character that cannot survive is
# a literal double quote; those become apostrophes, which keeps the file plain
# ASCII and renders sensibly in BBCode. Callers are told when it happens so the
# substitution is never silent.
function Escape-VdfText($text) {
    if ($null -eq $text) { return "" }

    $quoteCount = ([regex]::Matches($text, '"')).Count
    if ($quoteCount -gt 0) {
        Write-Host ("Note: replaced $quoteCount double quote(s) with apostrophes; " +
            "SteamCMD's VDF parser cannot represent them.") -ForegroundColor DarkYellow
    }

    return ($text -replace '"', "'")
}

# Steam rejects descriptions past this length.
$script:WorkshopDescriptionMaxLength = 8000

# Resolves the description text that should be sent with an upload, from either
# DescriptionFile or an inline Description. Returns $null when neither is set.
# Throws when a configured file is missing or unusable, because silently
# uploading without the description is exactly the failure this replaced.
#
# Publishing a description is opt-in. The live Workshop description is edited
# by hand on Steam between releases, and an upload that always sent this file
# would silently revert those edits -- a content push and a description
# rewrite are different intentions and should not travel together. Set
# PublishDescription to true in workshop.config.json only when you actually
# mean to replace what is live.
function Get-WorkshopDescriptionText {
    param($Config)

    if (-not $Config.PublishDescription) {
        return $null
    }

    if ($Config.DescriptionFile) {
        if (-not (Test-Path -LiteralPath $Config.DescriptionFile)) {
            throw "DescriptionFile not found: $($Config.DescriptionFile)"
        }

        $text = Get-Content -LiteralPath $Config.DescriptionFile -Raw
        if ([string]::IsNullOrWhiteSpace($text)) {
            throw "DescriptionFile is empty: $($Config.DescriptionFile)"
        }

        return $text.TrimEnd()
    }

    if ($Config.Description) {
        return [string]$Config.Description
    }

    return $null
}

function Test-PathInsideDirectory {
    param(
        [string]$Candidate,
        [string]$Root
    )

    if (-not $Candidate -or -not $Root) { return $false }
    $candidateFull = [System.IO.Path]::GetFullPath($Candidate)
    $rootFull = [System.IO.Path]::GetFullPath($Root).TrimEnd('\', '/') +
        [System.IO.Path]::DirectorySeparatorChar
    return $candidateFull.StartsWith($rootFull, [System.StringComparison]::OrdinalIgnoreCase)
}

function Find-SteamCmd {
    $candidates = @(
        "C:\steamcmd\steamcmd.exe",
        "C:\SteamCMD\steamcmd.exe",
        "C:\Program Files (x86)\Steam\steamcmd.exe",
        (Join-Path $env:LOCALAPPDATA "SteamCMD\steamcmd.exe"),
        (Join-Path $env:USERPROFILE "steamcmd\steamcmd.exe")
    )
    foreach ($candidate in $candidates) {
        if ($candidate -and (Test-Path -LiteralPath $candidate)) {
            return [System.IO.Path]::GetFullPath($candidate)
        }
    }

    $command = Get-Command steamcmd.exe -ErrorAction SilentlyContinue
    if ($command) { return $command.Source }
    return $null
}

function Get-PublishConfig {
    param(
        [switch]$RequireSteamCmd,
        [switch]$RequireSteamUser
    )

    $configPath = Join-Path $RepoRoot "workshop.config.json"
    if (-not (Test-Path $configPath)) {
        Write-Error ("Missing publish config: $configPath`n" +
            "  Run:  .\Manage-CampaignFiles.ps1 -workshop-init`n" +
            "  then set SteamUser in workshop.config.json (or define STEAM_USERNAME).`n" +
            "  The file is per-machine and gitignored, so a fresh clone never has one.")
        return $null
    }

    try {
        $cfg = Get-Content -Path $configPath -Raw | ConvertFrom-Json
    }
    catch {
        Write-Error "Failed to parse workshop.config.json: $_"
        return $null
    }

    if (-not $cfg.AppId) { $cfg | Add-Member -NotePropertyName AppId -NotePropertyValue $WorkshopAppId }
    if (-not $cfg.PublishedFileId) {
        $cfg | Add-Member -NotePropertyName PublishedFileId -NotePropertyValue $WorkshopPublishedFileId
    }
    if (-not $cfg.ContentFolder) {
        $cfg | Add-Member -NotePropertyName ContentFolder -NotePropertyValue "Local\Workshop\content"
    }

    $cfg.ContentFolder = Resolve-PathIfRelative $cfg.ContentFolder
    $cfg.PreviewFile = Resolve-PathIfRelative $cfg.PreviewFile
    $cfg.DescriptionFile = Resolve-PathIfRelative $cfg.DescriptionFile
    if ($null -eq $cfg.PublishDescription) {
        $cfg | Add-Member -NotePropertyName PublishDescription -NotePropertyValue $false
    }
    $cfg.PublishDescription = [bool]$cfg.PublishDescription
    $cfg.SteamCmdPath = Resolve-PathIfRelative $cfg.SteamCmdPath

    if ([string]$cfg.AppId -ne $WorkshopAppId -or
        [string]$cfg.PublishedFileId -ne $WorkshopPublishedFileId) {
        Write-Error "Workshop target lock failed. This repository may only update app $WorkshopAppId item $WorkshopPublishedFileId."
        return $null
    }

    if (-not (Test-PathInsideDirectory -Candidate $cfg.ContentFolder -Root $WorkshopLocalRoot)) {
        Write-Error "ContentFolder must be inside '$WorkshopLocalRoot' so clean staging is safe."
        return $null
    }

    if (-not $cfg.SteamCmdPath) {
        $resolvedSteamCmd = Find-SteamCmd
        if ($resolvedSteamCmd) {
            if ($cfg.PSObject.Properties["SteamCmdPath"]) {
                $cfg.SteamCmdPath = $resolvedSteamCmd
            }
            else {
                $cfg | Add-Member -NotePropertyName SteamCmdPath -NotePropertyValue $resolvedSteamCmd
            }
        }
    }
    if ($RequireSteamCmd -and
        (-not $cfg.SteamCmdPath -or -not (Test-Path -LiteralPath $cfg.SteamCmdPath))) {
        Write-Error "SteamCMD was not found. Set SteamCmdPath in workshop.config.json."
        return $null
    }

    if (-not $cfg.SteamUser -and $env:STEAM_USERNAME) {
        if ($cfg.PSObject.Properties["SteamUser"]) {
            $cfg.SteamUser = $env:STEAM_USERNAME
        }
        else {
            $cfg | Add-Member -NotePropertyName SteamUser -NotePropertyValue $env:STEAM_USERNAME
        }
    }
    if ($RequireSteamUser -and -not $cfg.SteamUser) {
        Write-Error "Set SteamUser in the ignored workshop.config.json or define STEAM_USERNAME."
        return $null
    }
    if ($cfg.SteamPass) {
        Write-Error "SteamPass must not be stored in workshop.config.json. Use -workshop-auth once and let SteamCMD cache authentication."
        return $null
    }

    return $cfg
}

function Build-WorkshopContent {
    param(
        $Config
    )

    if (-not $Config) {
        $Config = Get-PublishConfig
    }
    if (-not $Config) { return $null }

    $contentFolder = [System.IO.Path]::GetFullPath([string]$Config.ContentFolder)
    if (-not (Test-PathInsideDirectory -Candidate $contentFolder -Root $WorkshopLocalRoot)) {
        throw "Refusing to clean Workshop staging outside '$WorkshopLocalRoot': $contentFolder"
    }

    if (Test-Path -LiteralPath $contentFolder) {
        Remove-Item -LiteralPath $contentFolder -Recurse -Force
    }
    [System.IO.Directory]::CreateDirectory($contentFolder) | Out-Null

    $destinationSources = @{}
    $copied = 0
    foreach ($file in @(Get-ManagedSourceFiles)) {
        foreach ($deployRelativePath in @(Get-DeployRelativePathsFromSourcePath $file.FullName)) {
            if ($destinationSources.ContainsKey($deployRelativePath)) {
                $existingSource = $destinationSources[$deployRelativePath]
                if (Test-FilesMatchByHash $existingSource $file.FullName) {
                    Write-Host "Deduplicated identical flat file: $deployRelativePath" -ForegroundColor DarkGray
                    continue
                }
                throw "Workshop flattening collision for '$deployRelativePath': '$existingSource' and '$($file.FullName)'"
            }

            $destinationSources[$deployRelativePath] = $file.FullName
            $destinationPath = Join-Path $contentFolder $deployRelativePath
            $destinationParent = Split-Path $destinationPath -Parent
            [System.IO.Directory]::CreateDirectory($destinationParent) | Out-Null
            Copy-Item -LiteralPath $file.FullName -Destination $destinationPath -Force
            $copied++
        }
    }

    $requiredFiles = @(
        "winmm.dll",
        "bzloader.dll",
        "openshim.dll",
        "bzfile.dll",
        "bzfile_replace_helper.exe",
        "exu.dll",
        "openshim_net.ini.payload",
        "openshim_patches.json.payload",
        "openshim.ini.payload",
        "OpenShimAssets.ini.payload",
        "openshim\renderer\enhanced\resources.version.payload",
        "openshim\support\openshim_wrap.ps1",
        "openshim\support\openshim_wrap.bat",
        "openshim\support\openshim_wrap.sh",
        "openshim\support\README.txt",
        "OpenShimPayload\ui\uiline.png",
        "OpenShimPayload\ui\uiplate.png",
        "OpenShimPayload\ui\uibtn.png",
        "OpenShimPayload\ui\uibtnhv.png",
        "OpenShimPayload\ui\odyssey.ogv",
        "crcampgn.ini",
        "crcampgn.des",
        "campaignReimagined.jpg",
        "crcampgn.bmp",
        "crcca.ini",
        "crcca.des",
        "crcca.bmp",
        "crbd.ini",
        "crbd.des",
        "crbd.bmp",
        "crch.ini",
        "crch.des",
        "crch.bmp",
        "crsetup.ini",
        "crsetup.bmp",
        "crsetup.bzn",
        "crsetup.trn",
        "crsetup.hg2",
        "crsetup.mat",
        "crsetup.lgt",
        "crsetup.lua",
        "crsetup.des",
        "crsetok.des",
        "crsetrr.des",
        "crsetfl.des",
        "RequireFix.lua",
        "crreqfix.lua",
        "ScriptSubtitles.lua",
        "OpenShimInstaller.lua",
        "OpenShimManifest.lua",
        "PersistentConfig.lua",
        "RuntimeEnhancements.lua",
        "CRKeyNames.lua",
        "misn01cr.lua",
        "misn2bcr.lua",
        "misn2bcr.bzn",
        "misn2bcr.ini",
        "misn2bcr.bmp",
        "misn2bcr.mpdes",
        "misn2bcr.vxt",
        "misn03cr.lua",
        "misn03cr.bzn",
        "misn03cr.ini",
        "misn03cr.bmp",
        "misn03cr.mpdes",
        "misn03cr.vxt",
        "misn04cr.lua",
        "misn04cr.bzn",
        "misn04cr.ini",
        "misn04cr.bmp",
        "misn04cr.mpdes",
        "misn04cr.vxt"
    )
    # The early-addresses payload is optional until the bundled manifest names it.
    $stagedManifestPath = Join-Path $contentFolder "OpenShimManifest.lua"
    if ((Test-Path -LiteralPath $stagedManifestPath) -and
        ([System.IO.File]::ReadAllText($stagedManifestPath) -match 'earlyAddresses')) {
        $requiredFiles += "openshim_early_addresses.ini.payload"
    }
    foreach ($relativePath in $requiredFiles) {
        if (-not (Test-Path -LiteralPath (Join-Path $contentFolder $relativePath))) {
            throw "Workshop staging is missing required file '$relativePath'."
        }
    }

    # Every asset file the manifest lists must have been staged, so a UI image
    # or shader added to the OpenShim suite cannot be attested yet absent.
    $stagedManifest = Get-Content -Raw -LiteralPath (Join-Path $contentFolder "OpenShimManifest.lua")
    $assetSetRoots = @{
        renderer = "openshim\renderer\enhanced"
        customWidgets = "OpenShimPayload\ui"
    }
    # Renderer files are staged as "<name>.payload" (see Update-OpenShimManifest)
    # but listed in the manifest, and installed by OpenShim, under their plain name.
    $assetSetStoredSuffix = @{ renderer = ".payload"; customWidgets = "" }
    foreach ($assetMatch in [regex]::Matches($stagedManifest, '\{ set = "(\w+)", path = "([^"]+)"')) {
        $assetRoot = $assetSetRoots[$assetMatch.Groups[1].Value]
        $assetRelative = $assetMatch.Groups[2].Value.Replace('\\', '\')
        $assetSuffix = $assetSetStoredSuffix[$assetMatch.Groups[1].Value]
        if ($assetMatch.Groups[1].Value -eq "customWidgets" -and [System.IO.Path]::GetExtension($assetRelative) -in $UiPayloadExtensions) { $assetSuffix = ".payload" }
        if (-not $assetRoot -or
            -not (Test-Path -LiteralPath (Join-Path $contentFolder (Join-Path $assetRoot ($assetRelative + $assetSuffix))))) {
            throw "Workshop staging is missing manifest asset '$($assetMatch.Groups[1].Value)\$assetRelative'."
        }
    }

    Write-Host "Verifying staged shipping binaries against the committed Bin\ and manifest..." -ForegroundColor Cyan
    Assert-StagedShippingBinaries $contentFolder

    $stagedFiles = @(Get-ChildItem -LiteralPath $contentFolder -File -Recurse)
    $forbiddenFiles = @($stagedFiles | Where-Object {
        $_.Extension -in @(".pdb", ".log", ".status") -or
        $_.Name -ieq "net.ini" -or
        $_.Name -match '(?i)\.bak(?:[._-]|$)|\.pending(\.|$)|\.previous$|^workshop_build\.vdf$|^\.git'
    })
    if ($forbiddenFiles.Count -gt 0) {
        $names = ($forbiddenFiles.FullName -join [Environment]::NewLine)
        throw "Workshop staging contains forbidden local/debug files:$([Environment]::NewLine)$names"
    }

    $contentManifestPath = Join-Path $WorkshopLocalRoot "content_manifest.sha256"
    [System.IO.Directory]::CreateDirectory($WorkshopLocalRoot) | Out-Null
    $manifestLines = foreach ($file in ($stagedFiles | Sort-Object FullName)) {
        $relativePath = Get-RelativePathFromBase $contentFolder $file.FullName
        $hash = (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
        "$hash  $($file.Length)  $relativePath"
    }
    [System.IO.File]::WriteAllLines(
        $contentManifestPath,
        $manifestLines,
        [System.Text.UTF8Encoding]::new($false))

    $totalBytes = ($stagedFiles | Measure-Object -Property Length -Sum).Sum
    Write-Host "Workshop staging ready: $($stagedFiles.Count) files, $totalBytes bytes" -ForegroundColor Cyan
    Write-Host "  Content:  $contentFolder" -ForegroundColor DarkGray
    Write-Host "  Manifest: $contentManifestPath" -ForegroundColor DarkGray

    return [pscustomobject]@{
        ContentFolder = $contentFolder
        ManifestPath = $contentManifestPath
        FileCount = $stagedFiles.Count
        TotalBytes = $totalBytes
        CopiedCount = $copied
    }
}

function Write-WorkshopVdf {
    param(
        $Config,
        [string]$ChangeNote
    )

    [System.IO.Directory]::CreateDirectory($WorkshopLocalRoot) | Out-Null
    $vdfPath = Join-Path $WorkshopLocalRoot "workshop_build.vdf"
    $lines = @()
    $lines += '"workshopitem"'
    $lines += '{'
    $lines += "  `"appid`" `"$([string]$Config.AppId)`""
    $lines += "  `"publishedfileid`" `"$([string]$Config.PublishedFileId)`""
    $lines += "  `"contentfolder`" `"$([string](Escape-VdfValue $Config.ContentFolder))`""

    if ($Config.PreviewFile) { $lines += "  `"previewfile`" `"$([string](Escape-VdfValue $Config.PreviewFile))`"" }

    # Explicit $null test, not a truthiness test: public is visibility 0, and
    # `if (0)` is false in PowerShell, so a configured 0 used to be dropped and
    # no visibility key was written at all.
    #
    # That mattered more than it looks. An upload that does not state a
    # visibility leaves the item hidden, and a hidden item rejects the NEXT
    # upload at the commit step with nothing but "Failed to update workshop item
    # (Access Denied)". Pinning it here makes each publish reassert the intended
    # visibility instead of silently taking the item off the Workshop.
    # 0 = public, 1 = friends only, 2 = private, 3 = unlisted.
    if ($null -ne $Config.Visibility -and "$($Config.Visibility)".Trim() -ne "") {
        $lines += "  `"visibility`" `"$([string]$Config.Visibility)`""
        Write-Host "Visibility: publishing as $($Config.Visibility) (0=public, 1=friends, 2=private, 3=unlisted)." -ForegroundColor DarkGray
    }
    else {
        Write-Host ("Warning: no Visibility configured. SteamCMD leaves the item HIDDEN after " +
            "upload, which makes the next upload fail with Access Denied. Set Visibility in " +
            "workshop.config.json.") -ForegroundColor Yellow
    }
    if ($Config.Title) { $lines += "  `"title`" `"$([string](Escape-VdfValue $Config.Title))`"" }
    # "description" is the only description key workshop_build_item understands.
    # This used to emit "descriptionfile" with a path whenever DescriptionFile
    # was configured, which SteamCMD does not recognise: it discarded the key,
    # reported "Committing update...Success.", updated the content, and left the
    # description untouched. Read the file and inline it instead.
    $descriptionText = Get-WorkshopDescriptionText -Config $Config
    if ($descriptionText) {
        if ($descriptionText.Length -gt $script:WorkshopDescriptionMaxLength) {
            throw ("Description is $($descriptionText.Length) characters; Steam allows " +
                "$script:WorkshopDescriptionMaxLength. Shorten it before uploading.")
        }

        $lines += "  `"description`" `"$([string](Escape-VdfText $descriptionText))`""
        Write-Host ("Description: including $($descriptionText.Length) characters" +
            $(if ($Config.DescriptionFile) { " from $($Config.DescriptionFile)" } else { "" })) -ForegroundColor DarkGray
    }
    elseif ($Config.DescriptionFile -or $Config.Description) {
        Write-Host ("Description: NOT published; the live Steam description is left exactly as it is. " +
            "A description is configured but PublishDescription is false, which is the default so a " +
            "content push never reverts hand edits made on Steam. Set PublishDescription to true when " +
            "you intend to replace it.") -ForegroundColor DarkGray
    }
    else {
        Write-Host "Description: none configured; leaving the published description unchanged." -ForegroundColor DarkGray
    }

    if ($ChangeNote) { $lines += "  `"changenote`" `"$([string](Escape-VdfText $ChangeNote))`"" }

    $lines += "}"

    Set-Content -Path $vdfPath -Value $lines -Encoding ASCII
    return $vdfPath
}

# --- Workshop upload through the running Steam client -----------------------
#
# The default upload path. SteamCMD logs in as a second session of the same
# account, and Steam answers that by signing the desktop client out ("Session
# Replaced"): the 1.0.0.57 publish kicked the owner out of a running game. The
# Battlezone98_Modding_Toolbox already uploads through the signed-in client
# instead, by driving the game's 32-bit steam_api.dll from a helper script, so
# this calls that helper rather than keeping a second copy of it here.
#
# Only the content folder and the change note are sent. Title, description,
# tags, preview and visibility are never passed, and the helper leaves every
# field it is not given exactly as it is on Steam, so the hand-edited
# description cannot be overwritten by a content push.

$WorkshopHelperRelativePath = "bztoolbox\modules\publishing\steamworks_helper.ps1"
$WorkshopSteamErrorsRelativePath = "bztoolbox\modules\publishing\steam_errors.py"
$WorkshopUploaderToolFolder = "Battlezone 98 Redux - Uploader Tool"
# Large uploads on a slow link take a long time; the toolbox allows the same.
$WorkshopClientUploadTimeoutSeconds = 4 * 3600

# EItemUpdateStatus, as the helper reports it in its progress lines.
$WorkshopUpdateStatusNames = @{
    1 = "Preparing"
    2 = "Preparing content"
    3 = "Uploading content"
    4 = "Uploading preview"
    5 = "Committing changes"
}

function Resolve-ToolboxRepoRoot {
    return Resolve-SiblingRepoRoot "BZR_TOOLBOX_REPO" "GIT\Battlezone98_Modding_Toolbox"
}

function Get-Steam32BitPowerShell {
    $windowsDir = if ($env:WINDIR) { $env:WINDIR } elseif ($env:SystemRoot) { $env:SystemRoot } else { "C:\Windows" }
    $path = Join-Path $windowsDir "SysWOW64\WindowsPowerShell\v1.0\powershell.exe"
    if (Test-Path -LiteralPath $path) { return $path }
    return $null
}

function Get-SteamInstallRoot {
    try {
        $steamPath = (Get-ItemProperty -Path "HKCU:\Software\Valve\Steam" -Name SteamPath -ErrorAction Stop).SteamPath
        if ($steamPath) { return [System.IO.Path]::GetFullPath($steamPath) }
    }
    catch { }
    return $null
}

# The 32-bit steam_api.dll the helper drives: Battlezone 98 Redux ships one,
# and so does the official uploader tool. BZ_STEAM_API_DIR (the toolbox's own
# override) and BZR_GAME_DIR are checked first.
function Find-WorkshopSteamApiDll {
    $directories = New-Object System.Collections.Generic.List[string]
    foreach ($variable in @("BZ_STEAM_API_DIR", "BZR_GAME_DIR")) {
        $value = [Environment]::GetEnvironmentVariable($variable)
        if ($value -and $value.Trim()) { $directories.Add($value.Trim()) }
    }

    $libraryRoots = New-Object System.Collections.Generic.List[string]
    $steamRoot = Get-SteamInstallRoot
    if ($steamRoot) { $libraryRoots.Add($steamRoot) }
    $programFilesX86 = [Environment]::GetEnvironmentVariable("ProgramFiles(x86)")
    if ($programFilesX86) { $libraryRoots.Add((Join-Path $programFilesX86 "Steam")) }
    if ($steamRoot) {
        # Extra Steam libraries on other drives.
        $libraryFile = Join-Path $steamRoot "steamapps\libraryfolders.vdf"
        if (Test-Path -LiteralPath $libraryFile) {
            foreach ($match in [regex]::Matches((Get-Content -LiteralPath $libraryFile -Raw), '"path"\s+"([^"]+)"')) {
                $libraryRoots.Add(($match.Groups[1].Value -replace '\\\\', '\'))
            }
        }
    }
    foreach ($root in $libraryRoots) {
        $directories.Add((Join-Path $root "steamapps\common\Battlezone 98 Redux"))
        $directories.Add((Join-Path $root "steamapps\common\$WorkshopUploaderToolFolder"))
    }

    foreach ($directory in $directories) {
        $candidate = Join-Path $directory "steam_api.dll"
        if (Test-Path -LiteralPath $candidate) { return [System.IO.Path]::GetFullPath($candidate) }
    }
    return $null
}

# The "<prefix>NNN" interface version steam_api.dll was built against. The flat
# API calls through the vtable of that SDK, so the interface has to be asked
# for at exactly that version. Old SDKs compiled the ISteamUGC version into the
# game rather than the DLL, so executables beside it are searched too. Mirrors
# the toolbox's embedded_interface_version.
function Get-SteamInterfaceVersion {
    param(
        [string]$DllPath,
        [string]$Prefix,
        [string]$Default
    )

    $pattern = [regex]([regex]::Escape($Prefix) + '(\d{3})')
    $folder = Split-Path -Parent $DllPath
    $files = @($DllPath) + @(Get-ChildItem -LiteralPath $folder -Filter *.exe -File -ErrorAction SilentlyContinue |
        Sort-Object Name | ForEach-Object { $_.FullName })
    foreach ($file in $files) {
        try {
            # Latin-1 maps every byte to one char, so ASCII markers survive intact.
            $text = [System.Text.Encoding]::GetEncoding(28591).GetString([System.IO.File]::ReadAllBytes($file))
        }
        catch { continue }
        $versions = @($pattern.Matches($text) | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique)
        if ($versions.Count -gt 0) { return $Prefix + $versions[-1] }
    }
    return $Default
}

# $null when the Steam client looks signed in; otherwise why not. The helper
# checks again from inside Steamworks (SteamAPI_Init, BLoggedOn); this only
# fails early, before staging work is thrown away on a doomed upload.
function Get-SteamClientProblem {
    if (-not (Get-Process -Name steam -ErrorAction SilentlyContinue)) {
        return "Steam is not running. Start the Steam client and sign in with the account that owns Workshop item $WorkshopPublishedFileId, then try again."
    }
    try {
        $activeUser = (Get-ItemProperty -Path "HKCU:\Software\Valve\Steam\ActiveProcess" -Name ActiveUser -ErrorAction Stop).ActiveUser
        if (-not $activeUser) {
            return "Steam is running but not signed in. Sign in with the account that owns Workshop item $WorkshopPublishedFileId, then try again."
        }
    }
    catch {
        # Cannot tell from the registry; let SteamAPI_Init decide.
    }
    return $null
}

# Puts a helper failure into words with the toolbox's steam_errors.py, the same
# text the toolbox shows: an EResult becomes its name, meaning and fix, and a
# known helper message gains its fix. Loaded by file path so nothing else in
# the toolbox (or its dependencies) has to import.
function Get-WorkshopFailureText {
    param(
        [string]$ToolboxRoot,
        $Payload
    )

    $eresult = $null
    if ($Payload.PSObject.Properties["eresult"] -and $null -ne $Payload.eresult) { $eresult = [int]$Payload.eresult }
    $stage = if ($Payload.PSObject.Properties["stage"] -and $Payload.stage) { [string]$Payload.stage } else { "submit" }
    $message = if ($Payload.PSObject.Properties["error"] -and $Payload.error) { ([string]$Payload.error) -replace '^NOT_LOGGED_ON: ', '' } else { "" }

    $fallback = if ($message) { $message }
        elseif ($null -ne $eresult) { "Steam rejected the Workshop upload (EResult $eresult, stage $stage)." }
        else { "The Steamworks helper reported a failure without saying why." }

    $errorsModule = Join-Path $ToolboxRoot $WorkshopSteamErrorsRelativePath
    $python = Get-Command python -ErrorAction SilentlyContinue
    if (-not $python) { $python = Get-Command py -ErrorAction SilentlyContinue }
    if (-not $python -or -not (Test-Path -LiteralPath $errorsModule)) { return $fallback }

    $script = @'
import base64, importlib.util, sys
spec = importlib.util.spec_from_file_location("steam_errors", sys.argv[1])
errors = importlib.util.module_from_spec(spec)
spec.loader.exec_module(errors)
code, stage, message = sys.argv[2], sys.argv[3], sys.argv[4]
if message != "-":
    message = base64.b64decode(message).decode("utf-8")
    print(errors.explain_steamworks_message(message))
else:
    print(errors.describe_eresult(int(code), stage))
'@
    $codeArgument = if ($null -ne $eresult) { [string]$eresult } else { "2" }
    # Base64 so quotes survive Windows PowerShell's native argument passing,
    # which also drops a blank argument; "-" stands for none.
    $messageArgument = if ($message) { [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($message)) } else { "-" }
    try {
        $text = @(& $python.Source -I -c $script $errorsModule $codeArgument $stage $messageArgument 2>$null)
        if ($LASTEXITCODE -eq 0 -and $text.Count -gt 0) { return ($text -join "`n") }
    }
    catch { }
    return $fallback
}

# Everything the client upload needs, resolved without contacting Steam. Throws
# with the reason when something is missing. Shared by the upload and the dry run.
function Get-WorkshopClientUploadPlan {
    param(
        $Config,
        [string]$ChangeNote
    )

    $toolboxRoot = Resolve-ToolboxRepoRoot
    $helper = Join-Path $toolboxRoot $WorkshopHelperRelativePath
    if (-not (Test-Path -LiteralPath $helper)) {
        throw ("The Modding Toolbox Steamworks helper was not found at '$helper'. Check out " +
            "Battlezone98_Modding_Toolbox beside this repository or set BZR_TOOLBOX_REPO to its root.")
    }
    $powershell32 = Get-Steam32BitPowerShell
    if (-not $powershell32) {
        throw "32-bit Windows PowerShell (SysWOW64) was not found; the Steamworks helper needs it to load the game's 32-bit steam_api.dll."
    }
    $dll = Find-WorkshopSteamApiDll
    if (-not $dll) {
        throw ("No Battlezone 98 Redux steam_api.dll was found (Steam game folder or the official uploader tool). " +
            "Install the Steam copy of the game, or set BZ_STEAM_API_DIR to the folder holding its steam_api.dll.")
    }
    $ugcVersion = Get-SteamInterfaceVersion -DllPath $dll -Prefix "STEAMUGC_INTERFACE_VERSION"
    if (-not $ugcVersion) { throw "Could not tell which ISteamUGC version '$dll' was built for." }

    $contentFolder = [System.IO.Path]::GetFullPath([string]$Config.ContentFolder)
    $b64 = { param($text) [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($text)) }
    # Content and change note only. Every flag left out keeps Steam's copy.
    # Windows PowerShell's -File drops an empty argument, which would let the
    # flag before it swallow the next flag, so a blank note is not passed.
    $arguments = @(
        "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass",
        "-File", $helper,
        "-DllPath", $dll,
        "-AppId", $WorkshopAppId,
        # The item was created by the BZR Uploader Tool, app 450970 (Steam's
        # creator_app_id), not 301650. That only matters for the preview, which
        # Send-WorkshopPreview sends separately.
        "-InitAppId", $WorkshopAppId,
        "-ItemId", $WorkshopPublishedFileId,
        "-UgcVersion", $ugcVersion,
        "-UtilsVersion", (Get-SteamInterfaceVersion -DllPath $dll -Prefix "SteamUtils" -Default "SteamUtils008"),
        "-UserVersion", (Get-SteamInterfaceVersion -DllPath $dll -Prefix "SteamUser" -Default "SteamUser019"),
        "-TimeoutSeconds", [string]$WorkshopClientUploadTimeoutSeconds,
        "-ContentB64", (& $b64 $contentFolder)
    )
    if ($ChangeNote) { $arguments += @("-NoteB64", (& $b64 $ChangeNote)) }
    # The description goes only when PublishDescription opts in; the helper
    # leaves Steam's copy alone when the flag is absent.
    $descriptionText = Get-WorkshopDescriptionText -Config $Config
    if ($descriptionText) {
        if ($descriptionText.Length -gt $script:WorkshopDescriptionMaxLength) {
            throw ("Description is $($descriptionText.Length) characters; Steam allows " +
                "$script:WorkshopDescriptionMaxLength. Shorten it before uploading.")
        }
        $arguments += @("-DescriptionB64", (& $b64 $descriptionText))
    }

    return [pscustomobject]@{
        ToolboxRoot = $toolboxRoot
        Helper = $helper
        PowerShell32 = $powershell32
        DllPath = $dll
        UgcVersion = $ugcVersion
        ContentFolder = $contentFolder
        Arguments = $arguments
    }
}

function Write-WorkshopPublishScopeNote {
    param($Config)

    if ($Config.PublishDescription) {
        $descriptionText = Get-WorkshopDescriptionText -Config $Config
        Write-Host ("Sending: content folder, change note and the description ($($descriptionText.Length) characters" +
            $(if ($Config.DescriptionFile) { " from $($Config.DescriptionFile)" } else { "" }) +
            "), replacing the live one. Title, tags, preview and visibility are left exactly as they are on Steam.") -ForegroundColor Yellow
    }
    else {
        Write-Host ("Sending: content folder and change note only. Title, description, tags, preview and " +
            "visibility are left exactly as they are on Steam.") -ForegroundColor DarkGray
    }
    $preview = Get-WorkshopPreviewToSend -Config $Config
    if ($preview) { Write-Host "The preview image is then replaced with $($preview.File)." -ForegroundColor Yellow }
}

# Opt-in: PreviewFile in workshop.config.json replaces the item's preview image
# after the content upload. It is its own submit because Steam applies a preview
# only from the app that created the item (450970, the BZR Uploader Tool); sent
# as 301650 it returns EResult 1 but Steam keeps the old picture. A failure only
# warns: the content is already published. An unchanged file is not sent again.
$WorkshopCreatorAppId = "450970"
$WorkshopPreviewMaxBytes = 1MB

function Get-WorkshopPreviewToSend {
    param($Config)

    $file = [string]$Config.PreviewFile
    if (-not $file) { return $null }
    if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { throw "PreviewFile not found: $file" }
    if ([System.IO.Path]::GetExtension($file).ToLowerInvariant() -notin @(".gif", ".jpg", ".jpeg", ".png")) {
        throw "PreviewFile must be a GIF, JPG or PNG: $file"
    }
    if ((Get-Item -LiteralPath $file).Length -ge $WorkshopPreviewMaxBytes) {
        throw "PreviewFile must be under 1 MB for Steam: $file"
    }
    $hash = (Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash
    $receipt = Join-Path $WorkshopLocalRoot "last_preview.json"
    if ((Test-Path -LiteralPath $receipt) -and (Get-Content -LiteralPath $receipt -Raw | ConvertFrom-Json).Sha256 -eq $hash) {
        return $null
    }
    return [pscustomobject]@{ File = [System.IO.Path]::GetFullPath($file); Sha256 = $hash; Receipt = $receipt }
}

function Get-WorkshopPreviewArguments {
    param($Plan, $Preview)

    # The shared flags up to -ContentB64, so no content, note or description goes along.
    $arguments = @($Plan.Arguments[0..([array]::IndexOf($Plan.Arguments, "-ContentB64") - 1)])
    $arguments[[array]::IndexOf($arguments, "-InitAppId") + 1] = $WorkshopCreatorAppId
    return $arguments + @("-PreviewB64", [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($Preview.File)))
}

function Send-WorkshopPreview {
    param($Plan, $Preview)

    try {
        Write-Host "Updating the Workshop preview image: $($Preview.File)" -ForegroundColor Cyan
        $lines = @(& $Plan.PowerShell32 @(Get-WorkshopPreviewArguments -Plan $Plan -Preview $Preview) 2>&1 | ForEach-Object { ([string]$_).Trim() })
        $lines | Set-Content -LiteralPath (Join-Path $WorkshopLocalRoot "last_preview_upload.log") -Encoding UTF8
        $result = $lines | Where-Object { $_.StartsWith('{"ok"') } | Select-Object -Last 1
        if (-not $result) { throw "the helper gave no result" }
        $payload = $result | ConvertFrom-Json
        if (-not $payload.ok) { throw (Get-WorkshopFailureText -ToolboxRoot $Plan.ToolboxRoot -Payload $payload) }
        [ordered]@{ File = $Preview.File; Sha256 = $Preview.Sha256; SentAt = (Get-Date).ToString("o") } | ConvertTo-Json |
            Set-Content -LiteralPath $Preview.Receipt -Encoding UTF8
        Write-Host "Preview image sent. Check it on the item page: Steam can report success and keep the old one." -ForegroundColor Green
        return $true
    }
    catch {
        Write-Host ("Warning: the preview image was not updated (a content upload before it stays published): $($_.Exception.Message) " +
            "See '$(Join-Path $WorkshopLocalRoot "last_preview_upload.log")'.") -ForegroundColor Yellow
        return $false
    }
}

# -workshop-preview: only the preview image, no content, note or gate.
function Invoke-WorkshopPreviewOnly {
    $cfg = Get-PublishConfig
    if (-not $cfg) { return $false }
    if (-not $cfg.PreviewFile) { throw "Set PreviewFile in workshop.config.json first." }
    $preview = Get-WorkshopPreviewToSend -Config $cfg
    if (-not $preview) { Write-Host "This preview image was already sent; nothing to do." -ForegroundColor Green; return $true }
    $problem = Get-SteamClientProblem
    if ($problem) { throw $problem }
    [System.IO.Directory]::CreateDirectory($WorkshopLocalRoot) | Out-Null
    return (Send-WorkshopPreview -Plan (Get-WorkshopClientUploadPlan -Config $cfg) -Preview $preview)
}

function Invoke-WorkshopClientUpload {
    param(
        [string]$ChangeNote,
        $Config
    )

    $cfg = $Config
    if (-not $cfg) { $cfg = Get-PublishConfig }
    if (-not $cfg) { return }

    if (-not (Test-Path $cfg.ContentFolder)) {
        throw "ContentFolder not found: $($cfg.ContentFolder). Build the validated Workshop staging payload first."
    }
    $problem = Get-SteamClientProblem
    if ($problem) { throw $problem }

    $plan = Get-WorkshopClientUploadPlan -Config $cfg -ChangeNote $ChangeNote
    $preview = Get-WorkshopPreviewToSend -Config $cfg
    Write-WorkshopPublishScopeNote -Config $cfg

    [System.IO.Directory]::CreateDirectory($WorkshopLocalRoot) | Out-Null
    $uploadLog = Join-Path $WorkshopLocalRoot ("steamclient_upload_" + (Get-Date -Format "yyyyMMdd_HHmmss") + ".log")
    Write-Host "Uploading app $WorkshopAppId item $WorkshopPublishedFileId to Steam Workshop through the running Steam client..." -ForegroundColor Cyan
    Write-Host "  helper: $($plan.Helper)" -ForegroundColor DarkGray
    Write-Host "  steam_api.dll: $($plan.DllPath) ($($plan.UgcVersion))" -ForegroundColor DarkGray

    # The helper prints one JSON object per line: progress while uploading and
    # a final {"ok": ...}. Anything else (a PowerShell error) is kept for the log.
    $payload = $null
    $lastProgress = ""
    $other = New-Object System.Collections.Generic.List[string]
    & $plan.PowerShell32 @($plan.Arguments) 2>&1 | ForEach-Object {
        $line = ([string]$_).Trim()
        Add-Content -LiteralPath $uploadLog -Value $line -Encoding UTF8
        if (-not $line.StartsWith("{")) {
            if ($line) { $other.Add($line) }
            return
        }
        try { $data = $line | ConvertFrom-Json }
        catch { $other.Add($line); return }

        if ($data.PSObject.Properties["progress"]) {
            $status = [int]$data.progress.status
            $statusName = if ($WorkshopUpdateStatusNames.ContainsKey($status)) { $WorkshopUpdateStatusNames[$status] } else { "Status $status" }
            $total = [double]$data.progress.total
            $text = if ($total -gt 0) {
                "{0}: {1:N1} / {2:N1} MB ({3:P0})" -f $statusName, ([double]$data.progress.processed / 1MB), ($total / 1MB), ([double]$data.progress.processed / $total)
            } else { $statusName }
            if ($text -ne $lastProgress) { Write-Host "  $text" -ForegroundColor DarkCyan; $lastProgress = $text }
        }
        elseif ($data.PSObject.Properties["ok"]) {
            $payload = $data
        }
    }
    $exitCode = $LASTEXITCODE

    if (-not $payload) {
        $detail = if ($other.Count -gt 0) { ": " + $other[$other.Count - 1] } else { "" }
        throw "The Steamworks helper exited with code $exitCode and no result$detail. See '$uploadLog'."
    }
    if (-not $payload.ok) {
        $reason = Get-WorkshopFailureText -ToolboxRoot $plan.ToolboxRoot -Payload $payload
        throw "Workshop upload FAILED. Nothing was published.`n$reason`nSee '$uploadLog'."
    }
    if ($payload.PSObject.Properties["needs_legal_agreement"] -and $payload.needs_legal_agreement) {
        Write-Host ("Steam reports the Workshop legal agreement is not accepted for this account; the item " +
            "stays hidden until it is: https://steamcommunity.com/sharedfiles/workshoplegalagreement") -ForegroundColor Yellow
    }

    $receipt = [ordered]@{
        AppId = $WorkshopAppId
        PublishedFileId = $WorkshopPublishedFileId
        UploadedAt = (Get-Date).ToString("o")
        Method = "steam-client"
        ChangeNote = $ChangeNote
        ContentFolder = [string]$cfg.ContentFolder
        ContentManifest = (Join-Path $WorkshopLocalRoot "content_manifest.sha256")
        SteamApiDll = $plan.DllPath
        UploadLog = $uploadLog
    }
    $receipt | ConvertTo-Json -Depth 4 |
        Set-Content -LiteralPath (Join-Path $WorkshopLocalRoot "last_upload.json") -Encoding UTF8
    Write-Host "Workshop upload succeeded for item $WorkshopPublishedFileId (EResult 1)." -ForegroundColor Green
    if ($preview) { Send-WorkshopPreview -Plan $plan -Preview $preview | Out-Null }
}

function Invoke-WorkshopUpload {
    param(
        [string]$ChangeNote,
        $Config,
        [switch]$UseSteamCmd
    )

    if (-not $UseSteamCmd) {
        Invoke-WorkshopClientUpload -ChangeNote $ChangeNote -Config $Config
        return
    }
    Invoke-WorkshopSteamCmdUpload -ChangeNote $ChangeNote -Config $Config
}

# Opt-in only (-steamcmd), for a machine with no desktop Steam client. SteamCMD
# signs in as its own session, which signs the desktop client of the same
# account out: never use it on a machine where that account is playing.
function Invoke-WorkshopSteamCmdUpload {
    param(
        [string]$ChangeNote,
        $Config
    )

    $cfg = $Config
    if (-not $cfg) {
        $cfg = Get-PublishConfig -RequireSteamCmd -RequireSteamUser
    }
    if (-not $cfg) { return }

    if (-not (Test-Path $cfg.ContentFolder)) {
        Write-Error "ContentFolder not found: $($cfg.ContentFolder). Build the validated Workshop staging payload first."
        return
    }

    Write-Host ("Warning: -steamcmd signs in as a second session and will sign the desktop Steam client " +
        "of '$($cfg.SteamUser)' out, including any running game.") -ForegroundColor Yellow
    $vdfPath = Write-WorkshopVdf -Config $cfg -ChangeNote $ChangeNote

    $steamArgs = @(
        "+@ShutdownOnFailedCommand", "1",
        "+login", [string]$cfg.SteamUser,
        "+workshop_build_item", $vdfPath,
        "+quit"
    )

    [System.IO.Directory]::CreateDirectory($WorkshopLocalRoot) | Out-Null
    $uploadLog = Join-Path $WorkshopLocalRoot ("steamcmd_upload_" + (Get-Date -Format "yyyyMMdd_HHmmss") + ".log")
    Write-Host "Uploading app $WorkshopAppId item $WorkshopPublishedFileId to Steam Workshop..." -ForegroundColor Cyan
    $output = @(& $cfg.SteamCmdPath @steamArgs 2>&1)
    $exitCode = $LASTEXITCODE
    $output | Tee-Object -FilePath $uploadLog | ForEach-Object { Write-Host $_ }

    $outputText = $output -join "`n"
    if ($exitCode -ne 0 -or $outputText -match '(?i)(ERROR!|FAILED\s*\()') {
        throw "SteamCMD Workshop upload failed with exit code $exitCode. See '$uploadLog'."
    }

    $receipt = [ordered]@{
        AppId = $WorkshopAppId
        PublishedFileId = $WorkshopPublishedFileId
        UploadedAt = (Get-Date).ToString("o")
        ChangeNote = $ChangeNote
        ContentFolder = [string]$cfg.ContentFolder
        ContentManifest = (Join-Path $WorkshopLocalRoot "content_manifest.sha256")
        SteamCmdLog = $uploadLog
    }
    $receipt | ConvertTo-Json -Depth 4 |
        Set-Content -LiteralPath (Join-Path $WorkshopLocalRoot "last_upload.json") -Encoding UTF8
    Write-Host "Workshop upload command completed for item $WorkshopPublishedFileId." -ForegroundColor Green
}

function Initialize-WorkshopAuth {
    $cfg = Get-PublishConfig -RequireSteamCmd -RequireSteamUser
    if (-not $cfg) { return }

    Write-Host ("Only the -steamcmd upload path needs this. The default upload uses the running Steam " +
        "client and needs no separate login. SteamCMD signing in signs the desktop client out.") -ForegroundColor Yellow

    Write-Host "Starting interactive SteamCMD authentication for '$($cfg.SteamUser)'." -ForegroundColor Cyan
    Write-Host "SteamCMD may request your password and Steam Guard code; neither is stored in this repository." -ForegroundColor Yellow
    & $cfg.SteamCmdPath "+login" ([string]$cfg.SteamUser) "+quit"
    if ($LASTEXITCODE -ne 0) {
        throw "SteamCMD authentication bootstrap failed with exit code $LASTEXITCODE."
    }
}

# ------------------------------------------------------- release stress gate --
#
# Every Workshop release needs a passing Tools\ReleaseStress\Invoke-ReleaseStress.ps1 run on the exact
# candidate. A PASS writes Local\ReleaseStress\last-pass.json (HEAD + Bin\ hashes); the upload refuses
# unless that record matches this checkout (later commits may touch only non-shipping files), or the
# caller passes -hotfix "<reason>" (recorded).
function Get-ReleaseGateStatus {
    $passFile = Join-Path $RepoRoot "Local\ReleaseStress\last-pass.json"
    if (-not (Test-Path -LiteralPath $passFile)) {
        return [pscustomobject]@{ Ok = $false; Reason = "no passing release stress run recorded ($passFile)" }
    }
    try { $pass = Get-Content -LiteralPath $passFile -Raw | ConvertFrom-Json }
    catch { return [pscustomobject]@{ Ok = $false; Reason = "last-pass.json is unreadable: $($_.Exception.Message)" } }

    $head = (& git -C $RepoRoot rev-parse HEAD 2>$null | Out-String).Trim()
    if (-not $head) { return [pscustomobject]@{ Ok = $false; Reason = "git rev-parse HEAD failed" } }
    if ($pass.cr_head -ne $head) {
        # A later commit (the PR merge, a CHANGELOG line, docs) keeps the pass only if every path it
        # touches is on this allow-list of files that never ship. Anything else needs a new run.
        # Docs\openshim_support_* is the exception: Workshop staging ships it.
        $changed = @(& git -C $RepoRoot -c core.quotepath=false diff --no-renames --name-only "$($pass.cr_head)" $head 2>$null)
        if ($LASTEXITCODE -ne 0) {
            return [pscustomobject]@{ Ok = $false; Reason = "last pass was for commit $($pass.cr_head), which git cannot diff against HEAD $head" }
        }
        $shipped = @($changed | Where-Object { $_ -and (($_ -notmatch '^(Docs|docs|\.github)/' -and $_ -notmatch '^[^/]+\.md$') -or $_ -match '^Docs/openshim_support_') })
        if ($shipped.Count -gt 0) {
            return [pscustomobject]@{ Ok = $false; Reason = "files outside Docs\ and *.md changed since the passing run on $($pass.cr_head): $(($shipped | Select-Object -First 5) -join ', ')" }
        }
    }
    if (@(& git -C $RepoRoot status --porcelain --untracked-files=no 2>$null).Count -gt 0) {
        return [pscustomobject]@{ Ok = $false; Reason = "tracked files changed since HEAD $head; the pass covers only the committed candidate" }
    }
    if (Test-Path -LiteralPath (Join-Path $RepoRoot "Local\ReleaseStress\pending-restore.json")) {
        return [pscustomobject]@{ Ok = $false; Reason = "a stress run left its test settings in place; run Invoke-ReleaseStress.ps1 -Restore first" }
    }
    if (-not $pass.bin_hashes -or @($pass.bin_hashes.PSObject.Properties).Count -eq 0) {
        return [pscustomobject]@{ Ok = $false; Reason = "last-pass.json has no Bin\ hashes" }
    }
    foreach ($entry in $pass.bin_hashes.PSObject.Properties) {
        $file = Join-Path $RepoRoot "Bin\$($entry.Name)"
        $now = if (Test-Path -LiteralPath $file) { (Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash } else { "MISSING" }
        if ($now -ne $entry.Value) {
            return [pscustomobject]@{ Ok = $false; Reason = "Bin\$($entry.Name) changed since the passing run" }
        }
    }
    [pscustomobject]@{ Ok = $true; Reason = "passed $($pass.timestamp) on $head ($($pass.report))" }
}

function Confirm-ReleaseGate {
    param([string]$Message)
    $gate = Get-ReleaseGateStatus
    if ($gate.Ok) {
        Write-Host "Release stress gate: $($gate.Reason)" -ForegroundColor Green
        return $Message
    }
    if (-not $script:HotfixReason) {
        throw ("Release stress gate: $($gate.Reason). Run Tools\ReleaseStress\Invoke-ReleaseStress.ps1 on this " +
            "exact commit and fix what it finds, or, for a hotfix, pass -hotfix `"<reason>`" (Docs\RELEASE_STRESS_TEST.md).")
    }
    Write-Host "HOTFIX override: release stress test skipped. Reason: $script:HotfixReason" -ForegroundColor Yellow
    Write-Host "  (gate said: $($gate.Reason))" -ForegroundColor DarkGray
    New-Item -ItemType Directory -Force -Path $WorkshopLocalRoot | Out-Null
    [ordered]@{ when = (Get-Date).ToString("o"); head = (& git -C $RepoRoot rev-parse HEAD 2>$null | Out-String).Trim(); hotfix_reason = $script:HotfixReason; gate = $gate.Reason } |
        ConvertTo-Json | Set-Content -LiteralPath (Join-Path $WorkshopLocalRoot "release_gate_override.json") -Encoding UTF8
    return "$Message [HOTFIX, release stress test skipped: $script:HotfixReason]"
}

function Build-WorkshopPackage {
    param(
        [string]$Message,
        [switch]$UseSteamCmd
    )

    $cfg = Get-PublishConfig
    if (-not $cfg) { return }

    $gate = Get-ReleaseGateStatus
    if ($gate.Ok) { Write-Host "Release stress gate: $($gate.Reason)" -ForegroundColor Green }
    else { Write-Host "Release stress gate would BLOCK -workshop-upload: $($gate.Reason)" -ForegroundColor Yellow }
    if (-not $Message) {
        $Message = "Campaign Reimagined update " + (Get-Date -Format "yyyy-MM-dd HH:mm")
    }

    $build = Build-WorkshopContent -Config $cfg
    if (-not $build) { return }
    if ($UseSteamCmd) {
        $vdfPath = Write-WorkshopVdf -Config $cfg -ChangeNote $Message
        Write-Host "Workshop dry run complete. SteamCMD upload VDF: $vdfPath" -ForegroundColor Green
        return $build
    }

    # Resolve the Steam-client upload exactly as -workshop-upload would, short
    # of running the helper, so a missing toolbox or DLL shows up here.
    $plan = Get-WorkshopClientUploadPlan -Config $cfg -ChangeNote $Message
    Write-WorkshopPublishScopeNote -Config $cfg
    Write-Host "Steam-client upload plan (not run):" -ForegroundColor Cyan
    Write-Host "  helper: $($plan.Helper)" -ForegroundColor DarkGray
    Write-Host "  steam_api.dll: $($plan.DllPath) ($($plan.UgcVersion))" -ForegroundColor DarkGray
    Write-Host "  content: $($plan.ContentFolder)" -ForegroundColor DarkGray
    Write-Host "  change note: $Message" -ForegroundColor DarkGray
    $problem = Get-SteamClientProblem
    if ($problem) {
        Write-Host "  Steam client: $problem" -ForegroundColor Yellow
    }
    else {
        Write-Host "  Steam client: running and signed in." -ForegroundColor DarkGray
    }
    Write-Host "Workshop dry run complete." -ForegroundColor Green
    return $build
}

function Publish-All {
    param(
        [string]$Message,
        [switch]$UseSteamCmd
    )

    if ($UseSteamCmd) {
        $cfg = Get-PublishConfig -RequireSteamCmd -RequireSteamUser
    }
    else {
        $cfg = Get-PublishConfig
    }
    if (-not $cfg) { return }
    if (-not $Message) {
        $Message = "Campaign Reimagined update " + (Get-Date -Format "yyyy-MM-dd HH:mm")
    }

    $Message = Confirm-ReleaseGate -Message $Message

    if (-not $UseSteamCmd) {
        # Fail before staging, not after it, when the upload cannot happen.
        $problem = Get-SteamClientProblem
        if ($problem) { throw $problem }
        Get-WorkshopClientUploadPlan -Config $cfg -ChangeNote $Message | Out-Null
    }

    $build = Build-WorkshopContent -Config $cfg
    if (-not $build) { return }
    Invoke-WorkshopUpload -ChangeNote $Message -Config $cfg -UseSteamCmd:$UseSteamCmd
}

function Show-Menu {
    Clear-Host
    Write-Host "==========================================" -ForegroundColor Cyan
    Write-Host "  Campaign Reimagined - Mod Manager" -ForegroundColor Cyan
    Write-Host "==========================================" -ForegroundColor Cyan
    Write-Host ""
    $runtimeDirDisplay = Resolve-RuntimeModDir
    if (-not $runtimeDirDisplay) { $runtimeDirDisplay = "<not found - will resolve on deploy>" }

    Write-Host "Current Workflow:" -ForegroundColor Yellow
    Write-Host "  - Repo root = Canonical source tree (edit here)" -ForegroundColor DarkGray
    Write-Host "  - GOG working deploy target = $runtimeDirDisplay" -ForegroundColor DarkGray
    Write-Host "  - Steam = final verification after Workshop upload/download" -ForegroundColor DarkGray
    Write-Host ""
    Write-Host "1. Sync To Source (Pull GOG working runtime -> source tree)"
    Write-Host "2. Deploy GOG Test Mod (Flatten source tree -> GOG mods install)"
    Write-Host "3. Workshop Upload (clean staging + validation + upload via the running Steam client)"
    Write-Host "4. Sync from Runtime only (same as option 1)"
    Write-Host "5. Workshop Dry Run (clean staging + upload plan only)"
    Write-Host "6. SteamCMD Authentication Bootstrap (-steamcmd uploads only)"
    Write-Host "7. Prepare Update (build DLLs, check, deploy/test GOG, make all bundles)"
    Write-Host "8. Initialize local release/build configuration"
    Write-Host "Q. Quit"
    Write-Host ""
    
    $choice = Read-Host "Select an option"
    
    switch ($choice) {
        "1" { Sync-ToSource; Pause; Show-Menu }
        "2" { Deploy-PackagedMod; Pause; Show-Menu }
        "3" { Publish-All; Pause; Show-Menu }
        "4" { Sync-FromRuntime; Pause; Show-Menu }
        "5" { Build-WorkshopPackage; Pause; Show-Menu }
        "6" { Initialize-WorkshopAuth; Pause; Show-Menu }
        "7" { $note = Read-Host "Update change note"; Invoke-PrepareUpdateAction -ActionArguments @($note); Pause; Show-Menu }
        "8" { Initialize-ReleaseConfig; Pause; Show-Menu }
        "Q" { exit }
        "q" { exit }
        default { Write-Host "Invalid option." -ForegroundColor Red; Pause; Show-Menu }
    }
}

# Regenerate the shipping lock from what is in the repo right now, and show what
# that changes about the install. This is the deliberate, reviewable step that
# admits a new file into players' installs -- or drops one.
function Invoke-BlessShipping {
    param([switch]$AllowRemovals)

    Write-Host "Rebuilding the shipping lock from $SourceDir ..." -ForegroundColor Cyan

    $previous = Get-ShippingLock
    $entries = @{}
    $collisions = @{}

    foreach ($file in @(Get-ManagedSourceFilesUnfiltered)) {
        $sourceRelative = Get-RelativePathFromBase $SourceDir $file.FullName
        foreach ($runtimeRelative in Get-DeployRelativePathsFromSourcePath $file.FullName) {
            if (-not $collisions.ContainsKey($runtimeRelative)) {
                $collisions[$runtimeRelative] = New-Object System.Collections.Generic.List[string]
            }
            $collisions[$runtimeRelative].Add($sourceRelative)
            $entries[$sourceRelative] = $runtimeRelative
        }
    }

    # Deploy flattens most of the tree to a bare filename, so two source files
    # sharing a basename land on one runtime path and whichever is copied last
    # silently wins. Refuse to bless that rather than encode it.
    $clashes = @($collisions.Keys | Where-Object { $collisions[$_].Count -gt 1 } | Sort-Object)
    if ($clashes.Count -gt 0) {
        Write-Host ""
        Write-Host "Refusing to bless: $($clashes.Count) runtime path(s) claimed by more than one source file." -ForegroundColor Red
        foreach ($runtimeRelative in $clashes) {
            Write-Host "    $runtimeRelative" -ForegroundColor Red
            foreach ($sourceRelative in $collisions[$runtimeRelative]) {
                Write-Host "        <- $sourceRelative" -ForegroundColor DarkYellow
            }
        }
        Write-Host "  Rename or remove one side of each pair, then bless again." -ForegroundColor Red
        return $false
    }

    # Lowercased ordinal: Sort-Object follows the host's culture and PowerShell
    # edition, and the Python tools that insert lock entries compare .lower().
    $orderedSources = [string[]]@($entries.Keys)
    $sortKeys = [string[]]@($orderedSources | ForEach-Object { $_.ToLowerInvariant() })
    [Array]::Sort($sortKeys, $orderedSources, [StringComparer]::Ordinal)
    $ordered = @($orderedSources | ForEach-Object {
        [pscustomobject]@{ source = $_; runtime = $entries[$_] }
    })

    # Membership is compared before anything is written. -bless rebuilds the
    # lock by scanning disk, so a generated or not-yet-populated tree that this
    # machine happens to lack is silently dropped from the shipping set -- and
    # the only evidence is a removal line in a diff that can run to tens of
    # thousands of lines. That is how 1532 capped chunk meshes were deleted
    # from the lock in one run: they were gitignored, absent from a fresh
    # worktree, and nothing stopped the rebuild.
    #
    # Adding files is safe and stays silent. Removing them requires saying so.
    $removedEarly = @()
    if ($previous) {
        $afterEarly = [System.Collections.Generic.HashSet[string]]::new([string[]]@($entries.Keys))
        $removedEarly = @($previous.BySource.Keys | Where-Object { -not $afterEarly.Contains($_) } | Sort-Object)
    }

    if ($removedEarly.Count -gt 0 -and -not $AllowRemovals) {
        Write-Host ""
        Write-Host "Refusing to bless: $($removedEarly.Count) file(s) would be REMOVED from the shipping set." -ForegroundColor Red
        $preview = $removedEarly | Select-Object -First 15
        foreach ($relativePath in $preview) {
            Write-Host "    - $relativePath" -ForegroundColor DarkYellow
        }
        if ($removedEarly.Count -gt $preview.Count) {
            Write-Host "    ... and $($removedEarly.Count - $preview.Count) more" -ForegroundColor DarkYellow
        }
        Write-Host ""
        Write-Host "  These are in the lock but were not found on disk. Usually that means" -ForegroundColor Red
        Write-Host "  this working tree is missing them, not that they should stop shipping:" -ForegroundColor Red
        Write-Host "  a generated tree that has not been built here, or a checkout that never" -ForegroundColor Red
        Write-Host "  had them. Restore them and bless again." -ForegroundColor Red
        Write-Host ""
        Write-Host "  If they really should stop shipping, say so:" -ForegroundColor Cyan
        Write-Host "      Manage-CampaignFiles.ps1 -bless -allow-removals" -ForegroundColor Cyan
        Write-Host ""
        Write-Host "  The lock was NOT modified." -ForegroundColor Green
        return $false
    }

    $lockPath = Get-ShippingLockPath
    $lockDir = Split-Path $lockPath -Parent
    if (-not (Test-Path -LiteralPath $lockDir)) {
        New-Item -ItemType Directory -Force -Path $lockDir | Out-Null
    }

    # Written by hand, not ConvertTo-Json: its layout differs between PowerShell
    # 5.1 and 7, and each switch rewrote every line of the lock. This matches
    # json.dumps(indent=2), which Tools/Terrain/Apply-ActMaps.py and Build-TerrainShape.py use.
    $jsonString = { param($value) '"' + $value.Replace('\', '\\').Replace('"', '\"') + '"' }
    $comment = "Explicit list of what Campaign Reimagined installs. Membership only, no hashes: editing a shipped file is free, adding or removing one is a reviewable diff. Regenerate with Manage-CampaignFiles.ps1 -bless."
    $fileBlocks = @($ordered | ForEach-Object {
        "    {`n      `"source`": $(& $jsonString $_.source),`n      `"runtime`": $(& $jsonString $_.runtime)`n    }"
    })
    $lockText = "{`n  `"comment`": $(& $jsonString $comment),`n  `"count`": $($ordered.Count),`n  `"files`": [`n" +
        ($fileBlocks -join ",`n") + "`n  ]`n}`n"
    # No BOM: the Python validators read this with json.loads(read_text()).
    [System.IO.File]::WriteAllText($lockPath, $lockText, [System.Text.UTF8Encoding]::new($false))

    if ($previous) {
        $before = [System.Collections.Generic.HashSet[string]]::new([string[]]@($previous.BySource.Keys))
        $after = [System.Collections.Generic.HashSet[string]]::new([string[]]@($entries.Keys))
        $added = @($entries.Keys | Where-Object { -not $before.Contains($_) } | Sort-Object)
        $removed = @($previous.BySource.Keys | Where-Object { -not $after.Contains($_) } | Sort-Object)

        Write-Host ""
        Write-Host "Shipping lock: $($previous.Count) -> $($ordered.Count) files" -ForegroundColor Cyan
        foreach ($relativePath in $added) {
            Write-Host "    + $relativePath" -ForegroundColor Green
        }
        foreach ($relativePath in $removed) {
            Write-Host "    - $relativePath" -ForegroundColor DarkYellow
        }
        if ($removed.Count -gt 0) {
            Write-Host "  $($removed.Count) file(s) removed because -allow-removals was passed." -ForegroundColor Yellow
        }
        if ($added.Count -eq 0 -and $removed.Count -eq 0) {
            Write-Host "    (no membership change)" -ForegroundColor DarkGray
        }
    }
    else {
        Write-Host ""
        Write-Host "Created $ShippingLockRelativePath with $($ordered.Count) files." -ForegroundColor Green
    }

    Write-Host ""
    Write-Host "Review the diff of $ShippingLockRelativePath before committing." -ForegroundColor Cyan
    return $true
}

# Read-only comparison of the installed runtime against the lock. Answers "is my
# install clean?" without writing anything, which -deploy cannot do.
function Invoke-VerifyInstall {
    # -InstallOnly judges the runtime alone: is what got installed what the lock
    # says should be installed? Standalone -verify also demands the repository's
    # own bookkeeping be tidy, which is a stricter and different question --
    # unblessed source files are normal on any machine that has run the sibling
    # OpenShim deploy, and failing a deploy over them only teaches people to
    # pass -no-verify.
    param([switch]$InstallOnly)

    $runtimeDir = Resolve-RuntimeModDir
    if (-not $runtimeDir) {
        Write-Host "No runtime mod directory found. Expected '$DefaultTestingRuntimeDir'." -ForegroundColor Red
        return $false
    }

    Write-Host "Verifying $runtimeDir against the shipping lock..." -ForegroundColor Cyan
    $resolved = Resolve-ShippingSet
    Write-ShippingSetReport $resolved

    $expected = @{}
    $absent = New-Object System.Collections.Generic.List[string]
    $changed = New-Object System.Collections.Generic.List[string]

    foreach ($file in $resolved.Files) {
        foreach ($runtimeRelative in Get-DeployRelativePathsFromSourcePath $file.FullName) {
            $expected[$runtimeRelative] = $true
            $runtimePath = Join-Path $runtimeDir $runtimeRelative
            if (-not (Test-Path -LiteralPath $runtimePath)) {
                $absent.Add($runtimeRelative)
                continue
            }
            if ((Test-FilesMatchByHash $file.FullName $runtimePath) -eq $false) {
                $changed.Add($runtimeRelative)
            }
        }
    }

    $extra = New-Object System.Collections.Generic.List[string]
    foreach ($runtimeFile in @(Get-ManagedFlatFiles $runtimeDir; Get-StructuredRuntimeFiles $runtimeDir)) {
        $runtimeRelative = Get-RelativePathFromBase $runtimeDir $runtimeFile.FullName
        if (-not $runtimeRelative) { continue }
        if ($expected.ContainsKey($runtimeRelative)) { continue }
        if (Is-PreservedRuntimeRelativePath $runtimeRelative) { continue }
        $extra.Add($runtimeRelative)
    }

    Write-Host ""
    Write-Host "  shipped files expected : $($expected.Count)" -ForegroundColor Cyan
    Write-Host "  missing from install   : $($absent.Count)"   -ForegroundColor $(if ($absent.Count) { "Red" } else { "Green" })
    Write-Host "  content differs        : $($changed.Count)"  -ForegroundColor $(if ($changed.Count) { "Yellow" } else { "Green" })
    Write-Host "  unexpected in install  : $($extra.Count)"    -ForegroundColor $(if ($extra.Count) { "Yellow" } else { "Green" })

    if ($absent.Count) {
        Write-Host ""
        Write-Host "MISSING:" -ForegroundColor Red
        foreach ($p in ($absent | Sort-Object)) { Write-Host "    $p" -ForegroundColor Red }
    }
    if ($changed.Count) {
        Write-Host ""
        Write-Host "DIFFERENT (install does not match repo):" -ForegroundColor Yellow
        foreach ($p in ($changed | Sort-Object)) { Write-Host "    $p" -ForegroundColor DarkYellow }
    }
    if ($extra.Count) {
        Write-Host ""
        Write-Host "UNEXPECTED (in install, not shipped by this repo):" -ForegroundColor Yellow
        foreach ($p in ($extra | Sort-Object)) { Write-Host "    $p" -ForegroundColor DarkYellow }
    }

    # Missing counts against the install: a lock row with no source file is a
    # shipped file the deploy silently skipped, which is precisely the failure
    # where a material ends up referencing a texture that never shipped.
    $installClean = ($absent.Count -eq 0 -and $changed.Count -eq 0 -and
                     $extra.Count -eq 0 -and $resolved.Missing.Count -eq 0)
    $clean = ($installClean -and $resolved.Unblessed.Count -eq 0)

    Write-Host ""
    if ($InstallOnly) {
        if ($installClean) {
            Write-Host "Install matches the shipping lock." -ForegroundColor Green
            if ($resolved.Unblessed.Count -gt 0) {
                Write-Host "  ($($resolved.Unblessed.Count) unblessed source file(s) -- not shipped, not fatal.)" -ForegroundColor DarkGray
            }
        }
        else {
            Write-Host "Install does NOT match the shipping lock." -ForegroundColor Yellow
        }
        return $installClean
    }

    if ($clean) {
        Write-Host "Install matches the shipping lock." -ForegroundColor Green
    }
    else {
        Write-Host "Install does NOT match the shipping lock." -ForegroundColor Yellow
    }
    return $clean
}

function Initialize-ReleaseConfig {
    $target = Join-Path $RepoRoot 'Local\release.config.json'
    if (Test-Path -LiteralPath $target) {
        Write-Host "Leaving existing release config unchanged: $target"
        return
    }
    [IO.Directory]::CreateDirectory((Split-Path -Parent $target)) | Out-Null
    Copy-Item -LiteralPath (Join-Path $RepoRoot 'Tools\Release\release.config.example.json') -Destination $target
    Write-Host "Created $target. Explicit paths select preparation sources; blank paths use BZR_*_REPO overrides or the usual sibling checkouts."
}

function Invoke-PrepareUpdateAction {
    param([string[]]$ActionArguments)
    $noteParts = [Collections.Generic.List[string]]::new()
    $forward = [Collections.Generic.List[string]]::new()
    for ($i=0; $i -lt $ActionArguments.Count; $i++) {
        $argument = $ActionArguments[$i]
        switch ($argument.ToLowerInvariant()) {
            '-reuse-native' { $forward.Add('-ReuseNative') }
            '-no-deploy' { $forward.Add('-NoDeploy') }
            '-no-smoke' { $forward.Add('-NoSmoke') }
            '-plan' { $forward.Add('-PlanOnly') }
            '-resume' { $forward.Add('-Resume') }
            '-fast' { $forward.Add('-Fast') }
            { $_ -in @('-version','-output') } {
                if ($i+1 -ge $ActionArguments.Count -or $ActionArguments[$i+1].StartsWith('-')) { throw "$argument requires a value." }
                $forward.Add($(if ($argument -eq '-version') {'-Version'} else {'-OutputDir'}))
                $i++; $forward.Add($ActionArguments[$i])
            }
            default {
                if ($argument.StartsWith('-')) { throw "Unknown preparation option '$argument'. Use -version, -output, -reuse-native, -no-deploy, -no-smoke, -resume, -fast or -plan." }
                $noteParts.Add($argument)
            }
        }
    }
    $note = ($noteParts -join ' ').Trim()
    if (-not $note) { throw 'Use -prepare-update "<change note>". Add -reuse-native for a Lua/content-only fix.' }
    $pwsh = Get-Command pwsh -ErrorAction SilentlyContinue
    if (-not $pwsh) { throw 'Update preparation requires PowerShell 7 (pwsh).' }
    $helperArguments = @('-NoProfile','-File',(Join-Path $RepoRoot 'Tools\Release\Prepare-CampaignUpdate.ps1'),'-ChangeNote',$note) + $forward.ToArray()
    & $pwsh.Source @helperArguments
    if ($LASTEXITCODE -ne 0) { throw "Update preparation failed (exit $LASTEXITCODE). See the preparation receipt/logs if a run directory was created." }
}

# Every action this script dispatches on below. Kept beside the dispatch
# chain so a newly added action also appears in the unrecognized-action
# message instead of going missing from it.
$KnownActions = @(
    "-sync",
    "-fromsource",
    "-deploy",
    "-deploy-files",
    "-release",
    "-refresh-natives",
    "-bless",
    "-verify",
    "-release-init",
    "-prepare-update",
    "-addon",
    "-workshop-build",
    "-workshop-auth",
    "-workshop-init",
    "-workshop-preview",
    "-workshop-upload",
    "-publish"
)

# -steamcmd is a modifier for the Workshop actions, not an action: it may
# appear anywhere after the action and is never part of the change note.
$UseSteamCmd = $args -contains "-steamcmd"
# -hotfix "<reason>" skips the release stress gate for a hotfix; the reason is recorded.
$script:HotfixReason = $null
$hotfixIndex = [array]::IndexOf(@($args | ForEach-Object { "$_".ToLowerInvariant() }), "-hotfix")
if ($hotfixIndex -ge 0) {
    if ($hotfixIndex + 1 -ge $args.Count -or -not "$($args[$hotfixIndex + 1])".Trim()) { Write-Host "-hotfix needs a reason: -hotfix `"<why the stress test is skipped>`"" -ForegroundColor Red; exit 2 }
    $script:HotfixReason = "$($args[$hotfixIndex + 1])".Trim()
}
function Get-WorkshopChangeNoteFromArgs($actionArgs) {
    $rest = @($actionArgs | Select-Object -Skip 1 | Where-Object { $_ -ne "-steamcmd" })
    $hf = [array]::IndexOf(@($rest | ForEach-Object { "$_".ToLowerInvariant() }), "-hotfix")
    if ($hf -ge 0) { $rest = @(for ($i = 0; $i -lt $rest.Count; $i++) { if ($i -ne $hf -and $i -ne ($hf + 1)) { $rest[$i] } }) }
    if ($rest.Count -eq 0) { return $null }
    return ($rest -join " ")
}

# Check for args to run non-interactively
if ($args[0] -eq "-sync") {
    Sync-ToSource
}
elseif ($args[0] -eq "-fromsource") {
    Deploy-PackagedMod
}
elseif ($args[0] -eq "-deploy") {
    Deploy-PackagedMod

    # A deploy reports what it copied, not whether the result is correct. The
    # two are different: a file the lock does not name is skipped silently, so
    # a material can be updated to reference a texture that never ships and the
    # deploy still says it succeeded -- "0 added" while the install now points
    # at something absent. Verifying immediately makes that loud instead.
    if (-not ($args -contains "-no-verify")) {
        Write-Host ""
        if (-not (Invoke-VerifyInstall -InstallOnly)) {
            Write-Host ""
            Write-Host "Deploy finished but the install does not match the shipping lock." -ForegroundColor Red
            Write-Host "Re-run with -no-verify to skip this check." -ForegroundColor DarkGray
            exit 1
        }
    }
}
elseif ($args[0] -eq "-deploy-files") {
    $selectedPaths = if ($args.Count -gt 1) { [string[]]$args[1..($args.Count - 1)] } else { @() }
    Deploy-SelectedContent -RelativePaths $selectedPaths
}
elseif ($args[0] -eq "-release") {
    Deploy-PackagedMod
}
elseif ($args[0] -eq "-refresh-natives") {
    Invoke-RefreshNatives
}
elseif ($args[0] -eq "-bless") {
    if (-not (Invoke-BlessShipping -AllowRemovals:($args -contains "-allow-removals"))) { exit 1 }
}
elseif ($args[0] -eq "-verify") {
    if (-not (Invoke-VerifyInstall)) { exit 1 }
    # The same check the Workshop build makes. Here too, so a manifest that does
    # not match Bin\ fails before the release stress gate, not after it.
    Assert-StagedShippingBinaries (Resolve-RuntimeModDir)
}
elseif ($args[0] -eq "-addon") {
    Sync-FromRuntime
}
elseif ($args[0] -eq "-workshop-build") {
    Build-WorkshopPackage -Message (Get-WorkshopChangeNoteFromArgs $args) -UseSteamCmd:$UseSteamCmd
}
elseif ($args[0] -eq '-release-init') {
    Initialize-ReleaseConfig
}
elseif ($args[0] -eq '-prepare-update') {
    $prepareArguments = if ($args.Count -gt 1) { @($args[1..($args.Count-1)]) } else { @() }
    Invoke-PrepareUpdateAction -ActionArguments $prepareArguments
}
elseif ($args[0] -eq "-workshop-preview") {
    if (-not (Invoke-WorkshopPreviewOnly)) { exit 1 }
}
elseif ($args[0] -eq "-workshop-auth") {
    Initialize-WorkshopAuth
}
elseif ($args[0] -eq "-workshop-init") {
    # workshop.config.json is per-machine and gitignored, so every fresh clone
    # hits the same wall: the publish actions abort on a missing file with no
    # obvious next step. Scaffold it from the tracked example and say exactly
    # what still has to be filled in.
    $target = Join-Path $RepoRoot "workshop.config.json"
    $example = Join-Path $RepoRoot "workshop.config.example.json"
    if (Test-Path -LiteralPath $target) {
        Write-Host "workshop.config.json already exists; leaving it alone." -ForegroundColor Yellow
    }
    elseif (-not (Test-Path -LiteralPath $example)) {
        Write-Error "workshop.config.example.json is missing; cannot scaffold."
        exit 1
    }
    else {
        Copy-Item -LiteralPath $example -Destination $target
        Write-Host "Created workshop.config.json from the example." -ForegroundColor Green
    }
    $cfg = Get-Content -LiteralPath $target -Raw | ConvertFrom-Json
    if (-not $cfg.SteamUser -and -not $env:STEAM_USERNAME) {
        Write-Host ("SteamUser is only needed for -steamcmd uploads (the default upload uses whoever is " +
            "signed in to the Steam client, which must own item $WorkshopPublishedFileId).") -ForegroundColor DarkGray
    }
    Write-Host "PublishDescription is $([bool]$cfg.PublishDescription); leave it false unless this run is meant to replace the live Steam description." -ForegroundColor DarkGray
    Write-Host "Then: -workshop-build (dry run), then -workshop-upload `"<change note>`" with the Steam client running and signed in." -ForegroundColor DarkGray
}
elseif ($args[0] -eq "-workshop-upload" -or $args[0] -eq "-publish") {
    try {
        Publish-All -Message (Get-WorkshopChangeNoteFromArgs $args) -UseSteamCmd:$UseSteamCmd
    }
    catch {
        Write-Host ""
        Write-Host $_.Exception.Message -ForegroundColor Red
        exit 1
    }
}
elseif ($args.Count -eq 0) {
    # The genuine interactive case: no action was asked for at all.
    Show-Menu
}
else {
    # An unrecognized action used to fall through to the interactive menu,
    # which made a broken invocation indistinguishable from a successful
    # one: the menu banner scrolled past, the script exited 0, and nothing
    # was staged or uploaded. A wrapper that swallows the action reaches
    # here too. Say exactly what arrived and fail loudly.
    Write-Host ""
    Write-Host "Unrecognized action: '$($args[0])'" -ForegroundColor Red
    Write-Host "Received $($args.Count) argument(s):" -ForegroundColor Red
    for ($i = 0; $i -lt $args.Count; $i++) {
        Write-Host "  [$i] <$($args[$i])>" -ForegroundColor DarkYellow
    }
    Write-Host ""
    Write-Host "Supported actions:" -ForegroundColor Yellow
    foreach ($known in $KnownActions) {
        Write-Host "  $known" -ForegroundColor DarkGray
    }
    Write-Host ""
    Write-Host "Run this script with no arguments for the interactive menu." -ForegroundColor DarkGray
    Write-Host ("If you invoked it through a wrapper, the wrapper may have consumed the " +
        "action itself; the action must reach this script as `$args[0].") -ForegroundColor DarkGray
    exit 2
}
