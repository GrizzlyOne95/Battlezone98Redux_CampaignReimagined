-- Strategy Simulator gadgets (Scripts/aiGadgets.lua): RED Field/Phantom VIR, Thumper, flares.
local H = dofile("Tools/RuntimeTests/AiCoreTestHarness.lua")
local bought = {}
BuildAt = function(_, odf, target) bought[#bought + 1] = { odf = odf, target = target } end
CanBuild = function(h) return h.busy ~= true end
local scrap = 100
H.costs["apredf.odf"], H.costs["apphan.odf"] = 1, 1
GetScrap = function() return scrap end
local odfText = {
    ["avslf.odf"] = { specialItem1 = "apflar", specialItem6 = "apredf", specialItem7 = "apphan" },
    ["apflar.odf"] = { weaponName = "gflare" },
    ["apredf.odf"] = { weaponName = "gredfld" },
    ["apphan.odf"] = { weaponName = "gphantom" },
    ["avtank.odf"] = { weaponHard1 = "GC1", weaponHard3 = "GS1" },
}
GetODFString = function(odf, _, key, default) return (odfText[odf.odf] or {})[key] or default end
GetCurAmmo = function(h) return h.ammoPoints or 1000 end
GetTransform = function(h) return { front_x = 0, front_y = 0, front_z = h.facing or 1 } end
local aiCore = H.load("Scripts/aiCore.lua")
package.loaded.aiCore = aiCore
local M = dofile("Scripts/aiGadgets.lua")
local check, C = H.check, aiCore.AiCommand

local craft = {}
aiCore.GetCachedTeamCraft = function(team) return craft[team] or {} end
IsAliveAndPilot = function(h) return h.alive ~= false end

local function obj(t) t.pos = t.pos or { x = 0, y = 0, z = 0 } return H.handle(t) end
local function tank(z, extra)
    local t = { team = 2, odf = "avtank", class = "wingman", craft = true, pos = { x = 0, y = 0, z = z },
        weapons = { [0] = "gatstab", [2] = "gquake" }, mask = 1 }
    for k, v in pairs(extra or {}) do t[k] = v end
    return obj(t)
end

local seenPlayer
local function fresh()
    craft, bought, scrap, seenPlayer = {}, {}, 100, nil
    H.now = H.now + 1000
    aiCore.TrackedOrdnanceThreats, aiCore.TrackedMissileAllocations = {}, {}
    local t = aiCore.AddTeam(2, 1)
    t:SetConfig("humanRules", true)
    t.pool, t.squads, t.gadgetState, t.commanderItem, t.gadgetItem, t.gadgetItemOdf = {}, {}, nil, nil, nil, nil
    t.firstSquadReady = true
    t.Knows = function(_, h) return h.hidden ~= true end
    t.IsReplacingFactory = function() return false end
    t.GetCommander = function() return t.testCommander end
    t.testCommander = nil
    t.EnemyPlayer = function() if seenPlayer then return seenPlayer, seenPlayer.pos, 0.5 end end
    t.weaponMgr = aiCore.WeaponManager.new(2)
    t.weaponMgr.teamObj = t
    t.ResetWeaponMask = function(_, h) h.mask = 1 end
    H.core.armory[2] = obj { team = 2, odf = "avslf", class = "armory" }
    return t, H.core.armory[2]
end
local function step(t, seconds) H.now = H.now + (seconds or 1) M.Update(t) end

local nextOrdnance = 0
local function missile(target, threatType)
    nextOrdnance = nextOrdnance + 1
    local shooter = tank(500, { team = 1 })
    aiCore.TrackedOrdnanceThreats[nextOrdnance] = { target = target, shooter = shooter, threatType = threatType }
end
local function volley(t, n, threatType)
    local victim = tank(300)
    for _ = 1, n do missile(victim, threatType) end
    step(t)
    aiCore.TrackedOrdnanceThreats = {}
end

H.try("score", function()
    local t = fresh()
    volley(t, 3, "image")
    check("three missiles score three", math.abs(t.gadgetState.score - 3) < 0.05)
    step(t, 0.6)
    check("counted once", t.gadgetState.score <= 3)
    local before = t.gadgetState.score
    for _ = 1, 30 do step(t, 3) end
    check("halves in about 90 s", math.abs(t.gadgetState.score / before - 0.5) < 0.02)
    craft[1] = { tank(900, { team = 1, odf = "svrckt", weapons = { "ghornet" }, hidden = true }) }
    before = t.gadgetState.score
    step(t)
    check("an unseen rocket tank adds nothing", t.gadgetState.score < before)
    craft[1][1].hidden = nil
    step(t)
    check("a seen one does", t.gadgetState.score > before - 0.02)
end)

H.try("buys", function()
    local t, armory = fresh()
    local a, b = tank(0), tank(5)
    t.squads = { { leader = a, members = { a, b } } }
    scrap = 10
    volley(t, 8, "radar")
    check("keeps scrap spare", #bought == 0)
    scrap = 100
    t.commanderItem = obj {}
    step(t)
    check("waits for the commander's gun", #bought == 0)
    t.commanderItem = nil
    t.firstSquadReady = false
    step(t)
    check("waits for the first squad", #bought == 0)
    t.firstSquadReady = true
    armory.busy = true
    step(t)
    check("waits for a free Armory", #bought == 0)
    armory.busy = false
    step(t)
    check("buys the RED Field against radar missiles", #bought == 1 and bought[1].odf == "apredf"
        and bought[1].target == a and t.gadgetItemOdf == "apredf")
    step(t)
    check("buys once", #bought == 1)
    t.gadgetItem, t.gadgetItemOdf = obj {}, nil
    step(t)
    check("sends the tank for it", a.command == C.GO and aiCore.Fetching[a] > H.now)
    a.weapons = { [0] = "gatstab", [2] = "gredfld" }
    t.weaponMgr.thumperUsers = { { handle = a, mask = 4 } }
    step(t)
    local fields = t.weaponMgr.fieldUsers
    check("registers the new field", #fields == 1 and fields[1].handle == a and fields[1].mask == 4)
    check("drops the replaced Thumper", #t.weaponMgr.thumperUsers == 0)
    a.mask = 4 aiCore.CountermeasureState = { [a] = { nextFieldTime = H.now + 3.5 } }
    for _ = 1, 12 do step(t) end
    check("gets its guns back after a field reaction", a.mask == 1)
    volley(t, 8, "radar")
    check("a second tank", #bought == 2 and bought[2].target == b)
    b.weapons = { [0] = "gatstab", [2] = "gredfld" }
    step(t)
    t.squads[1].members[3] = tank(9)
    volley(t, 8, "radar")
    check("no more than two", #bought == 2)
end)

H.try("retries", function()
    local t = fresh()
    t.pool = { tank(0) }
    volley(t, 8, "image")
    check("Phantom VIR against image missiles", bought[1].odf == "apphan")
    for _ = 1, 400 do
        missile(t.pool[1], "image")
        step(t)
        aiCore.TrackedOrdnanceThreats = {}
    end
    check("gives up after three tries", #bought == M.TRIES and t.gadgetState.order == nil)
end)

H.try("thumper", function()
    local t = fresh()
    seenPlayer = tank(40, { team = 1 })
    local a = tank(0, { command = C.ATTACK, target = seenPlayer })
    local b = tank(2, { command = C.ATTACK, target = seenPlayer })
    t.weaponMgr.thumperUsers = { { handle = a, mask = 4 }, { handle = b, mask = 4 } }
    t.weaponMgr.thumperRate = 0
    t.Config.thumperChance = 0
    a.facing, b.facing = -1, -1
    step(t)
    check("not when facing away", a.mask == 1 and b.mask == 1)
    a.facing, b.facing = 1, 1
    step(t)
    check("selects the Thumper on one tank only", a.mask == 4 and b.mask == 1)
    H.now = H.now + M.THUMP_HOLD + 0.1
    t.weaponMgr:UpdateThumpers(0.1)
    check("WeaponManager puts the guns back", a.mask == 1 and not t.weaponMgr.thumperUsers[1].active)
    step(t, 0.5)
    check("the other may follow", b.mask == 4)
    H.now = H.now + 2
    t.weaponMgr:UpdateThumpers(0.1)
    step(t, 1)
    check("cooldown per tank", a.mask == 1 and b.mask == 1)
    step(t, M.THUMP_COOLDOWN)
    check("fires again after it", a.mask == 4)

    local c = tank(0)
    t.testCommander = c
    step(t, 20)
    t.weaponMgr.thumperUsers = {}
    step(t, 20)
    check("commander gets a mask", M.WantsThumper(t, c, seenPlayer) == 4 and c.mask == 1)
    H.now = H.now + 0.5
    check("held for the shot", M.WantsThumper(t, c, seenPlayer) == 4)
    H.now = H.now + M.THUMP_HOLD
    check("then released", M.WantsThumper(t, c, seenPlayer) == nil)
    H.now = H.now + M.THUMP_COOLDOWN
    check("not at other targets", M.WantsThumper(t, c, tank(30, { team = 1 })) == nil)
    seenPlayer.pos = { x = 0, y = 0, z = 200 }
    check("not out of range", M.WantsThumper(t, c, seenPlayer) == nil)
end)

H.try("flares", function()
    local t = fresh()
    local tanks = {}
    for i = 1, 5 do tanks[i] = tank(i, { weapons = { [0] = "gatstab", [3] = "gflare" } }) end
    local function drops()
        local n = 0
        for _, h in ipairs(tanks) do n = n + (h.mask == 8 and 1 or 0) end
        return n
    end
    missile(tanks[1], "image")
    step(t)
    check("no flare against an image missile", drops() == 0)
    aiCore.TrackedOrdnanceThreats = {}
    for i = 1, 5 do missile(tanks[i], "heat") end
    step(t)
    check("three flares alive at most", drops() == 3 and #t.gadgetState.flares == 3)
    for _, h in ipairs(tanks) do h.mask = 1 end
    step(t, 5)
    check("none again within 10 s", drops() == 0)
    step(t, 6)
    check("again afterwards", drops() == 3)
end)

H.try("human rules only", function()
    local t = fresh()
    t:SetConfig("humanRules", false)
    t.pool = { tank(0) }
    seenPlayer = tank(40, { team = 1 })
    for _ = 1, 10 do missile(t.pool[1], "heat") end
    local masks = #H.weaponMasks
    step(t)
    check("does nothing", t.gadgetState == nil and #bought == 0 and #H.weaponMasks == masks
        and M.WantsThumper(t, t.pool[1], seenPlayer) == nil)
end)

H.finish("aiGadgets")
