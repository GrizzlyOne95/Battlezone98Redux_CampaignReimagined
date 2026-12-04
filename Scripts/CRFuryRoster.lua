-- Saved deterministic composition for the faithful offline Mission 17/18 ports.
-- Existing waves, trigger order, destinations and total craft counts are retained.
local R = {}
function R.Select(odf, state)
    if odf == "boltmine" or odf == "boltmine2" then return "crfmine" end
    if odf ~= "hvsav" and odf ~= "hvsat" then return odf end
    state.crFuryIndex = (state.crFuryIndex or 0) + 1
    if state.crFuryIndex % 3 ~= 0 then return "crfraz" end
    return odf
end

-- Fury Walker (hvwalk) and Fury Turret (hvturr) are interspersed with the stock heavies from
-- Mission 14 on (Docs/FURY_FIGHTER.md, "Fury Walker and Fury Turret").
-- Walkers join mobile waves/raids/patrols; turrets hold defensive positions and deploy in place
-- (a turrettank cannot fire while driving).
R.WALKER, R.TURRET = "hvwalk", "hvturr"

-- Missions 17/18: every second heavy slot that Select kept becomes a new heavy instead. A slot that
-- holds ground in place (no movement order) gets the turret; anything sent somewhere gets the
-- walker. Call once per craft, when it is built, so the saved counter repeats after a load.
function R.Heavy(odf, state, hold)
    if odf ~= "hvsav" and odf ~= "hvsat" then return odf end
    state.crFuryHeavyIndex = (state.crFuryHeavyIndex or 0) + 1
    if state.crFuryHeavyIndex % 2 == 1 then return odf end
    return hold and R.TURRET or R.WALKER
end

-- Script-composed mobile waves (Mission 14): a Fury Walker joins on even waves from wave 2 on.
function R.Support(wave)
    wave = tonumber(wave) or 0
    if wave >= 2 and wave % 2 == 0 then return R.WALKER end
    return nil
end

-- A scripted Fury turret with nothing left to do digs in where it stands. Host only; checked every
-- DIG_IN_S so a turret still unfolding is not told to deploy again.
local DIG_IN_S = 3.0
function R.Track(state, h, odf)
    if odf ~= R.TURRET then return end
    state.crFuryTurrets = state.crFuryTurrets or {}
    state.crFuryTurrets[#state.crFuryTurrets + 1] = h
end
function R.DeployNow(h)
    if type(Deploy) == "function" and IsValid(h) and IsAlive(h) then
        if type(IsDeployed) ~= "function" or not IsDeployed(h) then Deploy(h) end
    end
end
function R.PlaceTurret(state, team, where)
    local h = BuildObject(R.TURRET, team, where)
    if IsValid(h) then
        R.Track(state, h, R.TURRET)
        R.DeployNow(h)
    end
    return h
end
function R.DigIn(state)
    local list = state.crFuryTurrets
    if not list or #list == 0 then return end
    if type(Deploy) ~= "function" or type(IsDeployed) ~= "function" then return end
    local now = GetTime()
    if now < (state.crFuryDigInAt or 0) then return end
    state.crFuryDigInAt = now + DIG_IN_S
    local live = {}
    for _, h in ipairs(list) do
        if IsValid(h) and IsAlive(h) then
            live[#live + 1] = h
            local busy = type(IsBusy) == "function" and IsBusy(h)
            if not busy and not IsDeployed(h) then Deploy(h) end
        end
    end
    state.crFuryTurrets = live
end
return R
