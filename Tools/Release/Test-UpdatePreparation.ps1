#requires -Version 7.0
$ErrorActionPreference='Stop'
$PSNativeCommandUseErrorActionPreference=$false
$root=Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$scratch=Join-Path ([IO.Path]::GetTempPath()) ('cr-preparation-contract-'+[guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $scratch | Out-Null
$saved=@{}
foreach($name in @('BZR_OPENSHIM_REPO','BZR_BZFILE_REPO','BZR_EXU_REPO','BZR_RELEASE_CONFIG')){$saved[$name]=[Environment]::GetEnvironmentVariable($name)}
try {
    foreach($pair in @(@{Name='OpenShim';Env='BZR_OPENSHIM_REPO';Origin='Battlezone98Redux_Shim'},@{Name='bzfile';Env='BZR_BZFILE_REPO';Origin='bzfile'},@{Name='EXU';Env='BZR_EXU_REPO';Origin='ExtraUtilities'})){
        $repo=Join-Path $scratch $pair.Name
        New-Item -ItemType Directory -Path $repo | Out-Null
        & git -C $repo init -q
        & git -C $repo -c user.name=Fixture -c user.email=fixture@example.invalid commit --allow-empty -qm 'Fixture source identity'
        & git -C $repo remote add origin ('https://github.com/GrizzlyOne95/'+$pair.Origin+'.git')
        if($LASTEXITCODE -ne 0){throw 'Cannot create source identity fixture.'}
        [Environment]::SetEnvironmentVariable($pair.Env,$repo)
    }
    $fixtureConfig=[ordered]@{OpenShimRepo=$env:BZR_OPENSHIM_REPO;BzfileRepo=$env:BZR_BZFILE_REPO;ExuRepo=$env:BZR_EXU_REPO}
    & git -C $fixtureConfig.BzfileRepo checkout --detach -q
    if($LASTEXITCODE -ne 0){throw 'Cannot create detached source fixture.'}
    $env:BZR_RELEASE_CONFIG=Join-Path $scratch 'release.config.json'
    $fixtureConfig | ConvertTo-Json | Set-Content -LiteralPath $env:BZR_RELEASE_CONFIG -Encoding utf8
    # A permanent/prototype environment override cannot displace explicit release sources.
    $env:BZR_OPENSHIM_REPO=$root
    $manager=Join-Path $root 'Manage-CampaignFiles.ps1'
    $pwsh=(Get-Command pwsh).Source
    $output=Join-Path $scratch 'output with spaces'
    $json=& $pwsh -NoProfile -File $manager -prepare-update 'Fix a small Lua bug' -version fixture-rc1 -reuse-native -no-deploy -output $output -plan 2>&1
    if($LASTEXITCODE -ne 0){throw ($json|Out-String)}
    $plan=($json|Out-String)|ConvertFrom-Json
    if($plan.Sources.OpenShim.Repo -ne $fixtureConfig.OpenShimRepo){throw 'Inherited environment displaced the configured release source.'}
    if($plan.Sources.Bzfile.Branch -ne 'detached'){throw 'Detached source identity was lost.'}
    if($plan.Version -ne 'fixture-rc1' -or $plan.OutputDir -ne $output -or $plan.NativeBuild -notmatch '^reuse' -or $plan.Smoke.Count -ne 0 -or $plan.Publishes -ne $false){throw 'Preparation CLI lost an option or selected publication.'}
    if(Test-Path -LiteralPath $output){throw 'A plan-only command wrote its output directory.'}
    foreach($case in @(@('-prepare-update'),@('-prepare-update','note','-version'),@('-prepare-update','note','-bogus'),@('-prepare-update','note','-version','../bad','-plan'))){
        $result=& $pwsh -NoProfile -File $manager @case 2>&1
        if($LASTEXITCODE -eq 0){throw "Invalid CLI arguments succeeded: $($case -join ' ')"}
    }
    New-Item -ItemType Directory -Path $output | Out-Null
    [IO.File]::WriteAllText((Join-Path $output 'keep.txt'),'previous candidate')
    $result=& $pwsh -NoProfile -File $manager -prepare-update note -output $output -plan 2>&1
    if($LASTEXITCODE -eq 0 -or [IO.File]::ReadAllText((Join-Path $output 'keep.txt')) -ne 'previous candidate'){throw 'Existing candidate protection failed.'}
    # -fast and -resume are checked in plan mode, where no preparation step runs.
    $runPlan={ param([string[]]$extra) $text=& $pwsh -NoProfile -File $manager -prepare-update note -version fixture-rc2 -output $resumeDir -reuse-native -no-deploy @extra -plan 2>&1; [pscustomobject]@{Code=$LASTEXITCODE;Text=($text|Out-String)} }
    $resumeDir=Join-Path $scratch 'resume run'
    $base=& $runPlan @()
    $basePlan=$base.Text|ConvertFrom-Json
    if($base.Code -ne 0 -or $basePlan.Fast -ne $false -or @($basePlan.FastSkips).Count -ne 0 -or @($basePlan.ResumeSkips).Count -ne 0){throw 'A plain plan reported fast or resume state.'}
    $fast=& $runPlan @('-fast')
    $fastPlan=$fast.Text|ConvertFrom-Json
    if($fast.Code -ne 0 -or $fastPlan.Fast -ne $true -or (@($fastPlan.FastSkips)-join ';') -notmatch 'CTest' -or (@($fastPlan.FastSkips)-join ';') -notmatch 'Test-\*\.lua'){throw '-fast did not skip the CR Lua suites and OpenShim CTest.'}
    $noReceipt=& $runPlan @('-resume')
    if($noReceipt.Code -ne 0){throw 'Resuming a directory that does not exist should start fresh.'}
    New-Item -ItemType Directory -Path $resumeDir | Out-Null
    $noReceipt=& $runPlan @('-resume')
    if($noReceipt.Code -eq 0 -or $noReceipt.Text -notmatch 'Cannot resume'){throw 'Resume without a receipt was accepted.'}
    $receipt=[ordered]@{Sources=$basePlan.Sources;Steps=@(
        [ordered]@{Name='OpenShim network baseline';ExitCode=0},
        [ordered]@{Name='Deploy and verify GOG campaign';ExitCode=0},
        [ordered]@{Name='Build EXU Release x86';ExitCode=1})}
    $receipt|ConvertTo-Json -Depth 12|Set-Content -LiteralPath (Join-Path $resumeDir 'preparation_receipt.json') -Encoding utf8
    $resumed=& $runPlan @('-resume')
    $resumedPlan=$resumed.Text|ConvertFrom-Json
    if($resumed.Code -ne 0 -or (@($resumedPlan.ResumeSkips)-join ';') -ne 'Deploy and verify GOG campaign;OpenShim network baseline'){throw "Resume did not select exactly the previously passed steps: $($resumedPlan.ResumeSkips -join ';')"}
    $stray=Join-Path $fixtureConfig.OpenShimRepo 'edited.txt'
    [IO.File]::WriteAllText($stray,'changed after the previous run')
    $changed=& $runPlan @('-resume')
    if($changed.Code -eq 0 -or $changed.Text -notmatch 'Cannot resume: uncommitted files in OpenShim'){throw 'Resume accepted a changed uncommitted file.'}
    Remove-Item -LiteralPath $stray
    & git -C $fixtureConfig.ExuRepo -c user.name=Fixture -c user.email=fixture@example.invalid commit --allow-empty -qm 'Source moved'
    $moved=& $runPlan @('-resume')
    if($moved.Code -eq 0 -or $moved.Text -notmatch 'Cannot resume: EXU HEAD changed'){throw 'Resume accepted a changed source commit.'}
    & git -C $fixtureConfig.ExuRepo reset -q --hard HEAD~1
    # Freezing must not need workshop_build.vdf (only a SteamCMD build writes it). The fixture stops
    # at the first OpenShim suite file it lacks, which is after the VDF step and the manual package.
    $freezeRoot=Join-Path $scratch 'freeze'
    $bundle=Join-Path $freezeRoot 'bundle'
    New-Item -ItemType Directory -Path (Join-Path $bundle 'content') -Force | Out-Null
    foreach($file in @(@($fixtureConfig.OpenShimRepo,'bin\Release\winmm.dll'),@($fixtureConfig.OpenShimRepo,'bin\Release\bzloader.dll'),@($fixtureConfig.OpenShimRepo,'bin\Release\plugins\openshim.dll'),@($fixtureConfig.BzfileRepo,'Release\bzfile.dll'),@($fixtureConfig.BzfileRepo,'Release\bzfile_replace_helper.exe'),@($fixtureConfig.ExuRepo,'Release\exu.dll'))){
        $source=Join-Path $file[0] $file[1]
        New-Item -ItemType Directory -Path (Split-Path -Parent $source) -Force | Out-Null
        [IO.File]::WriteAllText($source,'fixture binary '+$file[1])
        [IO.File]::WriteAllText((Join-Path $bundle ('content\'+(Split-Path -Leaf $file[1]))),'fixture binary '+$file[1])
    }
    New-Item -ItemType Directory -Path (Join-Path $fixtureConfig.OpenShimRepo 'Docs') | Out-Null
    [IO.File]::WriteAllText((Join-Path $fixtureConfig.OpenShimRepo 'Docs\STEAM_ROADMAP_PLAYER_BBCODE.txt'),'roadmap')
    $manifest=foreach($file in Get-ChildItem -LiteralPath (Join-Path $bundle 'content') -File){(Get-FileHash -LiteralPath $file.FullName).Hash.ToLowerInvariant()+"  $($file.Length)  $($file.Name)"}
    Set-Content -LiteralPath (Join-Path $bundle 'content_manifest.sha256') -Value $manifest -Encoding ASCII
    $freeze=& $pwsh -NoProfile -File (Join-Path $root 'Tools\Release\Prepare-ReleaseCandidate.ps1') -OutputDir (Join-Path $freezeRoot 'out') -Version fixture-rc3 -ChangeNote note -OpenShimRepo $fixtureConfig.OpenShimRepo -BzfileRepo $fixtureConfig.BzfileRepo -ExuRepo $fixtureConfig.ExuRepo -BundleDir $bundle -AllowDirty 2>&1
    $freezeText=$freeze|Out-String
    if($freezeText -match 'Missing staged input|workshop_build'){throw "Freeze still requires workshop_build.vdf: $freezeText"}
    if(-not (Test-Path -LiteralPath (Join-Path $freezeRoot 'out\Manual'))){throw "Freeze stopped before packaging without a VDF: $freezeText"}
    if(Test-Path -LiteralPath (Join-Path $freezeRoot 'out\Workshop\workshop_build.vdf')){throw 'Freeze invented a workshop_build.vdf.'}
    & git -C $fixtureConfig.OpenShimRepo remote set-url origin 'https://github.com/example/wrong.git'
    $result=& $pwsh -NoProfile -File $manager -prepare-update note -plan 2>&1
    if($LASTEXITCODE -eq 0 -or ($result|Out-String) -notmatch 'Unexpected OpenShim origin'){throw 'Wrong dependency origin was accepted.'}
    Write-Host 'Preparation CLI contracts passed: options, plan/no writes, fail-closed arguments, existing output preservation, dependency identity.'
} finally {
    foreach($name in $saved.Keys){[Environment]::SetEnvironmentVariable($name,$saved[$name])}
    # Scratch remains available for a failed-fixture investigation; no real checkout is removed.
}
# The negative fixtures intentionally leave native exit codes nonzero. Report
# the successful test result explicitly to callers such as GitHub's pwsh wrapper.
exit 0
