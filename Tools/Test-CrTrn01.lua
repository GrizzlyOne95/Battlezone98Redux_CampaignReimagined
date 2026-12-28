-- Offline walkthrough of Scripts/crtrn01.lua: the live test's own bot plays the whole
-- mission in a small stand-in for the engine.
--   1. fast player: wins, nothing cut off, nothing appears near the player
--   2. patient player: every spoken line is heard, in order
--   3. save and load in the middle of every stage, then on to the win
--   4. riding the carrier shuttle up and back, on foot and in the Scout, with a save in every phase
--   5. losing the Scout brings one that can be boarded
-- Run from the repository root: lua5.1 Tools/Test-CrTrn01.lua

package.path = "Scripts/?.lua;" .. package.path
local MAP = dofile("Tools/MissionTests/crtrn01_map.lua")
local realPrint = print

local function World(opts)
    local w = { now = 0.0, objs = {}, voice = {}, log = {}, scrap = 0, pilot = 0, radar = 0, sat = 0, active = 0, wavs = {} }
    local nextId, loading = 100, false
    local function live() assert(not loading, "engine call during Load()") end
    local function obj(h) return w.objs[h] end

    local function make(odf, team, x, z, label)
        nextId = nextId + 1
        w.objs[nextId] = { odf = odf, team = team, x = x, z = z, label = label, piloted = label ~= "avfigh0_wingman",
            health = 1000, max = 1000, ammo = 500, cmd = 0 }
        return nextId
    end
    w.make = make
    local function born(odf, team, x, z)
        local h = make(odf, team, x, z)
        AddObject(h)
        return h
    end

    for _, o in ipairs(MAP.objects) do make(o[1], o[2], o[3], o[4], o[5]) end
    local function find(label) for h, o in pairs(w.objs) do if o.label == label then return h end end end
    w.find = find
    w.player = find("asuser0_person")

    print = function(text)
        w.log[#w.log + 1] = text
        if text:find("KEY 48") then w.hop() end
        if text:find("KEY 08") then w.sat = 1 - w.sat end
        if text:find("KEY 43") then w.look = w.now + 3 end -- C looks down while it is held
        if opts.verbose then realPrint((text:gsub("\n", ""))) end
    end
    function w.reticle()
        local me = obj(w.player)
        if w.look and w.now < w.look then return { x = me.x + 40, y = 0, z = me.z } end
    end
    -- H climbs out; walking into an empty craft climbs in.
    function w.hop()
        local me = obj(w.player)
        if me.odf == "aspilo" or me.odf == "asuser" then return end
        me.piloted = false
        w.player = make("aspilo", 1, me.x + 5, me.z)
    end
    function w.board()
        local me = obj(w.player)
        if me.odf ~= "aspilo" and me.odf ~= "asuser" then return end
        for h, o in pairs(w.objs) do
            if h ~= w.player and not o.piloted and o.odf ~= "eggeizr1" and math.abs(o.x - me.x) + math.abs(o.z - me.z) < 2 and me.v and me.v.x ^ 2 + me.v.z ^ 2 > 1 then
                w.objs[w.player] = nil
                w.player, o.team, o.piloted = h, 1, true
                return
            end
        end
    end
    AiCommand = { NONE = 0, GO = 3, ATTACK = 4, FOLLOW = 5, GO_TO_GEYSER = 15 }
    SetLabel = function() end
    GetTime = function() return w.now end
    SetVector = function(x, y, z) return { x = x, y = y, z = z } end
    BuildDirectionalMatrix = function(v) return v end
    GetPlayerHandle = function() live() return w.player end
    GetHandle = function(label) live() return find(label) end
    IsValid = function(h) live() return obj(h) ~= nil end
    IsAlive = function(h) live() return obj(h) ~= nil and (obj(h).piloted or h == w.player) end
    IsPerson = function(h) return obj(h).odf == "asuser" or obj(h).odf == "aspilo" end
    IsOdf = function(h, odf) return obj(h) ~= nil and obj(h).odf == odf end
    GetOdf = function(h) return obj(h).odf end
    GetTeamNum = function(h) return obj(h).team end
    GetPosition = function(a, i)
        live()
        if type(a) == "string" then
            local pt = assert(MAP.paths[a], "no such path: " .. a)[(i or 0) + 1]
            return pt and { x = pt[1], y = 0, z = pt[2] }
        end
        assert(obj(a), "GetPosition on a dead handle")
        return { x = obj(a).x, y = obj(a).y or 10, z = obj(a).z }
    end
    GetPathPointCount = function(n) return #assert(MAP.paths[n], n) end
    GetTerrainHeightAndNormal = function() return 10.0 end
    BuildObject = function(odf, team, pos) live() local h = born(odf, team, pos.x, pos.z) obj(h).y = pos.y return h end
    RemoveObject = function(h) w.objs[h] = nil end
    RemovePilot = function(h) obj(h).piloted = false end
    KillPilot = RemovePilot
    SetTransform = function(h, v) live() obj(h).x, obj(h).y, obj(h).z = v.x, v.y, v.z end
    GetFront = function(h) assert(obj(h)) return { x = 1, y = 0, z = 0 } end
    -- The shuttle plays its cues unattached, with a volume: the engine drops attached ones over 150 m away.
    StartSound = function(wav, h, _, _, volume)
        assert(io.open("Assets/Sounds/" .. wav, "rb"), wav):close()
        assert(h == nil and volume >= 1 and volume <= 100 or obj(h), "sound on a dead handle")
    end
    IsCraft = function(h) return obj(h).odf:find("^[as]v") ~= nil and not obj(h).odf:find("^avdrop") end
    local function each(test)
        local list, i = {}, 0
        for h, o in pairs(w.objs) do if test(o) then list[#list + 1] = h end end
        return function() i = i + 1 return list[i] end
    end
    AllObjects = function() live() return each(function() return true end) end
    ObjectsInRange = function(r, v) live() return each(function(o)
        return (o.x - v.x) ^ 2 + ((o.y or 10) - v.y) ^ 2 + (o.z - v.z) ^ 2 < r * r end) end
    SetVelocity = function(h, v) obj(h).v = v end
    GiveWeapon = function(h, weapon, slot) obj(h).rifle = weapon end
    GetWeaponClass = function(h, slot) return slot == 0 and "aprifle" or slot == 1 and obj(h).rifle or "" end
    SetWeaponMask = function(h) assert(obj(h).rifle == "gsnipe", "no sniper rifle") end
    FireAt = function() end
    Damage = function(h, n) obj(h).health = obj(h).health - n end
    for _, n in ipairs({ "SetObjectiveOn", "SetObjectiveOff", "SetIndependence", "SetName" }) do
        _G[n] = function(h) assert(obj(h), n .. " on a dead handle") end
    end
    SetObjectiveName = function(h, n) assert(obj(h) and #n > 0 and #n < 24, n) end
    ClearObjectives = function() w.panel = {} end
    AddObjective = function(name, color, _, text)
        assert(#name <= 16 and type(text) == "string" and #text > 0 and #text < 90, text)
        w.panel[#w.panel + 1] = text
    end
    IsSelected = function(h) return w.selected == h end
    IsDeployed = function(h) return obj(h).up == true end
    GetCurrentCommand = function(h) return obj(h) and obj(h).cmd or 0 end
    GetUserTarget = function() return w.target end
    SetUserTarget = function(h) w.target = h end
    GetCurHealth = function(h) return obj(h).health end
    GetMaxHealth = function(h) return obj(h).max end
    SetCurHealth = function(h, v) obj(h).health = v end
    SetMaxHealth = function(h, v) obj(h).max = v end
    GetCurAmmo = function(h) return obj(h).ammo end
    GetMaxAmmo = function() return 500 end
    SetCurAmmo = function(h, v) obj(h).ammo = v end
    GetScrap = function() return w.scrap end
    SetScrap = function(_, v) w.scrap = v end
    SetMaxScrap = function() end
    GetPilot = function() return w.pilot end
    SetPilot = function(_, v) w.pilot = v end
    local function order(cmd) return function(h, who) obj(h).cmd, obj(h).who, obj(h).up = cmd, who, false end end
    Stop, Goto, Attack, Follow = order(0), order(3), order(4), order(5)
    Build = function(rig, odf) obj(rig).build = odf end
    Dropoff = function(rig, at)
        w.jobs = w.jobs or {}
        w.jobs[#w.jobs + 1] = { w.now + 8, obj(rig).build, at.x, at.z }
    end
    SucceedMission = function() w.won = true end
    FailMission = function() error("the mission failed the player") end
    UseItem = function() return nil end

    local COST = { avscav = 4, avfigh = 6, avmuf = 10, avcnst = 8, avtank = 8 }
    local MENU = { avrecy = { [1] = "avscav", [5] = "avfigh", [6] = "avmuf", [8] = "avcnst" }, avmuf = { [1] = "avtank" } }
    -- The Rig's own menu starts with 1 Follow Me and 2 Go To Nav.
    local RIG = { [3] = "abspow", [4] = "abtowe", [5] = "abcomm" }
    package.loaded.crreqfix = { Initialize = function() end }
    package.loaded.bzfile = {}
    package.loaded.CRKeyNames = nil
    package.loaded.DiffUtils = { SetupTeams = function() end }
    exu = {
        GetRadarState = function() return w.radar end, SetRadarState = function(v) w.radar = v end,
        GetSatState = function() return w.sat end,
        IsPowered = function() return true end, -- The Scout mesh, whose second submesh carries the hull skin.
        GetSubEntityCount = function() return 2 end,
        GetSubEntityMaterial = function(h, i) return i == 1 and (obj(h).skin or "avfigh00") or "glass" end,
        SetSubEntityMaterial = function(h, i, name)
            assert(i == 1, "only the hull skin is replaced, by index")
            obj(h).skin = name
            w.painted = (w.painted or 0) + 1
        end,
        GetReticleHit = function()
            local at = w.reticle()
            if at then return "terrain", nil, at end
        end,
        -- The rifle hits a cockpit 30 m off only once the view has come down.
        FireWeapons = function(h, mask)
            assert(mask ~= 2 or obj(h).rifle == "gsnipe", "no sniper rifle")
            local tank = CRTRN01_TEST.State().tank
            local gap = obj(tank) and math.abs(obj(tank).x - obj(h).x) + math.abs(obj(tank).z - obj(h).z)
            if gap and gap < 45 and w.reticle() then RemovePilot(tank) end
        end,
        SelectOne = function(h) w.selected, w.category = h, nil end,
        SelectNone = function() w.selected, w.category = nil, nil end,
        PressCommandMenuKey = function(key)
            if type(key) == "number" then
                local text = table.concat(w.panel, " ")
                assert(text:find("ress " .. key, 1, true) or text:find("then " .. key, 1, true), "the lesson does not name key " .. key .. ": " .. text)
            end
            -- Nothing selected: 4 lists the cameras, then 1 picks the first one.
            if not w.selected then
                if w.category == 4 and key == 1 then w.target = CRTRN01_TEST.State().nav else w.category = key end
                return
            end
            if key == "alt" then return Goto(w.selected, w.target) end
            local o = obj(w.selected)
            if o.odf == "avcnst" then
                if RIG[key] then return Build(w.selected, RIG[key], 0) end
                if key == "space" and o.build then
                    Dropoff(w.selected, assert(w.reticle(), "the reticle is not on the ground"))
                    o.build = nil
                end
                return
            end
            if o.up and MENU[o.odf] and MENU[o.odf][key] then
                local odf = MENU[o.odf][key]
                assert(w.scrap >= COST[odf], "not enough scrap for " .. odf)
                w.scrap = w.scrap - COST[odf]
                w.jobs = w.jobs or {}
                w.jobs[#w.jobs + 1] = { w.now + 5, odf, o.x + 15, o.z }
            elseif o.up and key == 0 then
                o.up, o.cmd = false, 0
            elseif key == 1 then
                Follow(w.selected, w.player)
            end
        end,
    }
    package.loaded.exu = exu
    package.loaded.ScriptSubtitles = {
        Initialize = function() end, Update = function() end,
        IsActive = function() return w.now < w.active end,
        Play = function(wav) w.wavs[#w.wavs + 1] = wav w.active = w.now + 6 end,
        Display = function(text, _, _, _, seconds) assert(#text < 160, text) w.active = w.now + seconds end,
    }

    local GEYSER = { eggeizr1 = true }
    function w.step(dt)
        w.now = w.now + dt
        for i = #(w.jobs or {}), 1, -1 do
            local j = w.jobs[i]
            if w.now >= j[1] then
                table.remove(w.jobs, i)
                born(j[2], 1, j[3], j[4])
            end
        end
        for h, o in pairs(w.objs) do
            local to = o.who and (type(o.who) == "string" and GetPosition(o.who, 0) or obj(o.who)) or nil
            if to and h ~= w.player then
                local d = math.sqrt((to.x - o.x) ^ 2 + (to.z - o.z) ^ 2)
                local near = o.cmd == 3 and 2 or 25
                if d > near then
                    o.x, o.z = o.x + (to.x - o.x) / d * 15 * dt, o.z + (to.z - o.z) / d * 15 * dt
                elseif o.cmd == 3 and (o.odf == "avturr" or (type(o.who) ~= "string" and GEYSER[to.odf])) then
                    o.up, o.cmd, o.who = true, 0, nil
                end
            end
            if o.odf == "aprepa" and obj(w.player) and math.abs(obj(w.player).x - o.x) + math.abs(obj(w.player).z - o.z) < 8 then o.health = 0 end
            if o.team == 1 and (o.up and o.odf == "avturr" or (o.odf == "avfigh" and h ~= w.player and o.piloted)) then
                for _, e in pairs(w.objs) do
                    if e.team == 2 and math.sqrt((e.x - o.x) ^ 2 + (e.z - o.z) ^ 2) < 120 then e.health = e.health - 100 * dt end
                end
            end
        end
        local me = obj(w.player)
        if me.v and (me.odf == "aspilo" or me.odf == "asuser") then me.x, me.z = me.x + me.v.x * dt, me.z + me.v.z * dt end
        for h, o in pairs(w.objs) do if o.health <= 0 then w.objs[h] = nil end end
        w.board()
        Update(dt)
        local s = CRTRN01_TEST.State()
        assert(s.won or not w.panel or #w.panel >= 2, "no instructions on screen at stage " .. s.stage .. " step " .. s.step)
    end
    function w.reload()
        local saved = Save()
        loading = true
        dofile("Scripts/crtrn01.lua")
        Load(saved)
        loading = false
        dofile("Tools/MissionTests/crtrn01_bot.lua")
    end

    BOT_PATIENT = opts.patient
    dofile("Scripts/crtrn01.lua")
    dofile("Tools/MissionTests/crtrn01_bot.lua")
    Start()
    return w
end

local function Run(name, opts, each)
    local w = World(opts)
    while not w.won and w.now < 6000 do
        w.step(0.1)
        if each then each(w) end
    end
    print = realPrint
    local s = CRTRN01_TEST.State()
    assert(w.won, name .. ": stopped at stage " .. s.stage .. " step " .. s.step .. "\n" .. table.concat(w.log, "", math.max(1, #w.log - 12)))
    for _, line in ipairs(w.log) do
        assert(not line:find("POPIN") and not line:find("CUTOFF") and not line:find("STUCK"), name .. ": " .. line)
    end
    print(string.format("ok   %-10s won at %.0f s, %d spoken lines", name, w.now, #w.wavs))
    return w
end

Run("fast", { verbose = arg[1] == "-v" })

local patient = Run("patient", { patient = true })
local heard = table.concat(patient.wavs, " ")
for _, wav in ipairs({ "misn0101", "misn0104", "misn0105", "misn0107", "misn0109", "misn0110", "misn0113", "misn0111", "misn0114",
    "tran0201", "tran0202", "tran0205", "tran0206", "tran0207", "tran0208", "tran0209", "tran0301", "tran0302",
    "tran0303", "tran0304", "tran0305", "tran0306", "tran0307", "tran0309", "tran0308", "tran0314", "tran0310", "tran0401", "tran0402",
    "tran0405", "tran0407", "tran0408", "tran0409", "tran0410", "tran0411", "tran0415", "tran0418", "tran0420", "tran0421", "tran0403",
    "tran0404", "tran0423" }) do
    local at = heard:find(wav, 1, true)
    assert(at, "never heard " .. wav)
    assert(io.open("Config/durations.csv"):read("*a"):find(wav, 1, true), wav .. " has no duration, so it would be talked over")
end

local reloaded = {}
Run("save/load", {}, function(w)
    local s = CRTRN01_TEST.State()
    local key = s.stage .. "." .. s.step
    if s.stage > 0 and not s.won and not reloaded[key] and w.now > s.stepTime + 1.0 then
        reloaded[key] = true
        w.reload()
    end
end)

local lost
Run("lost ride", {}, function(w)
    local s = CRTRN01_TEST.State()
    if s.stage == 2 and not lost and w.now > s.stepTime + 5 then
        lost = true
        local o = w.objs[w.player]
        w.objs[w.player] = nil
        w.player = w.make("aspilo", 1, o.x, o.z)
        BOT.expected = "avfigh"
    end
end)
assert(lost)

-- The shuttle: board on the pad, ride, step out on the carrier, ride back. The lesson waits meanwhile.
for _, how in ipairs({ "Scout", "foot" }) do
    local at, saved, held, trip, flown = nil, {}, nil, 0, {}
    Run("ride " .. how, {}, function(w)
        local s = CRTRN01_TEST.State()
        local h = s.shuttle
        if s.stage < 2 or w.now < 20 or trip == 3 then return end
        local me = w.objs[w.player]
        local function stand(along) me.x, me.y, me.z = h.px - h.hx * along, h.py + 5, h.pz end
        if not at then
            -- The bot plays on by moving the player, so it rests during the trip.
            at, held, BOT_REST = w.now, s.stage .. "." .. s.step, true
            if how == "foot" then w.hop() me = w.objs[w.player] end
        end
        assert(w.now < at + 400, "the ride never ended: " .. h.phase .. " " .. h.at)
        assert(held == s.stage .. "." .. s.step, "the lesson went on without the player")
        if not saved[h.at .. h.phase] and trip > 0 and w.now > h.t0 + 1 then saved[h.at .. h.phase] = true w.reload() return end
        if h.phase == "open" then
            if trip == 0 and h.at == "pad" then stand(0) trip = 1
            elseif trip == 1 and h.at == "deck" and not h.carried then
                assert(me.y > 200, "not on the deck")
                stand(60) me.y = h.py + 1
                trip, h.left = 2, w.now
            elseif trip == 2 and h.at == "deck" and h.left and w.now > h.left + 60 then
                assert(CRTRN01_TEST.State().awayAt, "the lesson is not waiting")
                stand(0) h.left = nil
            elseif trip == 2 and h.at == "pad" and not h.carried then
                assert(me.y < 20, "not back on the ground")
                trip, BOT_REST = 3, nil
                if how == "foot" then stand(70) end
            end
        elseif h.at == "deck" then
            assert(s.awayAt, "the lesson went on for a moment on the carrier")
        end
        if h.phase == "fly" then 
            assert(h.odf == "avdropc" or h.odf == "avdropt" or h.odf == "avdroph", "flying with the ramp open")
            flown[h.odf] = true
        end
        if h.phase == "fly" and h.carried then
            assert(math.abs(me.x - h.px) < 1 and math.abs(me.z - h.pz) < 1, "left behind")
        end
    end)
    assert(trip == 3, "no round trip")
    assert(flown.avdropc and flown.avdropt and flown.avdroph, "the engine pods never swung")
    for _, phase in ipairs({ "padopen", "padshut", "padfly", "deckopen", "deckshut", "deckfly" }) do assert(saved[phase], "never saved in " .. phase) end
end

-- Something parked on the ramp holds the ship, and the player is told. A landing ship puts people under it aside.
local trip, block, since = 0, nil, nil
Run("in the way", {}, function(w)
    local s = CRTRN01_TEST.State()
    local h, me = s.shuttle, w.objs[w.player]
    if s.stage < 2 or w.now < 20 or trip == 4 then return end
    local function stand(along) me.x, me.y, me.z = h.x - along, h.y + 5, h.z end
    if trip == 0 then
        BOT_REST, since, trip = true, w.now, 1
    elseif trip == 1 and h.phase == "open" and h.at == "pad" then
        if not block then block = w.make("avfigh", 1, h.x - 35, h.z) stand(0) since = w.now end
        if w.now > since + 40 then
            assert(h.blockedAt and s.toldBlocked, "nobody told the player about the blocked ramp")
            w.objs[block], trip = nil, 2
            stand(400)
        end
    elseif trip == 2 and h.phase == "fly" and h.at == "deck" then
        stand(0) me.y = h.y
        trip = 3
    elseif trip == 3 and h.phase == "open" and h.at == "pad" then
        assert(math.abs(me.x - h.x) > 46, "the ship landed on the player")
        trip, BOT_REST = 4, nil
    end
end)
assert(trip == 4)

-- A save made before the shuttle existed still plays on.
local old
Run("old save", {}, function(w)
    local s = CRTRN01_TEST.State()
    if not old and s.stage == 3 then old = true s.shuttle = nil w.reload() end
end)
assert(old)

-- An empty gun must refill in every lesson.
local emptied = {}
Run("dry guns", {}, function(w)
    local s = CRTRN01_TEST.State()
    if s.stage == 0 or s.won then return end
    local key = s.stage .. "." .. s.step
    if emptied[key] == nil then
        emptied[key] = w.player
        SetCurAmmo(w.player, 0)
    elseif emptied[key] == w.player then
        assert(GetCurAmmo(w.player) > 0, "still out of ammo at stage " .. key)
        emptied[key] = false
    end
end)

-- Losing the Rig after the power plant is up must not ask for the power plant again.
local rigLost
local function Asked(w)
    local count = 0
    for _, line in ipairs(w.log) do
        if line:find("press 3 for S-Power", 1, true) then count = count + 1 end
    end
    return count
end
local before
local w = Run("lost rig", {}, function(w)
    local s = CRTRN01_TEST.State()
    if s.stage == 15 and s.step == 2 and not rigLost then
        rigLost = true
        before = Asked(w)
        w.objs[s.built.avcnst] = nil
    end
end)
assert(rigLost and before > 0)
assert((w.painted or 0) > 0, "no drone got the training paint")
assert(Asked(w) == before, "asked for the power plant again after losing the Rig")
print("crtrn01: all walkthroughs passed")
