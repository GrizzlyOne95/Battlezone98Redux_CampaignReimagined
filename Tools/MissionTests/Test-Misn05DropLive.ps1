# Live check of misn05's dropship opening (two ships: Montana + armory, then the crew).
#
# Run with OpenShim/reverse_engineering/Run-BZRCoopMission.ps1 -Mission misn05cr
# -Scenario <this file> -CampaignContent <content staged from THIS worktree> -Clients 2.
# Dot-sourced by the runner; CRFlow helpers come from BZRCoopMission.ps1.
$dropClients = @(Get-CRFlowClientIndices)
$dropGuests = @($dropClients | Where-Object { $_ -ne 0 })

Invoke-CRFlowStep 'clients ready; leader plans the drop and holds the stock opening' {
    foreach ($c in $dropClients) {
        Wait-CRFlowEvent $c attach -TimeoutSeconds 120 | Out-Null
        Wait-CRFlow $c 'return role().ready' -TimeoutSeconds 90 | Out-Null
    }
    Wait-CRFlow 0 'return M.dropin ~= nil and M.dropin.phase ~= "done" and M.cr05dropHold == true' -TimeoutSeconds 20 | Out-Null
    $r = Invoke-CRFlow 0 'return {gameStart = M.game_start == true, ships = M.dropin.lead and #M.dropin.lead.hulls or 0, cargo = M.dropin.lead and #M.dropin.lead.cargo or 0}'
    Add-CRFlowCheck 'stock opening waits during the drop' (-not $r.gameStart) $r
    Add-CRFlowCheck 'two ships planned, Montana and armory carried' ($r.ships -eq 2 -and $r.cargo -eq 2) $r
    # Drop ops reach guests through ApplyPresentation, not native, so watch guest state, not op events.
    foreach ($c in $dropGuests) { Wait-CRFlow $c 'return M.dropin ~= nil and M.dropin.go == true' -TimeoutSeconds 30 | Out-Null }
    $r
}

# The hold ends at ramp release; phase "done" waits for ship 2 to lift, which needs the players to drive clear.
Invoke-CRFlowStep 'drop releases; stock opening and briefing start' {
    Wait-CRFlow 0 'return M.dropin.released == true and not M.cr05dropHold' -TimeoutSeconds 60 | Out-Null
    Wait-CRFlow 0 'return M.game_start' -TimeoutSeconds 30 | Out-Null
    foreach ($c in $dropGuests) { Wait-CRFlowOp $c AddObjective 'misn0501.otf' -TimeoutSeconds 30 | Out-Null }
    'released'
}

Invoke-CRFlowStep 'Montana and armory reach their authored spots; every player is down and free' {
    # Give the cargo 12 s to drive down the ramp to its spot.
    $checkAt = [double](Invoke-CRFlow 0 'return GetTime() + 12')
    Wait-CRFlow 0 "return GetTime() >= $checkAt" -TimeoutSeconds 20 | Out-Null
    $base = Invoke-CRFlow 0 @'
local function d(h, x, z) if not IsValid(h) then return -1 end local p = GetPosition(h) return math.sqrt((p.x - x)^2 + (p.z - z)^2) end
local r, s = GetHandle("avrecy-1_recycler"), GetHandle("avslf0_armory")
return { recy = d(r, 1620.8, 99771.1), slf = d(s, 1557.8, 99802.6), recyTeam = IsValid(r) and GetTeamNum(r), slfTeam = IsValid(s) and GetTeamNum(s) }
'@
    Add-CRFlowCheck 'Montana within 30 m of its authored spot' ($base.recy -ge 0 -and $base.recy -lt 30) $base
    Add-CRFlowCheck 'armory within 30 m of its authored spot' ($base.slf -ge 0 -and $base.slf -lt 30) $base
    foreach ($c in $dropClients) {
        $p = Invoke-CRFlow $c @'
local h = GetPlayerHandle()
if not IsValid(h) then return { valid = false } end
local p = GetPosition(h)
local mask = exu and exu.GetControlMask and exu.GetControlMask() or nil
return { valid = true, spot = math.sqrt((p.x - 1538.3)^2 + (p.z - 99778.9)^2), above = p.y - GetTerrainHeightAndNormal(p), mask = mask }
'@
        Add-CRFlowCheck "c$c craft landed near the player spot" ($p.valid -and $p.spot -lt 120 -and $p.above -lt 8) $p
        Write-Host "PLAYER c$c $(ConvertTo-Json $p -Compress)"
    }
    $base
}
