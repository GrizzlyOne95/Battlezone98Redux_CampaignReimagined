-- The real co-op registry loads shared Lua helpers through require().
package.path = "Scripts/?.lua;" .. package.path
-- Execute the complete mission with separate Lua 5.1 environments and the real
-- CRCoop registry. Engine/network mocks verify script decisions, not Redux
-- native map loading, physics, pathfinding, Lua wire serialization, or EXU hooks.
-- Peer replicas and the BZRNet envelope are separate: missing object handles
-- cannot become valid merely because a mission message reached a client.
local PeerTransport = dofile("Tools/RuntimeTests/BZRPeerTransportSim.lua")
local transport, reliableSend = nil, false
local births = {}
local function copy(object)
    local result = {}; for k, v in pairs(object) do result[k] = v end; return result
end
local checks = 0
local function check(value, message)
    assert(value, message)
    checks = checks + 1
end
-- Guests fly local copies of the moving dropship stages (CRDropIn guestShips); building, moving and removing those
-- copies is presentation, not gameplay, so the gameplay counts below leave them out.
local function guestCopies(peer)
    local own = {}
    for _, c in ipairs(peer.calls) do
        if c[1] == "BuildObject" and type(c[3]) == "string" and c[3]:find("drop[actx]$") then own[c[2]] = true end
    end
    return own
end
local function gameplayCount(peer, name)
    local own, n = guestCopies(peer), 0
    for _, c in ipairs(peer.calls) do if c[1] == name and not own[c[2]] then n = n + 1 end end
    return n
end
local now, objects, peers, packets, nextObject = 0, {}, {}, {}, 0
local labels = { "player-1_hover", "apcamr352_camerapod", "apcamr350_camerapod", "apcamr351_camerapod", "apcamr-1_camerapod", "avrecy-1_recycler", "svrecy-1_recycler", "svmuf-1_factory", "svscav-1_scavenger", "avmuf0_factory", "avfigh0_wingman" }
local distances = {}
local function reset()
    now, objects, peers, packets, nextObject = 0, {}, {}, {}, 0
    distances, births = {}, {}
    transport = PeerTransport.New(function(packet)
        if peers[packet.to] then
            peers[packet.to].env.Receive(packet.from, packet.kind, unpack(packet.args))
        end
    end)
    for _, label in ipairs(labels) do
        objects[label] = { alive = true, team = label:find("^sv") and 5 or 1,
            odf = label, health = 1000, maxHealth = 1000, deployed = false }
    end
end
local function count(peer, name)
    local n = 0
    for _, c in ipairs(peer.calls) do if c[1] == name then n = n + 1 end end
    return n
end
local function last(peer, name)
    for i = #peer.calls, 1, -1 do if peer.calls[i][1] == name then return peer.calls[i] end end
end
local function makePeer(id, team, network, options)
    options = options or {}
    local p = { id = id, team = team, net = network, hosting = team == 1,
        calls = {}, difficulty = team == 1 and 3 or 0, player = "player" .. id }
    peers[id] = p
    objects[p.player] = { alive = true, team = team, odf = "avtank", health = 1000, maxHealth = 1000 }
    p.view = (not network or team == 1) and objects or {}
    for _, other in pairs(peers) do
        for h, object in pairs(objects) do other.view[h] = copy(object) end
    end
    local view = p.view
    local function record(name, ...)
        p.calls[#p.calls + 1] = { name, ... }
    end
    local e = setmetatable({}, { __index = _G })
    e._G = e
    p.printed = {}
    e.print = function(...) p.printed[#p.printed + 1] = table.concat({ ... }, " ") end
    e.IsNetGame = function() return p.net end
    e.IsHosting = function() return p.hosting end
    e.GetTime = function() return now end
    e.GetPlayerHandle = function(remote)
        check(remote == nil, "remote GetPlayerHandle(team) must never be used")
        return p.player
    end
    e.SetLabel = function(h, l) record("SetLabel", h, l) end
    e.GetHandle = function(label) return view[label] and label end
    e.IsValid = function(h) return view[h] ~= nil and view[h].alive end
    e.IsAlive = e.IsValid
    e.IsCraft = function(h) return e.IsValid(h) and not tostring(h):find("solar") end
    e.IsLocal = function(h) return view[h] and (view[h].team == team or (team == 1 and (view[h].team == 0 or view[h].team >= 5))) end
    e.GetCargo = function(h) return view[h] and view[h].cargo end
    e.HasCargo = function(h) return e.GetCargo(h) ~= nil end
    e.GetTug = function(cargo)
        for h, o in pairs(view) do if o.alive and o.cargo == cargo then return h end end
    end
    e.IsPerson = function(h) return view[h] and view[h].odf == "aspilo" end
    e.IsAudioMessageDone = function() return p.audioDone == true end
    e.GetLastEnemyShot = function() return p.shot or 0 end
    e.GetOdf = function(h) return view[h] and view[h].odf end
    e.SetTeamNum = function(h, t) record("SetTeamNum", h, t); view[h].team = t end
    e.IsOdf = function(h, odf) return view[h] and view[h].odf == odf end
    e.GetTeamNum = function(h) return view[h] and view[h].team or 0 end
    e.GetHealth = function(h) return view[h].health / view[h].maxHealth end
    e.GetMaxHealth = function(h) return view[h].maxHealth end
    e.SetMaxHealth = function(h, value) record("SetMaxHealth", h, value); view[h].maxHealth = value end
    e.SetCurHealth = function(h, value) record("SetCurHealth", h, value); view[h].health = value end
    e.IsDeployed = function(h) return view[h] and view[h].deployed end
    e.GetDistance = function(a, b)
        if view[a] and view[a].odf == "apcamr" and view[b] and view[b].odf == "obdata" then return 20 end
        if tostring(a):find("player") and b == "launch_pad" then
            for _, human in pairs(peers) do
                if human.player == a then return human.nearLaunch and 20 or 1000 end
            end
        end
        if tostring(a):find("built") and b == "launch_pad" then return 20 end
        return distances[tostring(a) .. ":" .. tostring(b)] or 1000
    end
    e.GetPosition = function(h) return { x = 0, y = 0, z = 0 } end
    e.GetPositionNear = function(pos) return pos end
    e.GetVelocity = function() return { x = 0, y = 0, z = 0 } end
    e.CountUnitsNearObject = function(target, distance, objectTeam, odf)
        local n = 0
        for h, object in pairs(view) do
            if object.alive and object.team == objectTeam and (odf == nil or object.odf == odf) and
                e.GetDistance(h, target) < distance then n = n + 1 end
        end
        return n
    end
    local function iterator()
        local key
        return function()
            key = next(view, key)
            while key and not view[key].alive do key = next(view, key) end
            return key
        end
    end
    e.AllCraft, e.AllObjects = iterator, iterator
    e.SetVector = e.SetVector or function(x, y, z) return { x = x or 0, y = y or 0, z = z or 0 } end
    e.GetTerrainHeightAndNormal = function() return 149, { x = 0, y = 1, z = 0 } end
    e.BuildObject = function(odf, objectTeam, pos)
        nextObject = nextObject + 1
        local h = "built" .. nextObject
        view[h] = { alive = true, team = objectTeam, odf = odf, health = 1000, maxHealth = 1000 }
        births[h] = now + 0.8
        record("BuildObject", h, odf, objectTeam)
        e.AddObject(h)
        return h
    end
    e.RemoveObject = function(h) record("RemoveObject", h); if view[h] then view[h].alive = false end end
    -- The dropship opening moves only objects this machine owns (its own craft; the leader's ships and AI cargo).
    e.BuildDirectionalMatrix = function(pos, dir) return { pos = pos, dir = dir } end
    e.SetTransform = function(h, m)
        check(e.IsValid(h) and e.IsLocal(h), "SetTransform on a remote or missing object: " .. tostring(h))
        record("SetTransform", h, m)
    end
    e.Stop = function(h, how) record("Stop", h, how) end
    e.CameraObject = function(...) check(p.cameraUp, "camera object without ready"); record("CameraObject", ...) end
    e.CameraCancelled = function() return p.skip == true end
    e.CameraReady = function() check(not p.cameraUp, "camera opened twice"); p.cameraUp = true; record("CameraReady"); p.skip = false end
    e.CameraFinish = function() check(p.cameraUp, "camera finished without an active camera"); p.cameraUp = false; record("CameraFinish") end
    e.Send = function(to, kind, ...)
        for i = 1, select("#", ...) do local v = select(i, ...); assert(type(v) ~= "string" or #v <= 127, "Send string over 127 bytes on " .. tostring(kind)) end
        local args = { ... }
        -- Conservative payload estimate: doubles plus per-field type tags;
        -- strings include terminators. Actual handle encoding is smaller.
        local bytes = 4
        for _, value in ipairs(args) do bytes = bytes + (type(value) == "string" and #value + 2 or 9) end
        check(bytes < 244, "mission packet exceeds stock payload budget: " .. kind)
        for target, peer in pairs(peers) do
            if target ~= id and (to == 0 or to == nil or target == to) then
                transport:Send(id, target, kind, args, reliableSend)
            end
        end
    end
    for _, name in ipairs({ "Attack", "Goto", "Retreat", "Follow", "Defend", "Defend2", "Patrol",
        "AddHealth", "Damage", "SetCommand", "SetCritical", "SetPathLoop", "SetVelocity",
        "SetPosition", "SetLabel", "SetIndependence", "SetAIP", "MakeExplosion", "SetWeaponMask", "SetScrap", "SetPilot", "SetObjectiveName", "SetObjectiveOn",
        "SetObjectiveOff", "SetUserTarget", "ClearObjectives", "AddObjective", "UpdateObjective",
        "CameraPath", "StartSound", "DisplayMessage", "Ally", "UnAlly", "FailMission", "SucceedMission" }) do
        local n = name
        e[n] = function(...)
            if n == "SetObjectiveOn" or n == "SetObjectiveName" or n == "SetUserTarget" then
                check(e.IsValid((...)), "presentation used a not-yet-replicated handle")
            end
            if n == "CameraPath" then check(p.cameraUp, "camera path without ready") end
            record(n, ...)
        end
    end
    e.StopAudioMessage = function(...) record("StopAudioMessage", ...) end
    e.Pickup = function(...) record("Pickup", ...) end
    e.AiCommand = { UNDEPLOY = 21 }
    local function noop() end
    local aiTeam = { SetConfig = noop, Config = {}, SetCustomStrategy = noop,
        PlanDefensivePerimeter = noop, FindOptimalSiloLocation = noop }
    local ai = { ResetObjectCacheTracking = noop, TrackWorldObject = noop, RefreshObjectCache = noop,
        ActiveTeams = { [1] = aiTeam, [5] = aiTeam },
        AddObject = function(h)
            check(e.IsLocal(h) and not p.coop.IsHumanCraft(h), "aiCore registered remote/human craft")
            record("aiAdd", h)
        end, Factions = { NSDF = 1, CCA = 2 }, Bootstrap = noop,
        AddSpecialObject = function(h) record("AddSpecialObject", h) end,
        Update = function() record("aiUpdate") end, Save = function() return {} end, Load = noop }
    local pilot = { SetCargoJob = function(key, job) p.cargoJob = job end, Initialize = function(options) p.pilotOptions = options end,
        AddObject = function(h) record("PilotAdd", h) end, Save = function() return {} end,
        Update = function() record("pilotUpdate") end }
    local subtitles = { Play = function(file) record("Play", file); return file end,
        Queue = function(file) record("Queue", file) end, Stop = function() record("Stop") end,
        Update = function() record("subtitlesUpdate") end, Initialize = noop }
    local modules = {
        crreqfix = { Initialize = noop }, exu = {
            GetMyNetID = function() return id end, GetDifficulty = function() return p.difficulty end,
            SetDifficulty = function(d) p.difficulty = d end,
            DisableStartingRecycler = function() record("DisableStartingRecycler") end,
            SetLives = function(lives) record("SetLives", lives) end,
        }, aiCore = ai, PlayerPilotMode = pilot, ScriptSubtitles = subtitles,
        TerrainClutter = { BuildLayer = function() record("clutter") end },
        DiffUtils = { SetupTeams = function() return aiTeam, aiTeam end,
            Get = function() return { res = 1, index = p.difficulty } end, ScaleEnemy = function(n) return n end, ScaleRes = function(n) return n end,
            ScaleTimer = function(n) return n end },
        Environment = { Init = noop, Update = function() record("environmentUpdate") end, Save = function() return {} end },
        CRMarsWeather = { AllowWindPush = true, Init = function(options) p.weatherOptions = options end,
            Shutdown = noop, SetAutomatic = function(enabled) p.weatherAutomatic = enabled end,
            GetTargetLevel = function() return p.weatherTarget or 1 end,
            GetLevel = function() return p.weatherLevel or 1 end,
            SetTargetLevel = function(level) p.weatherTarget = level; record("weatherTarget", level) end,
            ForceLevel = function(level, seconds, transition) p.weatherLevel = level; record("weatherForce", level, seconds, transition) end,
            Update = function() record("weatherUpdate") end, Save = function() return {} end },
        PersistentConfig = { Settings = {}, Initialize = noop, UpdateInputs = noop,
            UpdateHeadlights = noop },
    }
    -- The real dropship opening (its pure parts have their own test: Tools/RuntimeTests/Test-CRDropIn.lua). Without it
    -- (options.noDropIn) require fails and the mission must fall back to the stock start.
    if not options.noDropIn then modules.CRDropIn = setfenv(assert(loadfile("Scripts/CRDropIn.lua")), e)() end
    -- CRHoldOrder needs the EXU/OpenShim bridges, which this harness does not load.
    modules.CRHoldOrder = { Setup = noop, OnAddObject = noop, Load = noop }
    modules.CRCoopComms = assert(loadfile("Scripts/CRCoopComms.lua"))()
    modules.CRWire = assert(loadfile("Scripts/CRWire.lua"))()
    modules.CRCoopRespawn = assert(loadfile("Scripts/CRCoopRespawn.lua"))()
    e.package = setmetatable({loaded={exu=modules.exu}}, {__index=package})
    modules.CRCoop = setfenv(assert(loadfile("Scripts/CRCoop.lua")), e)()
    e.require = function(name) return assert(modules[name], name) end
    modules.CRCombatAI = setfenv(assert(loadfile("Scripts/CRCombatAI.lua")), e)()
    setfenv(assert(loadfile("Scripts/misn04cr.lua")), e)()
    p.env, p.coop = e, modules.CRCoop
    p.env.Start()
    p.state = p.env.Save()
    return p
end
local function replicate()
    for _, peer in pairs(peers) do
        if peer.view ~= objects then
            for h, object in pairs(objects) do
                if not births[h] or now >= births[h] then peer.view[h] = copy(object) end
            end
        end
    end
end
local function tick(seconds, reverse, drop)
    now = now + seconds
    replicate()
    for _, p in pairs(peers) do p.env.Update() end
    transport:Step(now, reverse, drop)
end
local function settle()
    for i = 1, 30 do tick(0.1) end
end
-- The dropship opening holds the stock start until the ramps are down (the last ship lands at
-- 2.5 + 16 s, the ramps take 2.6 s more).
local function land()
    for i = 1, 50 do tick(0.5) end
end
local function registerAll()
    for _, p in pairs(peers) do
        for id, other in pairs(peers) do p.env.CreatePlayer(id, "P" .. id, other.team) end
    end
end

local function killWave(host, number)
    for i = 1, 6 do local h = host.state["w" .. number .. "u" .. i]; if h then objects[h].alive = false end end
end
local function discover(host, guest)
    distances[guest.player .. ":" .. host.state.relic] = 100
    tick(0.1); settle()
    check(host.state.discoverrelic and host.state.cheater, "guest failed to discover relic")
end
for _, mode in ipairs({ false, true }) do
    reliableSend = mode
    reset()
    local host = makePeer(10, 1, true)
    local clients = { makePeer(20, 2, true), makePeer(30, 3, true), makePeer(40, 4, true) }
    registerAll()
    for i = 1, 30 do tick(0.1, not mode or i < 8, function(packet) return i < 8 and (packet.kind == "E" or packet.kind == "A") end) end
    check(not host.state.missionstart and host.state.cr04dropHold, "stock opening did not wait for the dropships")
    land(); settle()
    check(host.state.missionstart, "leader opening blocked")
    check(#host.state.scriptedTeam2Handles == 8, "opening defenders not isolated")
    for _, c in ipairs(clients) do
        check(not c.state.missionstart and gameplayCount(c, "BuildObject") == 0 and count(c, "aiUpdate") == 0, "guest ran simulation")
        check(c.state.dropin and c.state.dropin.released and c.state.dropin.crew[c.team], "guest missed the drop plan")
        for _, call in ipairs(c.calls) do
            if call[1] == "SetTransform" then check(call[2] == c.player or guestCopies(c)[call[2]], "guest pinned a craft it does not own") end
        end
        check(count(c, "Play") == 1 and c.difficulty == 3, "opening/difficulty lost or duplicated")
        check(last(c, "SetScrap")[2] == c.team and count(c, "SetScrap") == 1, "resources not owner-local")
        check(count(c, "DisableStartingRecycler") == 1 and last(c, "SetLives")[2] == 999, "native hooks missing")
        check(count(c, "environmentUpdate") > 0 and count(c, "weatherUpdate") > 0, "guest local modules missing")
        check(c.weatherAutomatic == false and c.weatherOptions.windPush == false, "guest has independent weather physics")
    end
    check(host.weatherAutomatic and host.weatherOptions.windPush == false, "host weather setup missing")
    check(not host.pilotOptions.shouldManageHandle(clients[1].player), "pilot mode claimed guest")
    -- Delayed marker replicas must resolve before the ordered event ACK.
    discover(host, clients[1])
    for _, c in ipairs(clients) do
        check(count(c, "CameraPath") > 0, "discovery camera missing")
        check(last(c, "SetObjectiveOn")[2] == host.state.relic, "relic marker missing")
    end
    clients[1].skip = true; host.skip = true; tick(0.1); settle()
    check(not host.state.cin1done and count(clients[1], "CameraFinish") > 0, "local skip changed shared timeline")
    tick(24); settle()
    check(host.state.cin1done, "stuck audio blocked discovery timer")
    -- Guest-owned tug returns cargo; leader neither orders nor automates it.
    local tug = clients[1].env.BuildObject("avhaul", 2, "start")
    objects[tug] = copy(clients[1].view[tug]); objects[tug].cargo = host.state.relic
    host.view[tug] = objects[tug]
    tick(1); settle()
    check(host.state.halfway and host.state.relicCarrier == tug, "guest tow not recognized")
    check(host.state.tug ~= tug and host.cargoJob.preferredCarrier ~= tug, "guest tug became automated carrier")
    check(not host.pilotOptions.shouldManageHandle(tug), "pilot mode claimed guest-owned tug")
    for _, c in ipairs(clients) do check(last(c, "SetObjectiveOn")[2] == tug, "guest cargo marker missing") end
    -- Drive all five authored waves; every dynamic CCA stays off human teams.
    for wave = 1, 5 do
        host.state["wave" .. wave] = now - 1
        tick(0.1); settle()
        check(host.state["w" .. wave .. "u1"] ~= nil, "wave missing: " .. wave)
        killWave(host, wave); tick(0.1); settle()
    end
    check(host.state.wave5dead and host.state.weatherSetPiece, "final wave/set piece missing")
    for _, c in ipairs(clients) do check(c.weatherLevel == host.weatherLevel and c.weatherLevel == 5, "severe storm not replicated") end
    for _, call in ipairs(host.calls) do
        if call[1] == "BuildObject" and call[3]:find("^sv") then check(call[4] == 5, "CCA spawn on human team") end
        if call[1] == "aiAdd" then
            for _, h in ipairs(host.state.scriptedTeam2Handles) do check(call[2] ~= h, "aiCore stole scripted unit") end
        end
    end
    objects[host.player].alive = false
    host.player = "respawn10"; objects[host.player] = { alive = true, team = 1, odf = "aspilo", health = 1000, maxHealth = 1000 }
    tick(0.1); settle(); check(not host.state.missionfail and host.coop.IsHumanCraft(host.player), "respawn lost mission")
    distances[host.state.relic .. ":avrecy-1_recycler"] = 50
    objects["svrecy-1_recycler"].alive = false
    host.audioDone = true; tick(0.1); settle()
    check(host.state.relicsecure and host.state.basesecure and host.state.cin_started, "secure gates failed")
    tick(21)
    for i = 1, 80 do tick(0.1, not mode or i < 8, function(packet) return i < 8 and packet.kind == "E" end) end
    check(count(host, "SucceedMission") == 1, "leader result missing/duplicated")
    for _, c in ipairs(clients) do check(count(c, "SucceedMission") == 1 and last(c, "SucceedMission")[3] == "misn04w1.des", "guest result missing") end
    check(host.view ~= clients[1].view and transport.delivered > 0, "replica transport unused")
    if mode then check(transport.retries > 0 and transport.rejected > 0, "reliable ordering not tested") end
end
reliableSend = false
-- Destruction must beat both previously latched secure flags.
for _, loss in ipairs({ { "avrecy-1_recycler", "misn04l3.des" }, { "relic", "misn04l2.des" } }) do
    reset(); local host = makePeer(10, 1, true); local guest = makePeer(20, 2, true)
    registerAll(); land(); settle()
    host.state.relicsecure, host.state.basesecure = true, true
    objects[loss[1] == "relic" and host.state.relic or loss[1]].alive = false
    tick(0.1); settle(); settle()
    check(count(host, "FailMission") == 1 and count(guest, "FailMission") == 1, "replicated destruction loss missing")
    check(last(guest, "FailMission")[3] == loss[2] and count(guest, "SucceedMission") == 0, "destruction became victory")
end
-- CCA theft retains debrief and a finite online camera even with stuck audio.
reset(); local host = makePeer(10, 1, true); local guest = makePeer(20, 2, true)
registerAll(); land(); settle(); discover(host, guest)
host.state.ccatug = now - 1; tick(0.1); settle()
objects[host.state.svtug].cargo = host.state.relic
distances[host.state.svtug .. ":svrecy-1_recycler"] = 20
tick(0.1); settle(); check(host.state.missionfail2, "CCA theft failed")
tick(121); settle(); settle()
check(count(guest, "FailMission") == 1 and last(guest, "FailMission")[3] == "misn04l1.des", "theft deadline/debrief missing")
-- Offline retains the campaign cargo job, weather wind, and save rehydration.
reset(); local solo = makePeer(10, 1, false); tick(0.1)
check(not solo.state.missionstart and count(solo, "BuildObject") == 3 and count(solo, "CameraReady") == 1,
    "offline dropship opening missing")
land()
check(solo.state.missionstart, "offline startup changed")
check(solo.weatherOptions.windPush == true and solo.weatherAutomatic, "offline weather changed")
local saved = solo.env.Save(); solo.env.Load(saved, {}, {}); tick(3)
check(solo.state.loading_done, "offline save/load failed")
-- Survey route and the authored missed-investigation failure.
reset(); host = makePeer(10, 1, true); guest = makePeer(20, 2, true)
registerAll(); land(); settle(); host.state.fetch = now - 1; tick(0.1); settle()
check(host.state.surveysent and not host.state.cheater and host.state.surv1, "timed survey route missing")
tick(61); settle(); host.audioDone = true; tick(0.1); settle()
check(host.state.reconsent and host.state.reliccam, "timed recon marker missing")
for i = 1, 4 do host.state.notfound = now - 1; tick(0.1); settle() end
host.state.notfound = now - 1; tick(0.1); settle(); settle()
check(count(guest, "FailMission") == 1 and last(guest, "FailMission")[3] == "misn04l4.des", "missed investigation debrief missing")
-- Departures, unsupported late joins and repeated same-process starts.
reset(); host = makePeer(10, 1, true); guest = makePeer(20, 2, true)
registerAll(); settle(); guest.env.DeletePlayer(10, "Host", 1); guest.hosting = true; tick(0.1)
check(not guest.coop.IsAuthority() and count(guest, "FailMission") == 1, "host migration inherited mission")
reset(); host = makePeer(10, 1, true); guest = makePeer(20, 2, true)
registerAll(); settle(); local builds = count(host, "BuildObject")
local late = makePeer(30, 3, true)
for _, p in pairs(peers) do p.env.CreatePlayer(30, "Late", 3) end
late.env.CreatePlayer(10, "Host", 1); late.env.CreatePlayer(20, "Guest", 2)
settle(); check(count(host, "BuildObject") == builds and count(host, "DisplayMessage") == 1, "late join progressed")
-- A restart reloads the world: the opening camera (still up mid-drop) does not survive it.
for _, p in pairs(peers) do p.cameraUp = false; p.env.Start(); p.state = p.env.Save() end
registerAll(); land(); settle()
check(host.state.missionstart and not host.coop.HasLateJoiners(), "restart retained old admission state")
-- A map object the engine cannot carry as a handle goes by "@label" and resolves via the
-- guest's GetHandle. The wait is relative to the guest's own clock (no leader-clock
-- comparison), a late-resolving label still lands in order, and one that never resolves
-- drops after the guest's own ttl without blocking the stream.
reset(); host = makePeer(10, 1, true); client = makePeer(20, 2, true)
registerAll()
local labelSeq = 1 -- fresh guest, nothing ticked: the stream starts at 1
local markers, clears = count(client, "SetObjectiveOn"), count(client, "ClearObjectives")
now = now + 1000 -- guest clock nowhere near any leader deadline
client.env.Receive(10, "E", labelSeq, "SetObjectiveOn", 5, "@900@late_geyser")
client.env.Receive(10, "E", labelSeq + 1, "ClearObjectives", 5)
check(count(client, "SetObjectiveOn") == markers and count(client, "ClearObjectives") == clears,
    "an unresolved label must hold the ordered stream")
now = now + 3
client.view.late_geyser = { alive = true, team = 0, odf = "eggeizr1", health = 1, maxHealth = 1 }
client.env.Receive(10, "E", labelSeq, "SetObjectiveOn", 5, "@900@late_geyser")
client.env.Receive(10, "E", labelSeq + 1, "ClearObjectives", 5)
check(count(client, "SetObjectiveOn") == markers + 1 and last(client, "SetObjectiveOn")[2] == "late_geyser" and
    count(client, "ClearObjectives") == clears + 1, "a late-resolving label marker must land, then the next event")
client.env.Receive(10, "E", labelSeq + 2, "SetObjectiveOn", 5, "@901@never_exists")
client.env.Receive(10, "E", labelSeq + 3, "ClearObjectives", 5)
now = now + 5.5
client.env.Receive(10, "E", labelSeq + 2, "SetObjectiveOn", 5, "@901@never_exists")
client.env.Receive(10, "E", labelSeq + 3, "ClearObjectives", 5)
check(count(client, "SetObjectiveOn") == markers + 1 and count(client, "ClearObjectives") == clears + 2,
    "a label that never resolves must drop after the guest's own wait without blocking")
-- A label only the leader knows (SetLabel on a spawned, replicated object) falls back to
-- the replicated handle carried in the same argument.
client.view[902] = { alive = true, team = 1, odf = "avscav", health = 1, maxHealth = 1 }
client.env.Receive(10, "E", labelSeq + 4, "SetObjectiveOn", 5, "@902@leader_only_label")
check(count(client, "SetObjectiveOn") == markers + 2 and last(client, "SetObjectiveOn")[2] == 902,
    "a leader-only label must fall back to the replicated handle")
-- Label events replicate a leader-side SetLabel; a gone flag skips cleanly; only the long
-- never-hang guard ends a wait, loudly (log + counter for the harness probe).
local baseSeq = labelSeq + 5
local labelsSet, setClears = count(client, "SetLabel"), count(client, "ClearObjectives")
client.env.Receive(10, "E", baseSeq, "Label", 15, "@907@spawned_label", "spawned_label")
client.env.Receive(10, "E", baseSeq + 1, "SetObjectiveOn", 15, "@907@spawned_label")
check(count(client, "SetLabel") == labelsSet, "a Label for a spawn that has not replicated holds the stream")
client.view[907] = { alive = true, team = 1, odf = "avscav", health = 1, maxHealth = 1 }
client.env.Receive(10, "E", baseSeq, "Label", 15, "@907@spawned_label", "spawned_label")
client.env.Receive(10, "E", baseSeq + 1, "SetObjectiveOn", 15, "@907@spawned_label")
check(count(client, "SetLabel") == labelsSet + 1 and last(client, "SetLabel")[2] == 907 and
    last(client, "SetLabel")[3] == "spawned_label", "the guest labels its replicated handle")
check(last(client, "SetObjectiveOn")[2] == 907, "the following marker resolves the real object")
local ons = count(client, "SetObjectiveOn")
client.env.Receive(10, "E", baseSeq + 2, "SetObjectiveOn", 15, "!")
client.env.Receive(10, "E", baseSeq + 3, "ClearObjectives", 15)
check(count(client, "SetObjectiveOn") == ons and count(client, "ClearObjectives") == setClears + 1,
    "a marker the leader reports gone is skipped without holding the stream")
local unresolvedBefore = client.env.Save().coopUnresolved or 0
client.env.Receive(10, "E", baseSeq + 4, "SetObjectiveOn", 15, "@908@never_label")
client.env.Receive(10, "E", baseSeq + 5, "ClearObjectives", 15)
now = now + 14
client.env.Receive(10, "E", baseSeq + 4, "SetObjectiveOn", 15, "@908@never_label")
check(count(client, "ClearObjectives") == setClears + 1, "a marker waits through the old 5 s window")
now = now + 2
client.env.Receive(10, "E", baseSeq + 4, "SetObjectiveOn", 15, "@908@never_label")
client.env.Receive(10, "E", baseSeq + 5, "ClearObjectives", 15)
check(count(client, "ClearObjectives") == setClears + 2 and count(client, "SetObjectiveOn") == ons,
    "the never-hang guard drops only the stale marker")
check((client.env.Save().coopUnresolved or 0) == unresolvedBefore + 1, "the timeout is counted for the probe")
local loud = false
for _, line in ipairs(client.printed) do loud = loud or line:find("%[coop%] unresolved never_label") ~= nil end
check(loud, "the timeout logs a loud [coop] unresolved line")

-- Camera snapshots are label-aware and WAIT for the real object; there is no fallback aim.
local camSerial = 5000
local function camFrame(generation, target)
    client.env.Receive(10, "C", camSerial, generation, "P", "camera_path", 175, 850, target)
    camSerial = camSerial + 1
    client.env.Update()
end
local function endFilm()
    client.env.Receive(10, "C", camSerial, 1, "", 0, 0); camSerial = camSerial + 1; client.env.Update()
end
local casts = count(client, "CameraPath")
camFrame(1, "@903@late_cam_target")
check(count(client, "CameraPath") == casts, "an unresolved camera target waits for the replica")
now = now + 10; camFrame(1, "@903@late_cam_target")
check(count(client, "CameraPath") == casts, "the camera keeps waiting for the real object, however long")
client.view.late_cam_target = { alive = true, team = 0, odf = "eggeizr1", health = 1, maxHealth = 1 }
camFrame(1, "@903@late_cam_target")
check(count(client, "CameraPath") == casts + 1 and last(client, "CameraPath")[5] == "late_cam_target",
    "a late-resolving label target is the one the film aims at")
endFilm()
-- A spawned object the leader labelled: its label is replicated by a Label event, and the
-- camera resolves through the replicated handle while the label is not yet known.
casts = count(client, "CameraPath")
camFrame(2, "@905@leader_spawn_label")
check(count(client, "CameraPath") == casts, "a spawned target that has not replicated yet holds the film")
client.view[905] = { alive = true, team = 1, odf = "avscav", health = 1, maxHealth = 1 }
camFrame(2, "@905@leader_spawn_label")
check(count(client, "CameraPath") == casts + 1 and last(client, "CameraPath")[5] == 905,
    "the film aims at the real replicated spawn, not a stand-in")
endFilm()
-- The leader reports the target gone: play with what remains valid, without waiting.
casts = count(client, "CameraPath")
camFrame(3, "!")
check(count(client, "CameraPath") == casts + 1 and last(client, "CameraPath")[5] == nil,
    "a target the leader reports gone must not hold the film")
endFilm()
-- Never-hang guard: logged loudly, counted for the harness, then the film plays.
casts = count(client, "CameraPath")
local unresolved = client.env.Save().coopUnresolved or 0
camFrame(4, "@906@never_exists_cam")
check(count(client, "CameraPath") == casts, "an unresolvable target waits")
now = now + 14; camFrame(4, "@906@never_exists_cam")
check(count(client, "CameraPath") == casts, "still waiting inside the safety window")
now = now + 2; camFrame(4, "@906@never_exists_cam")
check(count(client, "CameraPath") == casts + 1, "the never-hang guard lets the film play")
check((client.env.Save().coopUnresolved or 0) == unresolved + 1, "the timeout is counted for the probe")
local logged = false
for _, line in ipairs(client.printed) do logged = logged or line:find("%[coop%] unresolved") ~= nil end
check(logged, "the timeout logs a loud [coop] unresolved line")

-- The dropship opening in co-op: the leader owns the ships and the AI cargo; every peer holds only its
-- own craft; the plan is numbers on the ordered stream; nobody's skip moves the shared timeline.
local function pinned(peer, h)
    local n = 0
    for _, c in ipairs(peer.calls) do if c[1] == "SetTransform" and c[2] == h then n = n + 1 end end
    return n
end
local function built(peer, odf)
    local n = 0
    for _, c in ipairs(peer.calls) do if c[1] == "BuildObject" and c[3] == odf then n = n + 1 end end
    return n
end
reset(); host = makePeer(10, 1, true)
local guests = { makePeer(20, 2, true), makePeer(30, 3, true) }
registerAll()
for i = 1, 20 do tick(0.25) end -- 5 s: both ships descending
check(built(host, "avdropa") == 2 and built(host, "apcamr") == 1 and host.state.cr04dropHold, "leader did not start the drop")
for _, g in ipairs(guests) do
    local d = g.state.dropin
    check(d and d.go and d.n == 2 and d.crew[g.team] and d.crew[g.team].ship == 2, "guest missing the drop plan")
    check(gameplayCount(g, "BuildObject") == 0 and pinned(g, g.player) > 0, "guest does not hold its own craft")
    check(count(g, "CameraObject") > 0, "guest does not see the shared dropship camera")
end
local crew = host.state.dropin.crew
check(crew[1] and crew[2] and crew[3] and crew[1].lat ~= crew[2].lat, "humans share a hold slot")
check(pinned(host, "avrecy-1_recycler") > 0 and pinned(host, "avmuf0_factory") > 0 and
    pinned(host, "avfigh0_wingman") > 0 and pinned(host, host.player) > 0, "leader does not hold its cargo")
-- Skips: the guest drops its own view, the leader's CameraCancelled stays false: no time moves.
local t0 = host.state.dropin.t0
guests[1].skip = true; host.skip = true
for i = 1, 4 do tick(0.25) end
check(host.state.dropin.t0 == t0 and not host.state.dropin.released and guests[1].state.dropin.t0 ~= nil,
    "a skip changed the shared drop")
local held = pinned(guests[1], guests[1].player)
tick(0.25)
check(pinned(guests[1], guests[1].player) > held, "a guest's skip released its craft early")
-- 6 s in: still held, and the stock opening still waits.
check(not host.state.missionstart and not host.state.dropin.released, "the drop released early")
for i = 1, 70 do tick(0.25) end -- 23.5 s: past 2.5 + 16 + 2.6
check(host.state.dropin.released and host.state.missionstart, "the stock opening did not follow the drop")
check(built(host, "avdropo") == 2, "ships did not land as new objects")
for _, g in ipairs(guests) do
    check(g.state.dropin.released and not g.cameraUp, "guest still held or filming after release")
    held = pinned(g, g.player)
end
tick(1)
for _, g in ipairs(guests) do check(pinned(g, g.player) == held, "guest still pins its craft after release") end
for i = 1, 120 do tick(0.5) end -- the AI cargo hands back, the ships close and climb out
-- each ship folds its ramps on the ground and climbs out as a new hull (guests lift their own copy)
check(host.state.dropin.phase == "done" and built(host, "avdropx") == 2 and built(host, "avdropt") == 2, "ships did not close and leave")
for h, o in pairs(objects) do
    if o.alive and (o.odf == "avdropa" or o.odf == "avdropo" or o.odf == "avdropx" or o.odf == "avdropt" or o.odf == "apcamr" and tostring(h):find("built")) then
        check(false, "drop object left behind: " .. tostring(h) .. " " .. o.odf)
    end
end
-- A save/load mid-drop resolves to the end state: ships gone, cargo set down, nothing stranded.
reset(); host = makePeer(10, 1, true); guest = makePeer(20, 2, true)
registerAll()
for i = 1, 40 do tick(0.25) end -- 10 s: still descending
check(not host.state.dropin.released, "save point is not mid-drop")
-- A load drops every camera (Docs/BDMISN01_COOP.md "Cinematics"): nothing may pop one afterwards.
for _, p in pairs(peers) do p.cameraUp = false; local saved = p.env.Save(); p.env.Load(saved, {}, {}) end
local guestPins = pinned(guest, guest.player)
for i = 1, 20 do tick(0.25) end
check(host.state.dropin.phase == "done" and guest.state.dropin.phase == "done", "load left the drop running")
check(pinned(guest, guest.player) == guestPins + 1, "the guest's craft was not set down once after load")
check(host.state.missionstart and not host.state.cr04dropHold, "load blocked the stock opening")
for h, o in pairs(objects) do
    check(not (o.alive and (o.odf == "avdropa" or o.odf == "avdropo")), "a ship survived the load: " .. tostring(h))
end
-- Offline save/load mid-drop.
reset(); solo = makePeer(10, 1, false)
for i = 1, 40 do tick(0.25) end
solo.cameraUp = false; saved = solo.env.Save(); solo.env.Load(saved, {}, {})
local soloPins = pinned(solo, solo.player)
for i = 1, 20 do tick(0.25) end
check(solo.state.dropin.phase == "done" and solo.state.missionstart and not solo.cameraUp,
    "offline load mid-drop")
check(pinned(solo, solo.player) == soloPins + 1, "the offline player was not set down once after load")
-- No module: the stock start, offline and in co-op (a guest without it still acknowledges the plan).
reset(); solo = makePeer(10, 1, false, { noDropIn = true }); tick(0.1)
check(solo.state.missionstart and count(solo, "BuildObject") > 0 and built(solo, "avdropa") == 0,
    "missing CRDropIn did not fall back to the stock start")
local said = false
for _, line in ipairs(solo.printed) do said = said or line:find("CRDropIn unavailable") ~= nil end
check(said, "the fallback is not logged")
reset(); host = makePeer(10, 1, true); guest = makePeer(20, 2, true, { noDropIn = true })
registerAll(); land(); settle()
check(host.state.missionstart and count(guest, "Play") == 1, "a guest without CRDropIn stalled the stream")
print("misn04 co-op: " .. checks .. " complete-script Lua 5.1 checks passed")
