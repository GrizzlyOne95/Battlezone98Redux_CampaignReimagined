<#
.SYNOPSIS
    Verifies CR #802 debug-start cfg cleanup and live-harness stray-file refusal.
#>
[CmdletBinding()]
param(
    [string]$OpenShimRoot = ''
)
$ErrorActionPreference = 'Stop'
$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$InvokeScript = Join-Path $PSScriptRoot 'Invoke-CRDebugStart.ps1'
$ReleaseStress = Join-Path $RepoRoot 'Tools\ReleaseStress\Invoke-ReleaseStress.ps1'

$tmp = Join-Path ([IO.Path]::GetTempPath()) ("cr802-test-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
$fakeGame = Join-Path $tmp 'game'
$fakeMod = Join-Path $fakeGame 'mods\3686673790'
New-Item -ItemType Directory -Force -Path $fakeMod | Out-Null
$cfg = Join-Path $fakeGame 'campaignReimagined_debug.cfg'

function Assert-True([bool]$Cond, [string]$Msg) {
    if (-not $Cond) { throw "FAIL: $Msg" }
    Write-Host "PASS: $Msg"
}

try {
    # 1. Normal completion removes cfg.
    $sawCfg = & $InvokeScript -Mission misns6 -Phase 2 -GameDir $fakeGame -Action {
        (Test-Path -LiteralPath $cfg) -and ((Get-Content -LiteralPath $cfg -Raw).Trim() -eq 'StartPhase=misns6:2')
    }
    Assert-True ([bool]$sawCfg) 'Invoke-CRDebugStart wrote StartPhase=misns6:2 during action'
    Assert-True (-not (Test-Path -LiteralPath $cfg)) 'Invoke-CRDebugStart deleted cfg after normal completion'

    # 2. Exception removes cfg.
    $threw = $false
    try {
        & $InvokeScript -Mission misns6 -Phase 2 -GameDir $fakeGame -Action { throw 'simulated failure' }
    } catch { $threw = $true }
    Assert-True $threw 'Invoke-CRDebugStart propagated exception'
    Assert-True (-not (Test-Path -LiteralPath $cfg)) 'Invoke-CRDebugStart deleted cfg after exception'

    # 3. Timeout removes cfg.
    $timedOut = $false
    try {
        & $InvokeScript -Mission misns6 -Phase 2 -GameDir $fakeGame -TimeoutSeconds 1 -Action { Start-Sleep -Seconds 30 }
    } catch { $timedOut = $_.Exception.Message -match 'timed out' }
    Assert-True $timedOut 'Invoke-CRDebugStart enforced timeout'
    Assert-True (-not (Test-Path -LiteralPath $cfg)) 'Invoke-CRDebugStart deleted cfg after timeout'

    # 4. External stop (Ctrl+C / PipelineStoppedException) removes cfg.
    $ps = [powershell]::Create()
    try {
        $null = $ps.AddCommand($InvokeScript).AddParameter('Mission', 'misns6').AddParameter('Phase', 2).AddParameter('GameDir', $fakeGame).AddParameter('Action', { Start-Sleep -Seconds 30 })
        $async = $ps.BeginInvoke()
        $deadline = (Get-Date).AddSeconds(5)
        while (-not (Test-Path -LiteralPath $cfg) -and (Get-Date) -lt $deadline) { Start-Sleep -Milliseconds 50 }
        Assert-True (Test-Path -LiteralPath $cfg) 'cfg existed while action was running'
        $ps.Stop()
    } finally {
        $ps.Dispose()
    }
    Assert-True (-not (Test-Path -LiteralPath $cfg)) 'Invoke-CRDebugStart deleted cfg after Ctrl+C / pipeline stop'

    # 5. Stray cfg causes Invoke-ReleaseStress.ps1 to refuse.
    [IO.File]::WriteAllText($cfg, "StartPhase=misns6:2`r`n")
    $refused = $false
    try {
        & $ReleaseStress -GameDir $fakeGame -ModDir $fakeMod
    } catch {
        $refused = $_.Exception.Message -match 'stray debug-start config'
    }
    Assert-True $refused 'Invoke-ReleaseStress.ps1 refuses when stray campaignReimagined_debug.cfg exists'

    # 6. OpenShim harnesses refuse when stray cfg exists (if OpenShimRoot provided).
    if ($OpenShimRoot) {
        $rmc = Join-Path $OpenShimRoot 'reverse_engineering\run_mission_capture.ps1'
        $rms = Join-Path $OpenShimRoot 'reverse_engineering\Run-BZRModeStress.ps1'
        $seed = Join-Path $OpenShimRoot 'tools\Build-DxbcSeedPack.ps1'
        $harness = Join-Path $OpenShimRoot 'reverse_engineering\BZRHarness.ps1'

        $r1 = $false
        try { & $rmc -Mission misns6cr -MissionDir mods\3686673790 -ProbeLua $cfg -GameRoot $fakeGame }
        catch { $r1 = $_.Exception.Message -match 'stray debug-start config' }
        Assert-True $r1 'run_mission_capture.ps1 refuses when stray cfg exists'

        $r2 = $false
        try { & $rms -GameRoot $fakeGame }
        catch { $r2 = $_.Exception.Message -match 'stray debug-start config' }
        Assert-True $r2 'Run-BZRModeStress.ps1 refuses when stray cfg exists'

        $r3 = $false
        try { & $seed -GameRoot $fakeGame -WorkDir (Join-Path $tmp 'seedwork') }
        catch { $r3 = $_.Exception.Message -match 'stray debug-start config' }
        Assert-True $r3 'Build-DxbcSeedPack.ps1 refuses when stray cfg exists'

        . $harness
        $r4 = $false
        try { Assert-BZRNoStrayDebugCfg -GameRoot $fakeGame }
        catch { $r4 = $_.Exception.Message -match 'stray debug-start config' }
        Assert-True $r4 'BZRHarness Assert-BZRNoStrayDebugCfg refuses when stray cfg exists'

        Assert-BZRNoStrayDebugCfg -GameRoot $fakeGame -AllowDebugCfg
        Write-Host 'PASS: Assert-BZRNoStrayDebugCfg allows when -AllowDebugCfg is set'
    }

    Write-Host 'ALL CR #802 CHECKS PASSED.'
} finally {
    if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
}
