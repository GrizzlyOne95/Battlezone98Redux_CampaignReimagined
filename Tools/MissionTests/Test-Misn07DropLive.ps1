# Live check of misn07's dropship opening (one ship: every player and the team-1 units authored beside the start,
# riding down through turbulence with no camera).
#
# Run with OpenShim/reverse_engineering/Run-BZRCoopMission.ps1 -Mission misn07cr
# -Scenario <this file> -CampaignContent <content staged from THIS worktree> -Clients 2.
# Dot-sourced by the runner; CRFlow helpers come from BZRCoopMission.ps1. Invoke-CRFlowStep saves a screenshot of every
# client when a step ends, so the 'mid-descent' step leaves each player's first-person view of the shaking ride.
$dropClients = @(Get-CRFlowClientIndices)
$dropGuests = @($dropClients | Where-Object { $_ -ne 0 })

Invoke-CRFlowStep 'clients ready; leader plans the drop and holds the stock opening' {
    foreach ($c in $dropClients) {
        Wait-CRFlowEvent $c attach -TimeoutSeconds 120 | Out-Null
        Wait-CRFlow $c 'return role().ready' -TimeoutSeconds 90 | Out-Null
    }
    Wait-CRFlow 0 'return M.dropin ~= nil and M.dropin.phase ~= "done" and M.cr07dropHold == true' -TimeoutSeconds 60 | Out-Null
    $r = Invoke-CRFlow 0 'return {ships = M.dropin.lead and #M.dropin.lead.hulls or 0, cargo = M.dropin.lead and #M.dropin.lead.cargo or 0, camera = M.dropin.lead and M.dropin.lead.camera or false}'
    Add-CRFlowCheck 'one ship planned, the wingman, the tank, the armory and both turrets carried, no camera' ($r.ships -eq 1 -and $r.cargo -eq 5 -and -not $r.camera) $r
    # Drop ops reach guests through ApplyPresentation, not native, so watch guest state, not op events.
    foreach ($c in $dropGuests) { Wait-CRFlow $c 'return M.dropin ~= nil and M.dropin.go == true' -TimeoutSeconds 30 | Out-Null }
    $r
}

# Mid-descent: controls locked, the craft aloft inside the hull; the step-end screenshots are the first-person view.
Invoke-CRFlowStep 'mid-descent: controls locked, riding inside the shaking hull' {
    Wait-CRFlow 0 'return M.dropin.go == true and GetTime() - M.dropin.t0 > 8' -TimeoutSeconds 30 | Out-Null
    foreach ($c in $dropClients) {
        $p = Invoke-CRFlow $c @'
local h = GetPlayerHandle()
if not IsValid(h) then return { valid = false } end
local p = GetPosition(h)
local st = exu and exu.GetPlayerControlState and exu.GetPlayerControlState()
local mask = st and st.available and st.requestedMask or nil
return { valid = true, above = p.y - GetTerrainHeightAndNormal(p), mask = mask }
'@
        Add-CRFlowCheck "c$c mid-descent: aloft and controls locked" ($p.valid -and $p.above -gt 15 -and $p.mask -gt 0) $p
        Write-Host "DESCENT c$c $(ConvertTo-Json $p -Compress)"
    }
    $hull = Invoke-CRFlow 0 @'
local f = M.dropin.lead and M.dropin.lead.hulls[1] and M.dropin.lead.hulls[1].h
if not (f and IsValid(f)) then return { valid = false } end
local fr = GetFront(f)
return { valid = true, odf = GetOdf(f), frontY = fr.y }
'@
    Add-CRFlowCheck 'the flying hull is the shaking avdropc (bow off the horizontal)' ($hull.valid -and $hull.odf -eq 'avdropc' -and [math]::Abs($hull.frontY) -gt 0.0005) $hull
    $hull
}

# The hold ends at ramp release; phase "done" waits for the ship to lift, which needs the players to drive clear.
Invoke-CRFlowStep 'drop releases; the mission resumes' {
    Wait-CRFlow 0 'return M.dropin.released == true and not M.cr07dropHold' -TimeoutSeconds 60 | Out-Null
    'released'
}

Invoke-CRFlowStep 'the cargo reaches its authored spots; every player is down and free' {
    # Give the cargo up to 30 s to drive down the ramp to its spot (the tank is slow off the ramp).
    # A timeout is not fatal here: the checks below report each distance.
    try { Wait-CRFlow 0 @'
local function near(label, x, z)
    for h in AllObjects() do
        if GetLabel(h) == label and GetTeamNum(h) == 1 then local p = GetPosition(h) return (p.x - x)^2 + (p.z - z)^2 < 400 end
    end
    return true
end
return near("avfigh1", 2006.8, 97804.6) and near("avtank1", 2021.5, 97782.0) and near("avslf", 2000.0, 97782.1)
'@ -TimeoutSeconds 30 | Out-Null } catch { }
    $base = Invoke-CRFlow 0 @'
local function d(h, x, z) if not IsValid(h) then return -1 end local p = GetPosition(h) return math.sqrt((p.x - x)^2 + (p.z - z)^2) end
-- In co-op a guest's own craft can carry a wingman label too, so pick the team-1 object by label.
local function own(label)
    for h in AllObjects() do if GetLabel(h) == label and GetTeamNum(h) == 1 then return h end end
end
return { fig = d(own("avfigh1"), 2006.8, 97804.6), tank = d(own("avtank1"), 2021.5, 97782.0), slf = d(own("avslf"), 2000.0, 97782.1),
    t1 = d(own("avturret1"), 2010.7, 97786.8), t2 = d(own("avturret2"), 1994.1, 97793.1),
    -- Report only: how far each turret sits from the landed ship's centre (the hull is about 77 m long).
    shipT1 = M.dropin.ships and M.dropin.ships[1] and d(own("avturret1"), M.dropin.ships[1].x, M.dropin.ships[1].z) or -1,
    shipT2 = M.dropin.ships and M.dropin.ships[1] and d(own("avturret2"), M.dropin.ships[1].x, M.dropin.ships[1].z) or -1 }
'@
    Add-CRFlowCheck 'fighter, tank and armory within 30 m of their authored spots' ($base.fig -ge 0 -and $base.fig -lt 30 -and $base.tank -ge 0 -and $base.tank -lt 30 -and $base.slf -ge 0 -and $base.slf -lt 30) $base
    Add-CRFlowCheck 'both turrets within 5 m of their authored spots' ($base.t1 -ge 0 -and $base.t1 -lt 5 -and $base.t2 -ge 0 -and $base.t2 -lt 5) $base
    foreach ($c in $dropClients) {
        $p = Invoke-CRFlow $c @'
local h = GetPlayerHandle()
if not IsValid(h) then return { valid = false } end
local p = GetPosition(h)
local st = exu and exu.GetPlayerControlState and exu.GetPlayerControlState()
local mask = st and st.available and st.requestedMask or nil
return { valid = true, spot = math.sqrt((p.x - 1990.9)^2 + (p.z - 97810.4)^2), above = p.y - GetTerrainHeightAndNormal(p), mask = mask }
'@
        Add-CRFlowCheck "c$c craft landed near the player spot" ($p.valid -and $p.spot -lt 120 -and $p.above -lt 8) $p
        Add-CRFlowCheck "c$c controls unlocked (EXU mask cleared)" ($null -eq $p.mask -or $p.mask -eq 0) $p
        Write-Host "PLAYER c$c $(ConvertTo-Json $p -Compress)"
    }
    $base
}
