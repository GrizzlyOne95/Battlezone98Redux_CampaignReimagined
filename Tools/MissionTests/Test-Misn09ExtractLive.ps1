# Live check of misn09's dropship extraction: the win does not end the mission, a dropship lands beside the players and
# opens its ramp, every client's craft is put inside the hold, the ramp closes, and only then the success result arrives.
#
# Run with OpenShim/reverse_engineering/Run-BZRCoopMission.ps1 -Mission misn09cr
# -Scenario <this file> -CampaignContent <content staged from THIS worktree> -Clients 2.
# Dot-sourced by the runner; CRFlow helpers come from BZRCoopMission.ps1. Modeled on Test-Misn08DropLive.ps1.
# The win is forced through the stock relic-at-the-factory path (M.relic within 100 m of the Unit Factory, no tug):
# the probe spawns the convoy, removes the CCA tug before it picks the relic up, and moves the relic to the factory.
$extClients = @(Get-CRFlowClientIndices)
$extGuests = @($extClients | Where-Object { $_ -ne 0 })

Invoke-CRFlowStep 'clients ready; convoy spawned, tug removed, relic moved to the factory (the win)' {
    foreach ($c in $extClients) {
        Wait-CRFlowEvent $c attach -TimeoutSeconds 120 | Out-Null
        Wait-CRFlow $c 'return role().ready' -TimeoutSeconds 90 | Out-Null
    }
    Invoke-CRFlow 0 'M.third_warning_time = 0; return true' | Out-Null
    Wait-CRFlow 0 'return M.third_warning == true and IsValid(M.relic) and IsValid(M.ccatug)' -TimeoutSeconds 90 | Out-Null
    $r = Invoke-CRFlow 0 @'
RemoveObject(M.ccatug)
M.relic_seized = false
SetPosition(M.relic, GetPosition(M.nsdfmuf))
M.win_check = 0
return true
'@
    Wait-CRFlow 0 'return M.game_over == true and M.extract ~= nil' -TimeoutSeconds 30 | Out-Null
    $r = Invoke-CRFlow 0 'return { over = M.game_over, phase = M.extract and M.extract.phase, result = M.coopResult == true, pending = M.coopPendingResult ~= nil }'
    Add-CRFlowCheck 'the win started the extraction and did not publish the result' ($r.over -and $r.phase -eq 'fly' -and -not $r.result -and -not $r.pending) $r
    # The leader's per-frame hull moves never reach guests; each guest flies its own copy along the announced plan.
    # Report only: a guest's Lua position of its copy matched the plan in misn07 while its screen still showed open sky
    # (avdropc is a building class; a non-owner's SetTransform does not move what it renders). Judge the screenshots.
    Wait-CRFlow 0 'return M.extract.phase == "fly" and GetTime() - M.extract.t0 > 8' -TimeoutSeconds 20 | Out-Null
    $hullLua = 'for h in AllObjects() do if IsOdf(h, "avdropc") then local p = GetPosition(h); return { p.x, p.y, p.z } end end return false'
    $lead = Invoke-CRFlow 0 $hullLua
    foreach ($c in $extGuests) {
        $g = Invoke-CRFlow $c $hullLua
        $gap = if ($lead -and $g) { [math]::Sqrt([math]::Pow($g[0] - $lead[0], 2) + [math]::Pow($g[1] - $lead[1], 2) + [math]::Pow($g[2] - $lead[2], 2)) } else { 1e9 }
        Write-Output ("GUESTHULL c$c " + (@{ lead = $lead; guest = $g; gap = $gap } | ConvertTo-Json -Compress))
    }
    $r
}

Invoke-CRFlowStep 'the ship lands and opens beside the players; every peer sees the avdropo hull' {
    Wait-CRFlow 0 'return M.extract and M.extract.phase == "open"' -TimeoutSeconds 40 | Out-Null
    $r = Invoke-CRFlow 0 @'
local e = M.extract
local h = e.hull
local out = { odf = h and IsValid(h) and GetOdf(h) or "none", phase = e.phase, sx = e.ship.sx, sz = e.ship.sz,
    x = e.ship.x, y = e.ship.y, z = e.ship.z, lx = e.ship.lx, lz = e.ship.lz, near = 1e9 }
local me = GetPlayerHandle()
if IsValid(me) and IsValid(h) then
    local a, b = GetPosition(me), GetPosition(h)
    out.near = math.sqrt((a.x - b.x)^2 + (a.z - b.z)^2)
end
return out
'@
    Add-CRFlowCheck 'landed as avdropo, 15-120 m from the leader' ($r.odf -eq 'avdropo' -and $r.near -gt 15 -and $r.near -lt 120) $r
    foreach ($c in $extGuests) {
        Wait-CRFlow $c 'for h in AllObjects() do if IsOdf(h, "avdropo") then return true end end return false' -TimeoutSeconds 20 | Out-Null
        $seen = Invoke-CRFlow $c 'for h in AllObjects() do if IsOdf(h, "avdropo") then return true end end return false'
        Add-CRFlowCheck "c$c sees the replicated open-ramp hull" ($seen -eq $true) $seen
        $gm = Invoke-CRFlow $c 'return { unresolved = M.coopUnresolved or 0 }'
        Add-CRFlowCheck "c$c resolved the beacon without giving up" ($gm.unresolved -eq 0) $gm
    }
    $script:extShip = $r
    $r
}

Invoke-CRFlowStep 'one client aboard: the ramp stays open; then every client aboard: the ramp closes' {
    $s = $script:extShip
    $i = 0
    foreach ($c in $extClients) {
        $along = -4 - 8 * $i
        $lat = if ($i % 2 -eq 0) { -7 } else { 7 }
        $x = $s.x + $s.sx * $along + $s.lx * $lat
        $z = $s.z + $s.sz * $along + $s.lz * $lat
        $y = $s.y + 6
        $lua = "local p=SetVector($x,$y,$z);SetTransform(GetPlayerHandle(),BuildDirectionalMatrix(p,SetVector($($s.sx),0,$($s.sz))));SetVelocity(GetPlayerHandle(),SetVector(0,0,0));return true"
        Invoke-CRFlow $c $lua | Out-Null
        if ($i -eq 0 -and $extClients.Count -gt 1) {
            Start-Sleep -Seconds 4
            $mid = Invoke-CRFlow 0 'return { phase = M.extract.phase, result = M.coopResult == true, pending = M.coopPendingResult ~= nil }'
            Add-CRFlowCheck 'a client still outside: the ramp stays open, no result' ($mid.phase -eq 'open' -and -not $mid.result -and -not $mid.pending) $mid
        }
        $i++
    }
    Wait-CRFlow 0 'return M.extract.phase == "closing" or M.extract.phase == "ended"' -TimeoutSeconds 15 | Out-Null
    $r = Invoke-CRFlow 0 'local h = M.extract.hull; return { phase = M.extract.phase, odf = h and IsValid(h) and GetOdf(h) or "none" }'
    Add-CRFlowCheck 'everyone aboard: avdropx (closing) or ended' ($r.phase -eq 'closing' -or $r.phase -eq 'ended') $r
    $r
}

Invoke-CRFlowStep 'the ramp has closed; the success result arrives on every peer, once' {
    Wait-CRFlow 0 'return M.extract.phase == "ended"' -TimeoutSeconds 15 | Out-Null
    $r = Invoke-CRFlow 0 'return { phase = M.extract.phase, over = M.game_over }'
    Add-CRFlowCheck 'extraction ended after the ramp shut' ($r.phase -eq 'ended' -and $r.over) $r
    $r
}

Test-CRFlowResultParity -Expect SucceedMission -Debrief 'misn09w1.des' -Clients $extClients
