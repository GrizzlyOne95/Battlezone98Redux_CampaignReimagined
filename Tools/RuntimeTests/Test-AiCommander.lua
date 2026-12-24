-- The Strategy Simulator commander tank (Scripts/aiCommander.lua).
local H = dofile("Tools/RuntimeTests/AiCoreTestHarness.lua")
local calls = { claims = 0, releases = 0, built = {} }
local craft = {}
BuildAt = function(_, odf) calls.built[#calls.built + 1] = odf end
CanBuild = function() return true end
GetFront = function() return H.vec(0, 0, 1) end
local aiCore = H.load("Scripts/aiCore.lua")
package.loaded.aiCore = aiCore
exu.HasVehicleControl = function() return true end
exu.ClaimVehicleControl = function() calls.claims = calls.claims + 1 return true end
exu.SetVehicleControls = function(_, c) calls.controls = c return true end
exu.ReleaseVehicleControl = function() calls.releases = calls.releases + 1 return true end
package.loaded.exu = exu
local M = dofile("Scripts/aiCommander.lua")
local check = H.check
local C = aiCore.AiCommand

local function obj(t) t.pos = t.pos or { x = 0, y = 0, z = 0 } return H.handle(t) end
local function tank(x, extra)
    local t = { team = 2, odf = "svtank", class = "wingman", craft = true, pos = { x = x, y = 0, z = 0 },
        health = 1, ammo = 1, pilot = true }
    for k, v in pairs(extra or {}) do t[k] = v end
    return obj(t)
end
aiCore.GetCachedTeamCraft = function(team) return craft[team] or {} end
IsPerson = function(h) return h.person == true end
IsAliveAndPilot = function(h) return h.alive ~= false and h.pilot == true end
GetHealth = function(h) return h.health or 1 end
GetAmmo = function(h) return h.ammo or 1 end
GetWeaponClass = function(h, slot) return h.weapons and h.weapons[slot] or "" end

local function fresh()
    craft = {}
    calls.claims, calls.releases, calls.controls, calls.built = 0, 0, nil, {}
    H.now = H.now + 1000
    local t = aiCore.AddTeam(2, 2)
    t.pool, t.pilots, t.commanderState, t.commanderPilot, t.commanderItem = {}, {}, nil, nil, nil
    t:SetConfig("humanRules", true)
    H.core.recycler[2] = obj { team = 2, odf = "svrecy", class = "recycler", craft = true }
    H.core.constructor[2] = nil
    H.core.armory = H.core.armory or {}
    H.core.armory[2] = nil
    local c = tank(20)
    t:SetCommander(c)
    return t, c
end
local function step(t, seconds) H.now = H.now + (seconds or 1) M.Update(t) end

H.try("fights", function()
    local t, c = fresh()
    local foe = tank(120, { team = 1, odf = "avtank" })
    craft[1] = { tank(900, { team = 1 }), foe }
    step(t)
    check("attacks the enemy it can see", c.command == C.ATTACK and c.target == foe)
    c.pos = { x = 900, y = 0, z = 0 }
    step(t)
    check("lets go too far from what it guards", c.command ~= C.ATTACK)
end)

H.try("aims for itself", function()
    local t, c = fresh()
    local axes = { right_x = 1, right_y = 0, right_z = 0, up_x = 0, up_y = 1, up_z = 0, front_x = 0, front_y = 0, front_z = 1 }
    GetTransform = function() return axes end
    local seen = true
    exu.HasLineOfSight = function() return seen end
    step(t)
    check("drives normally in peace", calls.claims == 0)
    local foe = tank(20, { team = 1, odf = "avtank" })
    foe.pos = { x = 20, y = 0, z = 100 }
    craft[1] = { foe }
    step(t) step(t, 0.1)
    local o = calls.controls
    check("in range it takes the controls", calls.claims == 1 and math.abs(o.strafe) == 1)
    check("and fires at what is in front", o.fire and math.abs(o.steer) < 0.01)
    c.vel = { x = 20, y = 0, z = 0 }
    M.SHOTS_INHERIT = true
    step(t, 0.1)
    check("sliding right it aims left when shots keep its speed", calls.controls.steer > 0.05)
    M.SHOTS_INHERIT, c.vel = false, nil
    foe.pos = { x = 80, y = 0, z = 60 }
    step(t, 0.1)
    check("turns right (negative) to a target on the right, without firing", calls.controls.steer < -0.5 and not calls.controls.fire)
    local side, turned = calls.controls.strafe, false
    for _ = 1, 20 do step(t, 0.1) turned = turned or calls.controls.strafe ~= side end
    check("slides both ways", turned)
    seen = false
    step(t, 0.6)
    check("no clear shot: the stock AI drives", calls.releases == 1)
    seen = true
    step(t, 0.6)
    M.BeforeSave(t)
    check("a save finds no claim", calls.releases == 2 and not t.commanderState.fighting)
    c.health = 0.3
    step(t) step(t, 0.1)
    check("leaving, the stock AI drives", not t.commanderState.fighting)
end)

H.try("withdraws", function()
    local t, c = fresh()
    local depot = obj { team = 2, odf = "sbhang", class = "repairdepot", building = true }
    t.depotMgr.depots = { [depot] = { type = "repair" } }
    craft[1] = { tank(120, { team = 1 }) }
    c.health = 0.3
    step(t)
    check("hurt, it leaves the fight for the hangar", c.command == C.GET_REPAIR and c.target == depot)
    step(t, 3)
    check("and stays away", c.command == C.GET_REPAIR)
    c.health = 0.9
    step(t) step(t, 2)
    check("repaired, it fights again", c.command == C.ATTACK)

    t, c = fresh()
    t.depotMgr.depots = {}
    c.health = 0.3
    step(t)
    check("no hangar: back to the Recycler", c.command == C.FOLLOW and c.target == H.core.recycler[2])
    step(t, 40)
    check("but it does not hide for ever", t.commanderState.mode == nil)
    c.health = 0.1
    step(t, 2)
    check("even near death", t.commanderState.mode == nil)
    t.depotMgr.depots = { [depot] = { type = "repair" } }
    step(t, 2)
    check("a new hangar is used at once", c.command == C.GET_REPAIR)
end)

H.try("weapons", function()
    local t, c = fresh()
    H.core.armory[2] = obj { team = 2, odf = "svslf", class = "armory", craft = true }
    GetArmoryHandle = function(team) return H.core.armory[team] end
    OpenODF = function(name) return name end
    GetODFInt = function() return 4 end
    local odfs = { -- stock names; CR's Armory lists sspblst and sspsmort
        ["svslf.odf"] = { cannonItem1 = "spmini", cannonItem2 = "spblst", mortarItem1 = "spmort" },
        ["spmini.odf"] = { weaponName = "gminisov" }, ["spblst.odf"] = { weaponName = "gblast" },
        ["spmort.odf"] = { weaponName = "gmortar" },
    }
    GetODFString = function(file, _, key) return odfs[file] and odfs[file][key] or "" end
    H.scrap = H.scrap or {}
    local scrap = 30
    GetScrap = function() return scrap end
    step(t)
    check("no guns before the first squad", #calls.built == 0)
    t.firstSquadReady = true
    scrap = 10
    step(t, 10)
    check("nor with the scrap needed elsewhere", #calls.built == 0)
    scrap = 30
    step(t, 10)
    check("the CCA buys a Blast Cannon", calls.built[1] == "spblst" and t.commanderItemOdf == "spblst")
    local item = obj { team = 2, odf = "spblst", class = "wpnpower" }
    t:AddObject(item)
    check("the item is kept for the commander", t.commanderItem == item and item.team == 2)
    step(t)
    check("and fetched", c.command == C.GET_WEAPON and c.target == item)
    c.weapons = { [0] = "gblast", [1] = "gblast" }
    item.valid, item.alive = false, false
    t.commanderItem = nil
    step(t)
    check("a finished pickup does not leave it standing", c.command ~= C.GET_WEAPON)
    step(t, 40)
    check("then the mortar", calls.built[#calls.built] == "spmort")
end)

H.try("shot down", function()
    local removed
    local findTarget = aiCore.FindBestSniperTarget
    local pilots = 3
    GetPilot = function() return pilots end
    AddPilot = function(_, n) pilots = pilots + n end
    RemoveObject = function(h) removed = h; h.valid, h.alive = false, false end
    BuildObject = function(odf, team, where)
        return obj { team = team, odf = odf, class = "person", person = true, pilot = true, pos = where }
    end
    local t, c = fresh()
    step(t)
    local spare = tank(50)
    local p = obj { team = 2, odf = "sspilo", class = "person", person = true, pos = { x = 700, y = 0, z = 0 }, pilot = true }
    c.pos = { x = 700, y = 0, z = 0 }
    step(t)
    c.alive = false
    t.pilots = { p }
    t.pool = { spare }
    step(t)
    check("the ejected pilot is the commander", t.commanderPilot == p)
    step(t, 5)
    check("and takes no tank from far away", t:GetCommander() == nil)
    p.pos = { x = 60, y = 0, z = 0 }
    step(t, 5)
    check("home, it takes a tank the team built", t:GetCommander() == spare and #t.pool == 0 and t.commanderPilot == nil)
    check("and is not left standing outside as well", removed == p)

    t, c = fresh()
    step(t)
    p = obj { team = 2, odf = "sspilo", class = "person", person = true, pos = { x = 0, y = 0, z = 0 }, pilot = true }
    c.alive = false
    t.pilots = { p }
    step(t)
    p.alive, p.valid = false, false
    step(t)
    check("killed on foot", t.commanderPilot == nil)
    step(t, 6)
    check("with nobody to shoot it waits inside", t.commanderPilot == nil and t.commanderTankWantedUntil ~= nil)
    aiCore.FindBestSniperTarget = function() return spare end
    step(t, 6)
    local again = t.commanderPilot
    check("an enemy at the base: it is out on foot", again ~= nil and again ~= p and again.odf == "sspilo" and again.team == 2)
    check("for a pilot of the team", pilots == 3)
    step(t, 6)
    check("one is enough", t.commanderPilot == again)
    again.pos = { x = 20, y = 0, z = 0 }
    step(t)
    again.alive, again.valid = false, false
    step(t, 20)
    check("home again, it does not come straight out with a full rifle", t.commanderPilot == nil)
    step(t, 31)
    check("later it does", t.commanderPilot ~= nil)
    t.commanderPilot.alive, t.commanderPilot.valid = false, false
    aiCore.FindBestSniperTarget = findTarget
    step(t)
    t.pool = { tank(50) }
    step(t, 6)
    check("inside, it takes the next tank", t:GetCommander() ~= nil and t.commanderPilot == nil)

    t, c = fresh()
    step(t)
    c.pilot = false
    check("an emptied tank is no commander", t:GetCommander() == nil)
    c.alive = false
    p = obj { team = 2, odf = "sspilo", class = "person", person = true, pos = { x = 20, y = 0, z = 0 }, pilot = true }
    p.pos = { x = 100, y = 0, z = 0 }
    t.pilots = { p }
    step(t)
    local prize = tank(110, { odf = "avtank" })
    t.pilotStealTarget = { [p] = prize }
    step(t)
    p.alive = false
    step(t)
    check("it drives on in the tank it took", t:GetCommander() == prize)
end)

H.try("snipes", function()
    local p = obj { team = 2, odf = "sspilo", class = "person", person = true }
    local scav = tank(30, { team = 1, odf = "avscav", class = "scavenger" })
    local best = tank(90, { team = 1, odf = "avtank" })
    craft = { [1] = { scav, best } }
    aiCore.IsHumanCraft = function() return false end
    producer.CostCache = {}
    OpenODF = function(name) return { file = name } end
    GetODFInt = function(file) -- the game raises an error for a unit
        assert(file.file, "ParameterDB expected")
        return string.find(file.file, "avtank", 1, true) and 8 or 4
    end
    local source = aiCore.FindBestSniperTarget(p, 200)
    check("the dearest target, not the nearest", source == best)
    aiCore.IsHumanCraft = function(h) return h == scav end
    check("the player before anything else", aiCore.FindBestSniperTarget(p, 200) == scav)
    check("only in range", aiCore.FindBestSniperTarget(p, 10) == nil)
end)

io.write(string.format("%d aiCommander checks passed\n", H.passed or 0))
