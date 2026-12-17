-- Shared single-player/co-op helpers for Campaign Reimagined Lua missions.
--
-- Campaign contract:
--   * 1-4 human players use teams 1-4.
--   * team 1 is always the campaign leader and intended network host.
--   * campaign enemies must use team 5 or higher.
--   * a migrated network host must NOT automatically inherit campaign authority.
--
-- Multiplayer behavior follows Docs/BZR_LUA_AGENT_REFERENCE.md and the
-- project-observed notes in Text/ScriptingGuide.txt. Keep network messages
-- compact: stock Lua Send() only uses the first character of the type string
-- and has a small payload budget.
local CRCoop = {}
local comms, respawn
-- Big on-screen notices (CRCoopBanner, owned by PersistentConfig's HUD).
local noticeHandler = nil
function CRCoop.SetNoticeHandler(fn) noticeHandler = type(fn) == "function" and fn or nil end
-- The guest's F4-F7 order hint line (text, or nil to clear); drawn by the HUD.
local hintHandler = nil
function CRCoop.SetHintHandler(fn) hintHandler = type(fn) == "function" and fn or nil end
local function Notice(title, sub, kind, seconds)
    if noticeHandler then pcall(noticeHandler, title, sub, kind, seconds) end
end

local teamSkins = require("CRTeamSkins")
-- OpenShim MRU class co-op opt-in and deploy relay (message "M").
local mru = require("CRCoopMru").Create({
    exu = function() return package.loaded.exu end,
    network = function() return type(IsNetGame) == "function" and IsNetGame() end,
    time = function() return type(GetTime) == "function" and GetTime() or 0 end,
    send = function(...) if type(Send) == "function" then return Send(...) end end,
})

-- Lives per player online, counted by CRCoopRespawn. When any player runs out
-- the mission fails for everyone (options.onOutOfLives on the host). Native
-- lives stay high: at zero MultST drops the player out of the match, and a
-- dropped player cannot rejoin it.
-- The number is the host's lobby "Player Lives"; the host's sync reply tells the
-- guests. "Inf" (OpenShim) reaches the mission as 99 native lives: unlimited.
CRCoop.COOP_LIVES = 5 -- only when the lobby number cannot be read
local NATIVE_LIVES = 999
local LOBBY_INFINITE_LIVES = 99

local PROTOCOL_VERSION = 1
local HANDLE_MESSAGE = "H"
local SYNC_REQUEST_MESSAGE = "Q"
local SYNC_ACK_MESSAGE = "K"
local PHASE_MESSAGE = "P"
local OUT_OF_LIVES_MESSAGE = "L"

local DEFAULT_LEADER_TEAM = 1
local DEFAULT_HUMAN_TEAM_MIN = 1
local DEFAULT_HUMAN_TEAM_MAX = 4

local players = {}
local localPlayerId = nil
local getLocalPlayerId = nil
local leaderTeam = DEFAULT_LEADER_TEAM
local humanTeamMin = DEFAULT_HUMAN_TEAM_MIN
local humanTeamMax = DEFAULT_HUMAN_TEAM_MAX
local handleBroadcastInterval = 0.5
local handshakeRetryInterval = 1.0
local phaseBroadcastInterval = 1.0
local nextHandleBroadcast = 0.0
local nextHandshakeRequest = 0.0
local nextPhaseBroadcast = 0.0
local syncAcknowledged = false
local missionStarted = false
local leaderDeparted = false
local missionPhase = 0
local initialized = false
local scoreboardDefaultApplied, killNoticeDefaultApplied, laserSightApplied = false, false, false
local rallyPointsApplied = false
local convergenceOptInApplied = false
local aiStrandedCreditApplied = false
local techBuildingNetApplied = false
local coopProductionSharingApplied = nil  -- last state OpenShim accepted
local nextCoopProductionSharingAttempt = 0.0
local COOP_PRODUCTION_SHARING_RETRY_INTERVAL = 1.0
local onOutOfLives = nil
local lobbyLives = nil            -- the host's lobby number for every player, 0: unlimited
local outOfLivesLocal = false     -- this player has no lives left
local outOfLivesHandled = false   -- host: the mission failure was requested
local nextOutOfLivesSend = 0.0
-- LockAllies sets a per-client engine gate. Stock Redux clears it after Start();
-- OpenShim 1.0.0.81+ keeps it ([Network] AllyLockSurvivesStart). The periodic
-- re-assert below is then redundant but still needed on stock Redux or older shims.
local ALLY_LOCK_INTERVAL = 5.0
local nextAllyLock = 0.0

local function IsNetworkGame()
    return type(IsNetGame) == "function" and IsNetGame()
end

local function IsUsableHandle(h)
    return h ~= nil and (type(IsValid) ~= "function" or IsValid(h))
end

local function IsHumanTeam(team)
    return type(team) == "number" and team >= humanTeamMin and team <= humanTeamMax
end

local function RegisterPlayer(id, name, team)
    if id == nil then
        return nil
    end

    local player = players[id]
    if player == nil then
        player = {
            id = id,
            ready = false,
            lateJoin = missionStarted and true or false,
        }
        players[id] = player
    end

    if name ~= nil then
        player.name = name
    end
    if team ~= nil then
        player.team = team
    end
    return player
end

local function ResolveLocalPlayerId()
    if localPlayerId ~= nil then
        return localPlayerId
    end

    if type(getLocalPlayerId) == "function" then
        local ok, value = pcall(getLocalPlayerId)
        if ok and value ~= nil then
            localPlayerId = value
        end
    end

    return localPlayerId
end

local function RefreshLocalHandle()
    if type(GetPlayerHandle) ~= "function" then
        return nil
    end

    local h = GetPlayerHandle()
    local id = ResolveLocalPlayerId()
    if id ~= nil then
        local player = RegisterPlayer(id)
        player.handle = h
        if player.team == nil and IsUsableHandle(h) and type(GetTeamNum) == "function" then
            player.team = GetTeamNum(h)
        end
    end

    return h
end

local function GetLocalPlayerRecord()
    local id = ResolveLocalPlayerId()
    if id == nil then
        return nil
    end
    return players[id]
end

local function FindLeaderId()
    for id, player in pairs(players) do
        if player.team == leaderTeam then
            return id
        end
    end
    return nil
end

local diagnostics = require("CRCoopDiagnostics").Create({
    time = function() return type(GetTime) == "function" and GetTime() or 0 end,
    players = function() return players end, localId = ResolveLocalPlayerId,
    valid = IsUsableHandle, humanTeam = IsHumanTeam, protocol = PROTOCOL_VERSION,
    phase = function() return missionPhase end,
    ready = function() return CRCoop.IsSessionReady() end,
    leaderTeam = function() return leaderTeam end,
    leaderDeparted = function() return leaderDeparted end,
    delivery = function() return comms and comms.GetNetworkDiagnostics() or { peers = {} } end,
})
local function SendControl(to, kind, ...)
    if type(Send) ~= "function" then return end
    diagnostics.Sent(to)
    return Send(to, kind, ...)
end
function CRCoop.GetNetworkDiagnostics() return diagnostics.Snapshot() end

function CRCoop.Initialize(options)
    initialized = false
    diagnostics.Reset()
    teamSkins.Reset()
    scoreboardDefaultApplied, killNoticeDefaultApplied, laserSightApplied = false, false, false
    rallyPointsApplied = false
    convergenceOptInApplied = false
    aiStrandedCreditApplied = false
    techBuildingNetApplied = false
    coopProductionSharingApplied = nil
    nextCoopProductionSharingAttempt = 0.0
    options = options or {}

    if type(options.getLocalPlayerId) == "function" then
        getLocalPlayerId = options.getLocalPlayerId
        localPlayerId = nil
    end

    if type(options.leaderTeam) == "number" then
        leaderTeam = options.leaderTeam
    end
    if type(options.humanTeamMin) == "number" then
        humanTeamMin = options.humanTeamMin
    end
    if type(options.humanTeamMax) == "number" then
        humanTeamMax = options.humanTeamMax
    end

    if type(options.handleBroadcastInterval) == "number" and options.handleBroadcastInterval > 0 then
        handleBroadcastInterval = options.handleBroadcastInterval
    end
    if type(options.handshakeRetryInterval) == "number" and options.handshakeRetryInterval > 0 then
        handshakeRetryInterval = options.handshakeRetryInterval
    end
    if type(options.phaseBroadcastInterval) == "number" and options.phaseBroadcastInterval > 0 then
        phaseBroadcastInterval = options.phaseBroadcastInterval
    end

    onOutOfLives = type(options.onOutOfLives) == "function" and options.onOutOfLives or nil
    outOfLivesLocal, outOfLivesHandled, nextOutOfLivesSend = false, false, 0.0
    nextAllyLock = 0.0

    -- Start may re-enter in the same process. Preserve native player callbacks
    -- that preceded Start, but never carry the prior mission admission state.
    missionStarted = false
    for _, player in pairs(players) do
        player.ready, player.lateJoin = false, false
        player.handle = nil
    end
    nextHandleBroadcast = 0.0
    nextHandshakeRequest = 0.0
    nextPhaseBroadcast = 0.0
    syncAcknowledged = false
    leaderDeparted = false
    missionPhase = 0
    mru.Reset()  -- OpenShim clears its MRU opt-in on every mission reset too
    -- The co-op BZNs carry four MultST team-start buoys (coop_spawn1-4).
    -- MultST consumes them in a network game; solo play would keep them as
    -- stray team 1-4 objects, so remove them.
    if not IsNetworkGame() and type(GetHandle) == "function" and type(RemoveObject) == "function" then
        for i = 1, 4 do
            local buoy = GetHandle("coop_spawn" .. i)
            if IsUsableHandle(buoy) then RemoveObject(buoy) end
        end
    end
    RefreshLocalHandle()
    if not comms then
        comms = require("CRCoopComms").Create({
            time = function() return type(GetTime) == "function" and GetTime() or 0 end,
            players = function() return players end,
            humanTeam = IsHumanTeam,
            localId = ResolveLocalPlayerId,
            localHandle = function() return type(GetPlayerHandle) == "function" and GetPlayerHandle() end,
            valid = IsUsableHandle,
            person = function(h) return type(IsPerson) == "function" and IsPerson(h) and
                (type(IsAlive) ~= "function" or IsAlive(h)) end,
            position = function(h) return GetPosition(h) end,
            target = function(h) SetUserTarget(h) end,
            -- Current user target handle (shared-target broadcast, #18).
            userTarget = function() return GetUserTarget() end,
            network = IsNetworkGame,
            ready = function() return CRCoop.IsSessionReady() end,
            authority = function() return CRCoop.IsAuthority() end,
            leaderTeam = function() return leaderTeam end,
            send = function(...) if type(Send) == "function" then return Send(...) end end,
            message = function(text) if type(DisplayMessage) == "function" then DisplayMessage(text) end end,
            -- Status, dispatch, recall and hand-off. Each runs only on the
            -- machine that owns the object it changes.
            health = function(h) return GetHealth(h) end,
            ammo = function(h) return GetAmmo(h) end,
            isLocal = function(h) return not IsNetworkGame() or IsLocal(h) == true end,
            team = function(h) return GetTeamNum(h) end,
            isCraft = function(h) return IsCraft(h) == true end,
            classLabel = function(h) return GetClassLabel(h) end,
            odf = function(h) return (tostring(GetOdf(h) or ""):gsub("%.[Oo][Dd][Ff]$", "")) end,
            transform = function(h) return GetTransform(h) end,
            spawn = function(odf, team, xf)
                local x = package.loaded.exu
                if x and type(x.BuildSyncObject) == "function" then return x.BuildSyncObject(odf, team, xf) end
                -- Without EXU only the host's BuildObject replicates.
                if IsHosting() then return BuildObject(odf, team, xf) end
            end,
            -- Real handoff: SetLocal plus a fresh AI on this machine (EXU
            -- AdoptObject). nil/false on older EXU falls back to a rebuild.
            adopt = function(h, team)
                local x = package.loaded.exu
                if not (x and type(x.AdoptObject) == "function") then return false end
                local ok, why = x.AdoptObject(h, team)
                if not ok and type(DisplayMessage) == "function" and why then
                    DisplayMessage("[CO-OP] Hand-off fell back to a rebuild: " .. tostring(why))
                end
                return ok == true
            end,
            setHealth = function(h, f) SetCurHealth(h, GetMaxHealth(h) * f) end,
            setAmmo = function(h, f) SetCurAmmo(h, GetMaxAmmo(h) * f) end,
            remove = function(h) RemoveObject(h) end,
            -- Stock "Pick Me Up" (RescueTask): drives to the pilot and bails its
            -- own AI pilot out within 30 m; boarding is the stock hop-in handoff.
            rescue = function(craft, pilot) SetCommand(craft, AiCommand["RESCUE"], 1, pilot) end,
            recall = function(pos, ordinal)
                local h = GetPlayerHandle()
                if not IsUsableHandle(h) then return end
                local angle = ordinal * 2.4
                local x, z = pos.x + math.cos(angle) * 25, pos.z + math.sin(angle) * 25
                -- Engine vectors are userdata: build the final one, never assign .y.
                local ground = GetTerrainHeightAndNormal(SetVector(x, pos.y, z))
                SetPosition(h, SetVector(x, type(ground) == "number" and ground + 2 or pos.y, z))
                if type(SetVelocity) == "function" then SetVelocity(h, SetVector(0, 0, 0)) end
            end,
            -- Objective markers are local-only; each peer labels its own view.
            objective = function(h, label, plain, switchOn)
                if label then
                    SetObjectiveName(h, label)
                    if switchOn then SetObjectiveOn(h) end
                else SetObjectiveOff(h); SetObjectiveName(h, plain) end
            end,
            -- nil (unknown) without EXU, so markers are never re-applied blind.
            objectiveOn = function(h)
                local x = package.loaded.exu
                if x and type(x.IsObjectiveOn) == "function" then return x.IsObjectiveOn(h) end
            end,
            -- Local-only marker objects for teammates (the crping ODF, as
            -- CRCoopPingHud spawns for terrain pings): an async object is
            -- never synced, so its objective flag cannot be overwritten
            -- from the craft owner's peer. Comms follows the craft with
            -- markerMove. Nil without EXU; comms then falls back to
            -- marking the craft itself.
            markerSpawn = function(pos)
                local x = package.loaded.exu
                if not (x and type(x.BuildAsyncObject) == "function") then return nil end
                local h = x.BuildAsyncObject("crping", 0, SetVector(pos.x, pos.y, pos.z))
                if type(IsValid) == "function" and IsValid(h) then return h end
            end,
            markerMove = function(h, pos) SetPosition(h, SetVector(pos.x, pos.y, pos.z)) end,
            markerRemove = function(h) RemoveObject(h) end,
            -- Shared-target highlight switch (#18): marker on/off only,
            -- never a rename (comms decides ownership before calling).
            targetMark = function(h, on)
                if on then SetObjectiveOn(h) else SetObjectiveOff(h) end
            end,
            -- Guest orders on host units (run on the host, the owner).
            -- Priority 0 keeps the unit commandable by the host.
            command = function(h, name, who, where, param)
                SetCommand(h, AiCommand[name], 0, who, where, nil, param)
            end,
            nearestEnemy = function(h) return GetNearestEnemy(h) end,
            sound = function(name) if type(StartSound) == "function" then StartSound(name, nil, 80, false, 100) end end,
            notice = function(...) Notice(...) end,
            hint = function(text) if hintHandler then pcall(hintHandler, text) end end,
            objectiveName = function(h) return GetObjectiveName(h) end,
            resources = function(team)
                return { scrap = GetScrap(team), maxScrap = GetMaxScrap(team),
                    pilots = GetPilot(team), maxPilots = GetMaxPilot(team) }
            end,
        })
    end
    comms.Reset(IsNetworkGame())
    if not respawn then
        respawn = require("CRCoopRespawn").Create({
            time = function() return type(GetTime) == "function" and GetTime() or 0 end,
            network = IsNetworkGame,
            players = function() return players end,
            humanTeam = IsHumanTeam,
            localId = ResolveLocalPlayerId,
            localHandle = function() return type(GetPlayerHandle) == "function" and GetPlayerHandle() end,
            valid = IsUsableHandle,
            alive = function(h) return type(IsAlive) ~= "function" or IsAlive(h) end,
            team = function(h) return GetTeamNum(h) end,
            position = function(h)
                -- GetPosition(string) reads a path, not an object label. A
                -- missing path silently returns the origin in Redux.
                if type(h) == "string" and type(GetHandle) == "function" then
                    local object = GetHandle(h)
                    if IsUsableHandle(object) then h = object end
                end
                return GetPosition(h)
            end,
            allCraft = function() return AllCraft() end,
            phase = function() return missionPhase end,
            near = function(pos, a, b) return GetPositionNear(pos, a, b) end,
            ground = function(pos) return (GetTerrainHeightAndNormal(pos)) end,
            move = function(h, pos)
                SetPosition(h, pos)
                if type(SetVelocity) == "function" then SetVelocity(h, SetVector(0, 0, 0)) end
            end,
            lives = CRCoop.GetLivesPerPlayer,
            nativeLives = function() local x = package.loaded.exu; return x and x.GetLives and x.GetLives() or nil end,
            outOfLives = function() CRCoop.ReportOutOfLives() end,
            notice = function(...) Notice(...) end,
            message = function(text) if type(DisplayMessage) == "function" then DisplayMessage(text) end end,
        })
    end
    respawn.Reset()
    respawn.SetRallyPoints(options.rallyPoints)
    local x = package.loaded.exu
    -- A restart can still hold the high count set below: keep the earlier choice.
    local nativeLives = IsNetworkGame() and x and x.GetLives and x.GetLives() or nil
    if not nativeLives or nativeLives < 1 then
        lobbyLives = nil
    elseif nativeLives == LOBBY_INFINITE_LIVES then
        lobbyLives = 0
    elseif nativeLives < LOBBY_INFINITE_LIVES then
        lobbyLives = nativeLives
    end
    if IsNetworkGame() and x and x.SetLives then x.SetLives(NATIVE_LIVES) end
    initialized = true
end

local function HandleOutOfLives(name)
    if outOfLivesHandled or not CRCoop.IsCampaignLeader() then return end
    outOfLivesHandled = true
    if type(DisplayMessage) == "function" then
        DisplayMessage("[CO-OP] " .. tostring(name or "A player") .. " is out of lives. Mission failed.")
    end
    if onOutOfLives then onOutOfLives(name) end
end

-- This player died with no lives left. The host fails the mission; a guest
-- keeps telling the host (Send is not reliable) until the mission ends.
function CRCoop.ReportOutOfLives()
    if outOfLivesLocal then return end
    outOfLivesLocal = true
    Notice("OUT OF LIVES", "Mission failed.", "danger", 6)
    local me = GetLocalPlayerRecord()
    local name = me and me.name or nil
    if CRCoop.IsCampaignLeader() then
        HandleOutOfLives(name)
    elseif type(DisplayMessage) == "function" then
        DisplayMessage("[CO-OP] You are out of lives. Mission failed.")
    end
end

function CRCoop.IsOutOfLives() return outOfLivesLocal end
-- Lives each player starts with, nil: unlimited.
function CRCoop.GetLivesPerPlayer()
    local lives = lobbyLives or CRCoop.COOP_LIVES
    return lives > 0 and lives or nil
end

function CRCoop.GetComms() return comms end
function CRCoop.GetRespawn() return respawn end

function CRCoop.IsNetworkGame()
    return IsNetworkGame()
end

function CRCoop.IsHumanTeam(team)
    return IsHumanTeam(team)
end

function CRCoop.GetLeaderTeam()
    return leaderTeam
end

function CRCoop.GetHumanTeamRange()
    return humanTeamMin, humanTeamMax
end

function CRCoop.GetLocalPlayerId()
    return ResolveLocalPlayerId()
end

function CRCoop.GetLocalTeam()
    local player = GetLocalPlayerRecord()
    if player and player.team ~= nil then
        return player.team
    end

    local h = RefreshLocalHandle()
    if IsUsableHandle(h) and type(GetTeamNum) == "function" then
        return GetTeamNum(h)
    end
    return nil
end

function CRCoop.IsCampaignLeader()
    if not IsNetworkGame() then
        return true
    end

    -- Deliberately require both the campaign leader slot and current network
    -- hosting. If Redux migrates the network host after Player 1 leaves, the
    -- promoted peer must not silently inherit campaign simulation authority.
    if CRCoop.GetLocalTeam() ~= leaderTeam then
        return false
    end
    return type(IsHosting) == "function" and IsHosting()
end

function CRCoop.IsAuthority()
    return CRCoop.IsCampaignLeader()
end

function CRCoop.HasLeader()
    if not IsNetworkGame() then
        return true
    end

    if FindLeaderId() ~= nil then
        return true
    end

    return CRCoop.GetLocalTeam() == leaderTeam
end

function CRCoop.HasLeaderDeparted()
    return leaderDeparted
end

function CRCoop.GetMissionPhase()
    return missionPhase
end

function CRCoop.SetMissionPhase(phase)
    if type(phase) ~= "number" then
        return false
    end

    phase = math.floor(phase)
    if phase < missionPhase then
        return false
    end
    if IsNetworkGame() and not CRCoop.IsCampaignLeader() then
        return false
    end

    local changed = phase > missionPhase
    missionPhase = phase

    if changed and IsNetworkGame() and type(Send) == "function" then
        Send(0, PHASE_MESSAGE, missionPhase)
        nextPhaseBroadcast = (type(GetTime) == "function" and GetTime() or 0.0) + phaseBroadcastInterval
    end

    return changed
end

function CRCoop.MarkMissionStarted()
    missionStarted = true
    for _, player in pairs(players) do
        player.lateJoin = false
    end
end

function CRCoop.HasLateJoiners()
    for _, player in pairs(players) do
        if player.lateJoin then
            return true
        end
    end
    return false
end

function CRCoop.CreatePlayer(id, name, team)
    RegisterPlayer(id, name, team)
    RefreshLocalHandle()
end

function CRCoop.AddPlayer(id, name, team)
    RegisterPlayer(id, name, team)
    RefreshLocalHandle()
    mru.PlayerJoined()
    -- A joining peer starts with fresh AI stall clocks; re-opt every machine.
    aiStrandedCreditApplied = false
    techBuildingNetApplied = false
end

function CRCoop.DeletePlayer(id)
    if id == nil then
        return
    end

    local player = players[id]
    if player and player.team == leaderTeam then
        leaderDeparted = true
    end
    players[id] = nil
    diagnostics.Forget(id)
end

function CRCoop.ApplyCoopAlliances(enemyTeam)
    if type(Ally) ~= "function" then
        return false
    end

    -- Apply both directions because team-alliance state can become asymmetric.
    for a = humanTeamMin, humanTeamMax do
        for b = humanTeamMin, humanTeamMax do
            if a ~= b then
                pcall(Ally, a, b)
            end
        end
    end

    if type(enemyTeam) == "number" and type(UnAlly) == "function" then
        for team = humanTeamMin, humanTeamMax do
            pcall(UnAlly, team, enemyTeam)
            pcall(UnAlly, enemyTeam, team)
        end
    end

    return true
end

function CRCoop.Update()
    if not initialized then return end
    local localHandle = RefreshLocalHandle()
    -- Set local presentation defaults once after native mission setup. M must
    -- remain free to reveal/hide the scoreboard for the rest of the session.
    -- Retry if EXU is loaded after Initialize, without changing solo behavior.
    if IsNetworkGame() and IsUsableHandle(localHandle) then
        local x = package.loaded.exu
        if x then
            if not scoreboardDefaultApplied and type(x.SetShowScoreboard) == "function" then
                local ok = pcall(x.SetShowScoreboard, false)
                scoreboardDefaultApplied = ok
            end
            if not killNoticeDefaultApplied and type(x.SetShowKillMessages) == "function" then
                local ok, applied = pcall(x.SetShowKillMessages, false)
                killNoticeDefaultApplied = ok and applied == true
            end
            -- OpenShim keeps the laser sight off in network games unless a
            -- script opts in; the mode resets when the mission ends.
            if not laserSightApplied and type(x.SetLaserSightMode) == "function" then
                laserSightApplied = pcall(x.SetLaserSightMode, 1)
            end
            -- Producer rally points are single-player only unless the mission
            -- opts in; OpenShim clears the opt-in on every mission reset and only
            -- acts on this machine's own factories (in practice, the host's).
            if not rallyPointsApplied and type(x.AllowRallyPoints) == "function" then
                rallyPointsApplied = pcall(x.AllowRallyPoints, true)
            end
            -- OpenShim keeps weapon convergence and the smart reticle range
            -- single-player only; in a network game this call opts the mission
            -- in (each player's ini still decides) until the mission ends.
            -- EXU ran convergence online the same way before CR #553.
            if not convergenceOptInApplied and type(x.SetShotConvergence) == "function" then
                convergenceOptInApplied = pcall(x.SetShotConvergence, true)
            end
            -- Shared production (scrap/pilots pooled from team 1, guests may
            -- select the host's producers) follows the host's GUEST PRODUCTION
            -- row, off by default; guests learn it from the host's HOSTINFO.
            -- Retried after a refusal (hooks or identities not ready yet).
            local wantSharing = comms ~= nil and comms.GuestProductionOn() == true
            if coopProductionSharingApplied ~= wantSharing and type(x.AllowCoopProductionSharing) == "function" then
                local now = type(GetTime) == "function" and GetTime() or 0.0
                if now >= nextCoopProductionSharingAttempt then
                    local ok, accepted = pcall(x.AllowCoopProductionSharing, wantSharing)
                    if ok and accepted == true then coopProductionSharingApplied = wantSharing end
                    nextCoopProductionSharingAttempt = now + COOP_PRODUCTION_SHARING_RETRY_INTERVAL
                end
            end
            -- OpenShim's AI build-stall fix (stranded credit) is single-player
            -- only unless every machine opts in; cleared on mission reset and
            -- re-sent after a player joins so all peers share one rule.
            if not aiStrandedCreditApplied and type(x.AllowAiStrandedCredit) == "function" then
                -- One try per start/load/join: false means an older OpenShim, and
                -- retrying every frame would not change that.
                pcall(x.AllowAiStrandedCredit, true)
                aiStrandedCreditApplied = true
            end
            -- Tech buildings (HQ, Cafeteria, Launch Pad) gate and upgrade in
            -- multiplayer only when the mission opts in; same one-try rule.
            if not techBuildingNetApplied and type(x.SetTechBuildingNetworkEnabled) == "function" then
                pcall(x.SetTechBuildingNetworkEnabled, true)
                techBuildingNetApplied = true
            end
        end
    end
    if comms then comms.Update() end
    if respawn then respawn.Update() end
    mru.Update()
    teamSkins.Update(CRCoop)  -- co-op only: own paint, host ship camo, guest team tints
    if outOfLivesLocal and not CRCoop.IsCampaignLeader() and IsNetworkGame() and type(Send) == "function" then
        local t = type(GetTime) == "function" and GetTime() or 0.0
        if t >= nextOutOfLivesSend then
            nextOutOfLivesSend = t + 1.0
            SendControl(0, OUT_OF_LIVES_MESSAGE)
        end
    end

    if not IsNetworkGame() or not IsUsableHandle(localHandle) then
        return
    end

    local now = type(GetTime) == "function" and GetTime() or 0.0

    -- Co-op alliances are fixed: lock them so the stock Y/U ally prompt never
    -- opens. Re-asserted periodically in case the engine resets the gate.
    if now >= nextAllyLock and type(LockAllies) == "function" then
        nextAllyLock = now + ALLY_LOCK_INTERVAL
        pcall(LockAllies, true)
    end

    if now >= nextHandleBroadcast then
        nextHandleBroadcast = now + handleBroadcastInterval
        if type(Send) == "function" then
            -- Append diagnostics to the existing heartbeat, no new packet.
            -- Older clients consume its first handle argument as before.
            -- The last one is the player's own ship paint, nil when stock.
            local paintedCraft, paint = teamSkins.LocalPaint()
            if paintedCraft ~= localHandle then paint = nil end
            SendControl(0, HANDLE_MESSAGE, localHandle, PROTOCOL_VERSION,
                CRCoop.IsCampaignLeader() or syncAcknowledged, missionPhase, paint)
        end
    end

    if CRCoop.IsCampaignLeader() and missionPhase > 0 and now >= nextPhaseBroadcast then
        nextPhaseBroadcast = now + phaseBroadcastInterval
        if type(Send) == "function" then
            -- Phase messages are intentionally periodic. Script-level Send()
            -- must not be treated as reliable across lifecycle transitions.
            SendControl(0, PHASE_MESSAGE, missionPhase)
        end
    elseif not CRCoop.IsCampaignLeader() and not syncAcknowledged and now >= nextHandshakeRequest then
        nextHandshakeRequest = now + handshakeRetryInterval
        if type(Send) == "function" then
            -- Broadcast the request because a joining client may not yet know
            -- the leader's current network ID. Only the campaign leader answers.
            SendControl(0, SYNC_REQUEST_MESSAGE, localHandle, CRCoop.GetLocalTeam(), PROTOCOL_VERSION)
        end
    end
end

function CRCoop.Receive(from, kind, ...)
    -- Native Receive can precede Start/Initialize. Do not acknowledge a
    -- handshake that Initialize is about to erase: the guest would stop Q
    -- retries while the host waits forever for readiness. No early phase/ack
    -- state is admitted; guests retry through the existing interval after Start.
    if not initialized and (kind == SYNC_REQUEST_MESSAGE or
        kind == SYNC_ACK_MESSAGE or kind == PHASE_MESSAGE) then
        return true
    end
    if comms and comms.Receive(from, kind, ...) then return true end
    if mru.Receive(from, kind, ...) then return true end
    if kind == OUT_OF_LIVES_MESSAGE then
        local player = players[from]
        if player and IsHumanTeam(player.team) then
            diagnostics.Received(from)
            HandleOutOfLives(player.name)
        end
        return true
    end

    if kind == HANDLE_MESSAGE then
        local h, version, admitted, phase, paint = ...
        local player = RegisterPlayer(from)
        player.handle = h
        player.paint = type(paint) == "string" and #paint < 64 and paint or nil
        if initialized and IsUsableHandle(h) then diagnostics.Received(from, true, version, admitted, phase) end
        return true
    end

    if kind == SYNC_REQUEST_MESSAGE then
        local h, team, version = ...
        local player = RegisterPlayer(from, nil, team)
        player.handle = h
        player.protocolVersion = version

        if CRCoop.IsCampaignLeader() and IsHumanTeam(player.team) and version == PROTOCOL_VERSION then
            player.ready = true
            diagnostics.Received(from)
            if type(Send) == "function" then
                -- Include the current phase so a client can recover even if the
                -- most recent phase broadcast was lost before its handshake.
                SendControl(from, SYNC_ACK_MESSAGE, PROTOCOL_VERSION, missionPhase, lobbyLives)
            end
        end
        return true
    end

    if kind == SYNC_ACK_MESSAGE then
        local version, phase, hostLives = ...
        local leaderId = FindLeaderId()
        local leader = players[from]
        if version == PROTOCOL_VERSION and
            ((leaderId ~= nil and from == leaderId) or (leader and leader.team == leaderTeam)) then
            syncAcknowledged = true
            lobbyLives = type(hostLives) == "number" and hostLives or nil
            diagnostics.Received(from)
            if type(phase) == "number" and phase > missionPhase then
                missionPhase = math.floor(phase)
            end
        end
        return true
    end

    if kind == PHASE_MESSAGE then
        local phase = ...
        local leader = players[from]
        if leader and leader.team == leaderTeam and type(phase) == "number" then
            diagnostics.Received(from)
            phase = math.floor(phase)
            if phase > missionPhase then
                missionPhase = phase
            end
        end
        return true
    end

    return false
end

function CRCoop.IsHumanCraft(h)
    if h == nil then
        return false
    end

    local localHandle = RefreshLocalHandle()
    if localHandle ~= nil and h == localHandle then
        return true
    end

    for _, player in pairs(players) do
        if player.handle ~= nil and h == player.handle then
            return true
        end
    end

    return false
end

function CRCoop.HasAllPlayerHandles()
    if not IsNetworkGame() then
        return IsUsableHandle(RefreshLocalHandle())
    end

    local count = 0
    for id, player in pairs(players) do
        if IsHumanTeam(player.team) then
            count = count + 1
            if id == ResolveLocalPlayerId() then
                player.handle = RefreshLocalHandle()
            end
            if not IsUsableHandle(player.handle) then
                return false
            end
        end
    end

    return count > 0
end

function CRCoop.IsSessionReady()
    if not IsNetworkGame() then
        return true
    end

    if not initialized then return false end

    if not CRCoop.HasAllPlayerHandles() then
        return false
    end

    if CRCoop.IsCampaignLeader() then
        for id, player in pairs(players) do
            if IsHumanTeam(player.team) and id ~= ResolveLocalPlayerId() and not player.ready then
                return false
            end
        end
        return true
    end

    return syncAcknowledged
end

function CRCoop.HasUnsupportedPlayerTeam()
    for _, player in pairs(players) do
        if player.team ~= nil and not IsHumanTeam(player.team) then
            return true
        end
    end
    return false
end

function CRCoop.ForEachHumanTeam(fn)
    if type(fn) ~= "function" then
        return 0
    end

    local seen = {}
    local count = 0

    if not IsNetworkGame() then
        fn(leaderTeam)
        return 1
    end

    for _, player in pairs(players) do
        if IsHumanTeam(player.team) and not seen[player.team] then
            seen[player.team] = true
            count = count + 1
            fn(player.team)
        end
    end
    return count
end

-- fn(handle, paint) for every other player whose ship wears their own paint.
-- The team check drops a craft the player no longer owns.
function CRCoop.ForEachPlayerPaint(fn)
    for _, player in pairs(players) do
        if player.paint ~= nil and IsUsableHandle(player.handle) and IsHumanTeam(player.team) and
            GetTeamNum(player.handle) == player.team then
            fn(player.handle, player.paint)
        end
    end
end

function CRCoop.ForEachPlayerHandle(fn)
    if type(fn) ~= "function" then
        return 0
    end

    if not IsNetworkGame() then
        local h = RefreshLocalHandle()
        if IsUsableHandle(h) then
            fn(h, nil, true)
            return 1
        end
        return 0
    end

    local localId = ResolveLocalPlayerId()
    local count = 0
    local seen = {}

    for id, player in pairs(players) do
        if IsHumanTeam(player.team) then
            local h = player.handle
            if id == localId then
                h = RefreshLocalHandle()
                player.handle = h
            end

            if IsUsableHandle(h) and not seen[h] then
                seen[h] = true
                count = count + 1
                fn(h, id, id == localId)
            end
        end
    end

    return count
end

function CRCoop.AllPlayersSatisfy(predicate)
    if type(predicate) ~= "function" then
        return false
    end

    if IsNetworkGame() and not CRCoop.HasAllPlayerHandles() then
        return false
    end

    local allMatch = true
    local count = CRCoop.ForEachPlayerHandle(function(h, id, isLocal)
        if allMatch and not predicate(h, id, isLocal) then
            allMatch = false
        end
    end)

    return count > 0 and allMatch
end

function CRCoop.AnyPlayerSatisfies(predicate)
    if type(predicate) ~= "function" then
        return false
    end

    local matched = false
    CRCoop.ForEachPlayerHandle(function(h, id, isLocal)
        if not matched and predicate(h, id, isLocal) then
            matched = true
        end
    end)
    return matched
end

function CRCoop.AllPlayersNear(target, distance)
    if target == nil or type(distance) ~= "number" then
        return false
    end

    return CRCoop.AllPlayersSatisfy(function(h)
        return GetDistance(h, target) < distance
    end)
end

function CRCoop.GetPlayers()
    return players
end

return CRCoop
