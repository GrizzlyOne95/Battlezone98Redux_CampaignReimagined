# Live check of misn06's dropship opening (two ships: the Wyoming, then the crew and two tanks).
#
# Run with OpenShim/reverse_engineering/Run-BZRCoopMission.ps1 -Mission misn06cr
# -Scenario <this file> -CampaignContent <content staged from THIS worktree> -Clients 2.
# Dot-sourced by the runner; CRFlow helpers come from BZRCoopMission.ps1.
$dropClients = @(Get-CRFlowClientIndices)
$dropGuests = @($dropClients | Where-Object { $_ -ne 0 })

Invoke-CRFlowStep 'clients ready; leader plans the drop and holds the stock opening' {
    foreach ($c in $dropClients) {
        Wait-CRFlowEvent $c attach -TimeoutSeconds 120 | Out-Null
        Wait-CRFlow $c 'return role().ready' -TimeoutSeconds 90 | Out-Null
    }
    Wait-CRFlow 0 'return M.dropin ~= nil and M.dropin.phase ~= "done" and M.cr06dropHold == true' -TimeoutSeconds 60 | Out-Null
    $r = Invoke-CRFlow 0 'return {flyoverDone = M.missionstart == false and not M.opencamdone, ships = M.dropin.lead and #M.dropin.lead.hulls or 0, cargo = M.dropin.lead and #M.dropin.lead.cargo or 0}'
    Add-CRFlowCheck 'the 5th Platoon flyover plays before the drop' ($r.flyoverDone -eq $true) $r
    Add-CRFlowCheck 'two ships planned, Wyoming and both tanks carried' ($r.ships -eq 2 -and $r.cargo -eq 3) $r
    # Drop ops reach guests through ApplyPresentation, not native, so watch guest state, not op events.
    foreach ($c in $dropGuests) { Wait-CRFlow $c 'return M.dropin ~= nil and M.dropin.go == true' -TimeoutSeconds 30 | Out-Null }
    # The objective arrives with the stock opening, so guests already have it before the drop.
    foreach ($c in $dropGuests) { Wait-CRFlowOp $c AddObjective 'misn0600.otf' -TimeoutSeconds 30 | Out-Null }
    $r
}

# The hold ends at ramp release; phase "done" waits for ship 2 to lift, which needs the players to drive clear.
Invoke-CRFlowStep 'drop releases; the mission resumes' {
    Wait-CRFlow 0 'return M.dropin.released == true and not M.cr06dropHold' -TimeoutSeconds 60 | Out-Null
    'released'
}

Invoke-CRFlowStep 'Wyoming and tanks reach their authored spots; every player is down and free' {
    # Give the cargo 12 s to drive down the ramp to its spot.
    $checkAt = [double](Invoke-CRFlow 0 'return GetTime() + 12')
    Wait-CRFlow 0 "return GetTime() >= $checkAt" -TimeoutSeconds 20 | Out-Null
    $base = Invoke-CRFlow 0 @'
local function d(h, x, z) if not IsValid(h) then return -1 end local p = GetPosition(h) return math.sqrt((p.x - x)^2 + (p.z - z)^2) end
-- In co-op a guest's own craft can carry a wingman label too, so pick the team-1 object by label.
local function own(label)
    for h in AllObjects() do if GetLabel(h) == label and GetTeamNum(h) == 1 then return h end end
end
local r, a, b = own("avrecy-1_recycler"), own("avtank0_wingman"), own("avtank1_wingman")
return { recy = d(r, 888.4, 100050), t0 = d(a, 846.0, 100056), t1 = d(b, 838.1, 100051), recyTeam = IsValid(r) and GetTeamNum(r) }
'@
    Add-CRFlowCheck 'Wyoming within 30 m of its authored spot' ($base.recy -ge 0 -and $base.recy -lt 30) $base
    Add-CRFlowCheck 'both tanks within 30 m of their authored spots' ($base.t0 -ge 0 -and $base.t0 -lt 30 -and $base.t1 -ge 0 -and $base.t1 -lt 30) $base
    foreach ($c in $dropClients) {
        $p = Invoke-CRFlow $c @'
local h = GetPlayerHandle()
if not IsValid(h) then return { valid = false } end
local p = GetPosition(h)
local st = exu and exu.GetPlayerControlState and exu.GetPlayerControlState()
local mask = st and st.available and st.requestedMask or nil
return { valid = true, spot = math.sqrt((p.x - 851.5)^2 + (p.z - 100083)^2), above = p.y - GetTerrainHeightAndNormal(p), mask = mask }
'@
        Add-CRFlowCheck "c$c craft landed near the player spot" ($p.valid -and $p.spot -lt 120 -and $p.above -lt 8) $p
        Add-CRFlowCheck "c$c controls unlocked (EXU mask cleared)" ($null -eq $p.mask -or $p.mask -eq 0) $p
        Write-Host "PLAYER c$c $(ConvertTo-Json $p -Compress)"
    }
    $base
}
