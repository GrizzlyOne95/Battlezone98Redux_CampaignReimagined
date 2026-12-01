# Live check of misn08's parked dropship opening: two NSDF dropships already stand landed with their ramps down near the
# start, then close up and fly away a few seconds in. No cutscene, no descent, no cargo, no camera; the stock opening
# never waits for them and the controls are never meaningfully locked.
#
# Run with OpenShim/reverse_engineering/Run-BZRCoopMission.ps1 -Mission misn08cr
# -Scenario <this file> -CampaignContent <content staged from THIS worktree> -Clients 2.
# Dot-sourced by the runner; CRFlow helpers come from BZRCoopMission.ps1. Invoke-CRFlowStep saves a screenshot of every
# client when a step ends, so the first step leaves each player's view of the parked ships.
$dropClients = @(Get-CRFlowClientIndices)
$dropGuests = @($dropClients | Where-Object { $_ -ne 0 })

Invoke-CRFlowStep 'clients ready; leader plans two parked ships beside the stock opening' {
    foreach ($c in $dropClients) {
        Wait-CRFlowEvent $c attach -TimeoutSeconds 120 | Out-Null
        Wait-CRFlow $c 'return role().ready' -TimeoutSeconds 90 | Out-Null
    }
    Wait-CRFlow 0 'return M.dropin ~= nil and M.dropin.go == true' -TimeoutSeconds 60 | Out-Null
    $r = Invoke-CRFlow 0 'return {ships = M.dropin.lead and #M.dropin.lead.hulls or 0, cargo = M.dropin.lead and #M.dropin.lead.cargo or 0, camera = M.dropin.lead and M.dropin.lead.camera or false, d1 = M.dropin.ships and M.dropin.ships[1] and M.dropin.ships[1].delay, d2 = M.dropin.ships and M.dropin.ships[2] and M.dropin.ships[2].delay}'
    Add-CRFlowCheck 'two ships planned (PARKED delay), no cargo, no camera' ($r.ships -eq 2 -and $r.cargo -eq 0 -and -not $r.camera -and $r.d1 -lt 0 -and $r.d2 -lt 0) $r
    # Drop ops reach guests through ApplyPresentation, not native, so watch guest state, not op events.
    foreach ($c in $dropGuests) { Wait-CRFlow $c 'return M.dropin ~= nil and M.dropin.go == true' -TimeoutSeconds 30 | Out-Null }
    $r
}

# Within a few seconds both hulls are the landed model, 45-200 m from the player; nothing is locked, the stock opening ran.
Invoke-CRFlowStep 'both hulls stand landed (avdropo, or avdropx once closing) clear of the player; controls free; objectives present' {
    Wait-CRFlow 0 @'
local L = M.dropin and M.dropin.lead
if not L then return false end
for i = 1, 2 do
    local h = L.hulls[i] and L.hulls[i].h
    local o = h and IsValid(h) and GetOdf(h) or nil
    if not (o == "avdropo" or o == "avdropx") then return false end
end
return true
'@ -TimeoutSeconds 8 | Out-Null
    $hulls = Invoke-CRFlow 0 @'
local me = GetPlayerHandle()
local pp = IsValid(me) and GetPosition(me) or nil
local out = { player = pp ~= nil, ships = {} }
local L = M.dropin and M.dropin.lead
for i = 1, 2 do
    local h = L and L.hulls[i] and L.hulls[i].h
    if h and IsValid(h) and pp then
        local p = GetPosition(h)
        out.ships[i] = { odf = GetOdf(h), dist = math.sqrt((p.x - pp.x)^2 + (p.z - pp.z)^2) }
    else
        out.ships[i] = { odf = "none", dist = -1 }
    end
end
out.start = M.start_done == true
out.t = GetTime() - (M.dropin and M.dropin.t0 or 0)
return out
'@
    $ok = $hulls.player -and $hulls.start
    foreach ($s in @($hulls.ships)) { $ok = $ok -and ($s.odf -eq 'avdropo' -or $s.odf -eq 'avdropx') -and $s.dist -ge 45 -and $s.dist -le 200 }
    Add-CRFlowCheck 'both hulls are avdropo/avdropx (landed or closing), each 45-200 m from the player, stock opening started' $ok $hulls
    foreach ($c in $dropClients) {
        $p = Invoke-CRFlow $c @'
local h = GetPlayerHandle()
if not IsValid(h) then return { valid = false } end
local p = GetPosition(h)
local st = exu and exu.GetPlayerControlState and exu.GetPlayerControlState()
local mask = st and st.available and st.requestedMask or nil
return { valid = true, above = p.y - GetTerrainHeightAndNormal(p), mask = mask }
'@
        Add-CRFlowCheck "c$c controls unlocked and the craft is on the ground" ($p.valid -and ($null -eq $p.mask -or $p.mask -eq 0) -and $p.above -lt 8) $p
        Write-Host "PLAYER c$c $(ConvertTo-Json $p -Compress)"
    }
    $o = Invoke-CRFlow 0 'return { started = M.start_done == true, opening = M.base_check < 99999, first = M.first_wave_time < 99999 }'
    Add-CRFlowCheck 'objectives present (the stock opening ran, not held)' ($o.started -and $o.opening -and $o.first) $o
    $hulls
}

# Both ships close their ramps and lift off; within about 30 s the hulls are closing, lifting or gone.
Invoke-CRFlowStep 'both ships close their ramps and lift away' {
    Wait-CRFlow 0 @'
local L = M.dropin and M.dropin.lead
if not L then return true end
for i = 1, 2 do
    local hull = L.hulls[i]
    if hull and not (hull.liftAt or hull.gone) then return false end
end
return true
'@ -TimeoutSeconds 30 | Out-Null
    $r = Invoke-CRFlow 0 @'
local L = M.dropin and M.dropin.lead
local out = {}
for i = 1, 2 do
    local hull = L and L.hulls[i]
    out[i] = hull and (hull.gone and "gone" or (hull.liftAt and "lifting" or tostring(hull.odf))) or "none"
end
return { state = out, t = GetTime() - (M.dropin and M.dropin.t0 or 0) }
'@
    $okShips = $true
    foreach ($st in @($r.state)) { $okShips = $okShips -and ($st -eq 'gone' -or $st -eq 'lifting') }
    Add-CRFlowCheck 'both ships have closed their ramps and lifted within 30 s' $okShips $r
    $r
}

Invoke-CRFlowStep 'the drop is done; every craft is still on the ground and valid' {
    Wait-CRFlow 0 'return M.dropin ~= nil and M.dropin.phase == "done"' -TimeoutSeconds 60 | Out-Null
    $phase = Invoke-CRFlow 0 'return { phase = M.dropin and M.dropin.phase, pending = M.cr08dropPending }'
    Add-CRFlowCheck 'M.dropin.phase is done within 60 s' ($phase.phase -eq 'done') $phase
    foreach ($c in $dropClients) {
        $p = Invoke-CRFlow $c @'
local h = GetPlayerHandle()
if not IsValid(h) then return { valid = false } end
local p = GetPosition(h)
local st = exu and exu.GetPlayerControlState and exu.GetPlayerControlState()
local mask = st and st.available and st.requestedMask or nil
return { valid = true, above = p.y - GetTerrainHeightAndNormal(p), mask = mask }
'@
        Add-CRFlowCheck "c$c craft valid, on the ground, controls free" ($p.valid -and $p.above -lt 8 -and ($null -eq $p.mask -or $p.mask -eq 0)) $p
        Write-Host "PLAYER c$c $(ConvertTo-Json $p -Compress)"
    }
    $phase
}
