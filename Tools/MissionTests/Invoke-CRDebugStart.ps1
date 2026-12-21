<#
.SYNOPSIS
    Runs a debug-start test with a temporary campaignReimagined_debug.cfg and
    unconditionally deletes the file in a finally block (CR #802).
.DESCRIPTION
    Writes <GameDir>\campaignReimagined_debug.cfg with "StartPhase=<Mission>:<Phase>",
    sets $env:BZR_ALLOW_DEBUG_CFG='1' so guarded harnesses allow this intentional run,
    invokes -Action (with an optional -TimeoutSeconds limit), and removes the cfg and
    restores the environment variable in a finally block -- even on error, timeout, or
    Ctrl+C (PipelineStoppedException).
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Mission,
    [Parameter(Mandatory)][ValidateRange(1, 99)][int]$Phase,
    [Parameter(Mandatory)][scriptblock]$Action,
    [string]$GameDir = 'C:\Program Files (x86)\GOG Galaxy\Games\Battlezone 98 Redux',
    [int]$TimeoutSeconds = 0
)
$ErrorActionPreference = 'Stop'

if (-not (Test-Path -LiteralPath $GameDir)) {
    throw "Game folder not found: $GameDir"
}

$cfgPath = Join-Path $GameDir 'campaignReimagined_debug.cfg'
if (Test-Path -LiteralPath $cfgPath) {
    throw "Refusing to overwrite existing '$cfgPath'. Delete it first."
}

$prevAllow = $env:BZR_ALLOW_DEBUG_CFG
$created = $false
try {
    [IO.File]::WriteAllText($cfgPath, "StartPhase=${Mission}:${Phase}`r`n", [Text.UTF8Encoding]::new($false))
    $created = $true
    $env:BZR_ALLOW_DEBUG_CFG = '1'

    if ($TimeoutSeconds -gt 0) {
        $ps = [powershell]::Create()
        try {
            $null = $ps.AddScript($Action.ToString())
            $async = $ps.BeginInvoke()
            if (-not $async.AsyncWaitHandle.WaitOne([TimeSpan]::FromSeconds($TimeoutSeconds))) {
                $ps.Stop()
                throw "Debug-start action timed out after $TimeoutSeconds s."
            }
            $result = $ps.EndInvoke($async)
            if ($ps.HadErrors) {
                throw ($ps.Streams.Error[0].Exception)
            }
            $result
        } finally {
            $ps.Dispose()
        }
    } else {
        & $Action
    }
} finally {
    if ($created -and (Test-Path -LiteralPath $cfgPath)) {
        try { Remove-Item -LiteralPath $cfgPath -Force -ErrorAction Stop }
        catch { Write-Warning "Failed to delete '$cfgPath': $_" }
    }
    if ($null -eq $prevAllow) {
        Remove-Item Env:BZR_ALLOW_DEBUG_CFG -ErrorAction SilentlyContinue
    } else {
        $env:BZR_ALLOW_DEBUG_CFG = $prevAllow
    }
}
