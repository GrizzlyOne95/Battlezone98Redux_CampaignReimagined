-- Regression coverage for the CRCoop player registry, leader authority,
-- human-team range, reconnect handshake, and host-migration guard.
-- Resolve Scripts/ relative to this file so require("CRCoopComms") works without LUA_PATH.
local toolsDir = (arg and arg[0] or ""):match([=[^(.*)[/\][^/\]*$]=]) or "."
package.path = toolsDir .. "/../../Scripts/?.lua;" .. package.path
local source = arg[1] or "Scripts/CRCoop.lua"

local now = 0.0
local netGame = false
local hosting = false
local localId = 10
local sent = {}
local alliances = {}
local productionSharingCalls = 0
local productionSharingAllowed = nil
local localHandle = { id = "local", valid = true, team = 1 }
local remoteHandle = { id = "remote", valid = true, team = 2 }
local target = { id = "target", valid = true }

IsNetGame = function() return netGame end
IsHosting = function() return hosting end
GetTime = function() return now end
package.loaded.exu = {
    AllowCoopProductionSharing = function(allowed)
        productionSharingAllowed = allowed
        productionSharingCalls = productionSharingCalls + 1
        return productionSharingCalls > 1
    end,
}
GetPlayerHandle = function() return localHandle end
GetTeamNum = function(h) return h and h.team or -1 end
IsValid = function(h) return h ~= nil and h.valid ~= false end
-- CRCoop also updates its respawn service; this registry fixture has no combat.
GetPosition = function() return { x = 0, y = 0, z = 0 } end
AllCraft = function() return function() return nil end end
GetDistance = function(a, b)
    if b ~= target then return 9999 end
    if a == localHandle then return 50 end
    if a == remoteHandle then return 75 end
    return 9999
end
Send = function(to, kind, ...)
    for i = 1, select("#", ...) do local v = select(i, ...); assert(type(v) ~= "string" or #v <= 127, "Send string over 127 bytes on " .. tostring(kind)) end
    sent[#sent + 1] = { to = to, kind = kind, args = { ... } }
    return true
end
Ally = function(a, b)
    alliances["A:" .. a .. ":" .. b] = true
end
UnAlly = function(a, b)
    alliances["U:" .. a .. ":" .. b] = true
end

local Coop = assert(loadfile(source))()
Coop.Initialize({
    getLocalPlayerId = function() return localId end,
    leaderTeam = 1,
    humanTeamMin = 1,
    humanTeamMax = 4,
})

assert(Coop.IsAuthority(), "single-player must be authoritative")
assert(Coop.IsCampaignLeader(), "single-player must be campaign leader")
assert(Coop.IsHumanTeam(1) and Coop.IsHumanTeam(4), "human team range missing valid slot")
assert(not Coop.IsHumanTeam(5), "enemy team must not be classified as human")
assert(Coop.IsHumanCraft(localHandle), "local player was not recognized")
assert(Coop.AllPlayersNear(target, 100), "single-player proximity changed")

netGame = true
hosting = true
Coop.CreatePlayer(10, "Host", 1)
Coop.CreatePlayer(20, "Client", 2)

assert(Coop.IsAuthority(), "team-1 host must be authoritative")
assert(Coop.IsCampaignLeader(), "team-1 host must be campaign leader")
assert(not Coop.HasAllPlayerHandles(), "remote handle should be required")
assert(not Coop.IsSessionReady(), "session must wait for remote handshake")
assert(not Coop.AllPlayersNear(target, 100), "incomplete registry must not satisfy all-player checks")

Coop.ApplyCoopAlliances(5)
assert(alliances["A:1:2"] and alliances["A:2:1"], "human alliances must be bidirectional")
assert(alliances["U:1:5"] and alliances["U:5:1"], "enemy hostility must be bidirectional")

Coop.Update()
assert(#sent >= 1, "handle broadcast was not sent")
assert(sent[1].to == 0 and sent[1].kind == "H", "handle broadcast format changed")
assert(sent[1].args[1] == localHandle, "local handle was not broadcast")
assert(productionSharingCalls == 1, "failed production-sharing opt-in should be retried only after the interval")
Coop.Update()
assert(productionSharingCalls == 1, "production-sharing opt-in should not be retried every update")
now = 1.0
Coop.Update()
assert(productionSharingCalls == 2, "production-sharing opt-in should retry after refusal")
Coop.Update()
assert(productionSharingCalls == 2, "accepted production-sharing opt-in should be applied only once")
assert(productionSharingAllowed == false, "production sharing must stay off until the host allows it")
assert(Coop.GetComms().SetGuestProduction(true), "host could not allow guest production")
now = 2.0
Coop.Update()
assert(productionSharingCalls == 3 and productionSharingAllowed == true, "host toggle must opt production sharing in")
Coop.Update()
assert(productionSharingCalls == 3, "unchanged production toggle must not be re-sent")
assert(Coop.GetComms().SetGuestProduction(false), "host could not turn guest production off")
now = 3.0
Coop.Update()
assert(productionSharingCalls == 4 and productionSharingAllowed == false, "host toggle must opt production sharing out")

assert(Coop.Receive(20, "H", remoteHandle), "handle message was not consumed")
assert(Coop.HasAllPlayerHandles(), "complete player registry was not recognized")
assert(Coop.IsHumanCraft(remoteHandle), "remote player was not recognized")
assert(not Coop.IsSessionReady(), "host must wait for client sync request")

assert(Coop.Receive(20, "Q", remoteHandle, 2, 1), "sync request was not consumed")
assert(Coop.IsSessionReady(), "host did not mark client ready")
local ack = sent[#sent]
assert(ack.to == 20 and ack.kind == "K" and ack.args[1] == 1, "host sync acknowledgement changed")
assert(ack.args[2] == 0, "initial sync acknowledgement must include current phase")
assert(Coop.AllPlayersNear(target, 100), "all-player proximity check failed")

assert(Coop.SetMissionPhase(1), "leader could not advance mission phase")
assert(Coop.GetMissionPhase() == 1, "leader phase did not advance")
local phaseMsg = sent[#sent]
assert(phaseMsg.kind == "P" and phaseMsg.args[1] == 1, "phase broadcast format changed")
assert(not Coop.SetMissionPhase(0), "mission phase must not rewind")

-- A reconnect is a new participant ID and must handshake again.
Coop.DeletePlayer(20)
assert(Coop.HasAllPlayerHandles(), "departed client remained required")
Coop.CreatePlayer(30, "ClientRejoin", 2)
assert(not Coop.HasAllPlayerHandles(), "rejoin incorrectly inherited old handle")
assert(not Coop.IsSessionReady(), "rejoin incorrectly inherited old handshake")
assert(Coop.Receive(30, "H", remoteHandle), "rejoin handle was not consumed")
assert(Coop.Receive(30, "Q", remoteHandle, 2, 1), "rejoin sync request was not consumed")
assert(Coop.IsSessionReady(), "rejoined player did not complete fresh handshake")

Coop.MarkMissionStarted()
Coop.CreatePlayer(40, "LateJoin", 3)
assert(Coop.HasLateJoiners(), "post-start participant was not marked as late join")

-- If Team 1 leaves and the engine migrates host to Team 2, campaign authority
-- must NOT migrate with it.
Coop.DeletePlayer(10)
assert(Coop.HasLeaderDeparted(), "leader departure was not recorded")
localId = 30
localHandle = remoteHandle
hosting = true
assert(not Coop.IsCampaignLeader(), "migrated network host inherited campaign leadership")
assert(not Coop.IsAuthority(), "migrated network host inherited simulation authority")

-- A client retries the handshake until the Team-1 leader acknowledges it.
local clientCoop = assert(loadfile(source))()
sent = {}
localId = 50
localHandle = { id = "client-local", valid = true, team = 2 }
local hostHandle = { id = "host-remote", valid = true, team = 1 }
hosting = false
clientCoop.Initialize({ getLocalPlayerId = function() return localId end })
clientCoop.CreatePlayer(60, "Host", 1)
clientCoop.CreatePlayer(50, "Client", 2)
assert(clientCoop.Receive(60, "H", hostHandle), "client did not consume leader handle")
clientCoop.Update()
local sawRequest = false
for _, msg in ipairs(sent) do
    if msg.kind == "Q" then sawRequest = true end
end
assert(sawRequest, "client did not request leader sync")
assert(not clientCoop.IsSessionReady(), "client became ready without leader ack")
assert(clientCoop.Receive(60, "K", 1, 2), "client did not consume leader ack")
assert(clientCoop.IsSessionReady(), "client did not become ready after leader ack")
assert(clientCoop.GetMissionPhase() == 2, "client did not recover phase from leader ack")

assert(clientCoop.Receive(60, "P", 3), "client did not consume leader phase")
assert(clientCoop.GetMissionPhase() == 3, "client did not advance from leader phase")
assert(clientCoop.Receive(60, "P", 2), "client did not consume stale leader phase")
assert(clientCoop.GetMissionPhase() == 3, "stale phase rewound client state")

clientCoop.CreatePlayer(70, "NotLeader", 3)
assert(clientCoop.Receive(70, "P", 4), "non-leader phase packet was not consumed")
assert(clientCoop.GetMissionPhase() == 3, "non-leader was allowed to change mission phase")

io.write("CRCoop checks passed\n")

-- Co-op presentation defaults are local, applied once, and tolerate late EXU.
local native = { scoreboard = true, killNotices = true, boardWrites = 0, noticeWrites = 0 }
package.loaded.exu = nil
netGame = false
Coop.Initialize({ getLocalPlayerId = function() return localId end })
Coop.Update()
package.loaded.exu = {
 SetShowScoreboard = function(v) native.scoreboard=v; native.boardWrites=native.boardWrites+1 end,
 SetShowKillMessages = function(v) native.killNotices=v; native.noticeWrites=native.noticeWrites+1; return true end,
}
Coop.Update()
assert(native.boardWrites==0 and native.noticeWrites==0,"solo presentation changed")
netGame = true
Coop.Initialize({ getLocalPlayerId = function() return localId end })
package.loaded.exu=nil
Coop.Update()
local x = {
 SetShowScoreboard=function(v) native.scoreboard=v;native.boardWrites=native.boardWrites+1 end,
 SetShowKillMessages=function(v) native.killNotices=v;native.noticeWrites=native.noticeWrites+1;return true end,
}
package.loaded.exu=x
Coop.Update()
assert(not native.scoreboard and not native.killNotices,"late EXU did not apply co-op defaults")
native.scoreboard=true -- stock M was pressed
Coop.Update()
assert(native.scoreboard and native.boardWrites==1 and native.noticeWrites==1,"update overrode the player's toggle")
Coop.Initialize({ getLocalPlayerId=function()return localId end })
Coop.Update()
assert(not native.scoreboard and native.boardWrites==2,"new mission did not reset the default")
package.loaded.exu=nil

-- Laser sight: opt in once per co-op mission, never in solo.
local laser = { mode = 0, writes = 0 }
local lx = { SetLaserSightMode = function(m) laser.mode=m; laser.writes=laser.writes+1 end }
netGame = false
Coop.Initialize({ getLocalPlayerId = function() return localId end })
package.loaded.exu = lx
Coop.Update()
assert(laser.writes==0,"solo enabled the laser sight")
netGame = true
Coop.Initialize({ getLocalPlayerId = function() return localId end })
Coop.Update(); Coop.Update()
assert(laser.mode==1 and laser.writes==1,"co-op did not enable the laser sight once")
laser.mode=0 -- native reset on mission exit
Coop.Initialize({ getLocalPlayerId = function() return localId end })
Coop.Update()
assert(laser.mode==1 and laser.writes==2,"new mission did not re-enable the laser sight")
package.loaded.exu=nil

-- Rally points: opt in once per co-op mission, never in solo.
local rally = { allowed = false, writes = 0 }
local rx = { AllowRallyPoints = function(a) rally.allowed=a; rally.writes=rally.writes+1; return true end }
netGame = false
Coop.Initialize({ getLocalPlayerId = function() return localId end })
package.loaded.exu = rx
Coop.Update()
assert(rally.writes==0,"solo allowed rally points")
netGame = true
Coop.Initialize({ getLocalPlayerId = function() return localId end })
Coop.Update(); Coop.Update()
assert(rally.allowed==true and rally.writes==1,"co-op did not allow rally points once")
rally.allowed=false -- native reset on mission exit
Coop.Initialize({ getLocalPlayerId = function() return localId end })
Coop.Update()
assert(rally.allowed==true and rally.writes==2,"new mission did not re-allow rally points")
package.loaded.exu=nil

-- Weapon convergence: co-op opt-in once per mission, never in solo.
local conv = { on = false, writes = 0 }
local cx = { SetShotConvergence = function(a) conv.on=a; conv.writes=conv.writes+1; return true end }
netGame = false
Coop.Initialize({ getLocalPlayerId = function() return localId end })
package.loaded.exu = cx
Coop.Update()
assert(conv.writes==0,"solo called SetShotConvergence")
netGame = true
Coop.Initialize({ getLocalPlayerId = function() return localId end })
Coop.Update(); Coop.Update()
assert(conv.on==true and conv.writes==1,"co-op did not opt in to convergence once")
Coop.Initialize({ getLocalPlayerId = function() return localId end })
Coop.Update()
assert(conv.writes==2,"new mission did not re-send the convergence opt-in")
package.loaded.exu=nil
print("CRCoop presentation defaults: solo, late-load, toggle and restart checks passed")
