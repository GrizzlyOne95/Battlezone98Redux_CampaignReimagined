-- AI decoy drops are a difficulty-scaled roll, held for 3 s after a failed roll; allied AI
-- (human-team units) keep the always-drop behaviour.
local H = dofile("Tools/RuntimeTests/AiCoreTestHarness.lua")
local source = arg and arg[1] or "Scripts/aiCore.lua"
local aiCore = H.load(source)
local check, handle = H.check, H.handle

local realRandom = math.random
local rollValue = 1
math.random = function(n) if n then return rollValue end return 0.5 end

local function decoysBuilt()
    local n = 0
    for _, b in ipairs(H.built) do if b.odf == "apdecoy" or b[1] == "apdecoy" then n = n + 1 end end
    return n
end

H.try("chance table", function()
    local want = { [0] = 10, [1] = 20, [2] = 35, [3] = 50, [4] = 65 }
    local ok = true
    for d, pct in pairs(want) do
        exu.GetDifficulty = function() return d end
        if aiCore.GetDecoyChance() ~= pct then ok = false end
    end
    check("GetDecoyChance is 10/20/35/50/65 across d0-d4", ok)
end)

H.try("roll and hold", function()
    exu.GetDifficulty = function() return 0 end -- 10 %
    local u = handle { team = 5, odf = "svtank", craft = true }
    H.now = 100.0
    rollValue = 11 -- fail
    check("a failed roll drops nothing", aiCore.TryDeployDecoy(u, 8.0) == false and decoysBuilt() == 0)
    rollValue = 1  -- would pass, but the hold blocks it
    H.now = 102.0
    check("the 3 s hold blocks a re-roll", aiCore.TryDeployDecoy(u, 8.0) == false and decoysBuilt() == 0)
    H.now = 103.1
    check("after the hold a passing roll drops a decoy", aiCore.TryDeployDecoy(u, 8.0) == true and decoysBuilt() == 1)
    rollValue = 11
    H.now = 104.0
    check("the per-deploy cooldown still applies", aiCore.TryDeployDecoy(u, 8.0) == false)
    exu.GetDifficulty = function() return 4 end -- 65 %
    local v = handle { team = 5, odf = "svtank", craft = true }
    rollValue = 65
    check("d4 passes a roll of 65", aiCore.TryDeployDecoy(v, 8.0) == true)
    local w = handle { team = 5, odf = "svtank", craft = true }
    rollValue = 66
    check("d4 fails a roll of 66", aiCore.TryDeployDecoy(w, 8.0) == false)
end)

H.try("human-team bypass", function()
    exu.GetDifficulty = function() return 0 end
    aiCore.SetHumanTeam(6, true)
    local ally = handle { team = 6, odf = "avtank", craft = true }
    rollValue = 100 -- would fail every roll
    H.now = 200.0
    local before = decoysBuilt()
    check("allied AI always drops", aiCore.TryDeployDecoy(ally, 8.0) == true and decoysBuilt() == before + 1)
    aiCore.SetHumanTeam(6, nil)
end)

H.try("decoys and RED Field need a missile in flight", function()
    local victim = handle { team = 5, odf = "svfigh", craft = true }
    local other = handle { team = 5, odf = "svfigh", craft = true }
    local attacker = handle { team = 1, odf = "avltnk", craft = true }
    local realThreat = aiCore.IsMissileThreat
    aiCore.IsMissileThreat = function() return true end -- attacker carries a hornet
    local hooks = aiCore._ordnanceHooksInstalled
    aiCore._ordnanceHooksInstalled = true
    aiCore.TrackedOrdnanceThreats = {}
    check("a missile-armed attacker's cannon hit is not a missile attack",
        aiCore.IsMissileAttack(victim, attacker) == false)
    aiCore.TrackedOrdnanceThreats[9001] = { target = other }
    check("a missile at another unit does not count", aiCore.IsMissileAttack(victim, attacker) == false)
    aiCore.TrackedOrdnanceThreats[9002] = { target = victim }
    check("a tracked missile at the victim counts", aiCore.IsMissileAttack(victim, attacker) == true)
    aiCore.TrackedOrdnanceThreats = {}
    aiCore._ordnanceHooksInstalled = false
    check("without ordnance hooks the loadout check is the fallback",
        aiCore.IsMissileAttack(victim, attacker) == true)
    aiCore._ordnanceHooksInstalled = hooks
    aiCore.IsMissileThreat = realThreat
end)

H.try("AI never fires gnavdrop", function()
    local f = assert(io.open(source, "rb"))
    local text = f:read("*a")
    f:close()
    local list = text:match("self%.mineWeapons = (%b{})")
    check("mineWeapons excludes gnavdrop", list ~= nil and not list:find("gnavdrop", 1, true))
end)

math.random = realRandom
H.finish("aiCore decoy")
