-- The host's lobby "Player Lives" reaches every guest; "Inf" (99 native lives) is unlimited.
local source = arg[1] or "Scripts/CRCoop.lua"
package.path = "Scripts/?.lua;" .. package.path
local now, hosting, id, native = 0, true, 1, 5
local host, guest = { team = 1, valid = true }, { team = 2, valid = true }
local handle, sent, shown = host, {}, {}
IsNetGame = function() return true end
IsHosting = function() return hosting end
GetTime = function() return now end
GetPlayerHandle = function() return handle end
GetTeamNum = function(h) return h.team end
IsValid = function(h) return h and h.valid end
IsAlive = function(h) return h.valid end
GetPosition = function() return { x = 0, y = 0, z = 0 } end
GetPositionNear = function(p) return { x = p.x, y = p.y, z = p.z } end
GetTerrainHeightAndNormal = function() return 0 end
SetPosition = function() end
AllCraft = function() return function() return nil end end
GetDistance = function() return 0 end
DisplayMessage = function(text) shown[#shown + 1] = text end
Send = function(to, kind, ...) sent[#sent + 1] = { to = to, kind = kind, args = { ... } } end
package.loaded.exu = { GetLives = function() return native end, SetLives = function(n) native = n end }

local function peer(lobbyLives, asHost)
    hosting, id, handle, native = asHost, asHost and 1 or 2, asHost and host or guest, lobbyLives
    handle.valid = true
    local coop = assert(loadfile(source))()
    coop.CreatePlayer(1, "Host", 1)
    coop.CreatePlayer(2, "Guest", 2)
    coop.Initialize({ getLocalPlayerId = function() return id end })
    assert(native == 999, "native lives not raised")
    coop.Update()
    return coop
end
local function ack(coop)
    sent = {}
    assert(coop.Receive(2, "Q", guest, 2, 1))
    for _, m in ipairs(sent) do if m.kind == "K" then return m.args[1], m.args[2], m.args[3] end end
    error("no acknowledgement")
end
local function die(coop, times)
    for _ = 1, times do
        now, native = now + 10, native - 1
        handle.valid = false
        coop.Update()
        handle = { team = handle.team, valid = true }
        now = now + 1
        coop.Update()
    end
end

-- Host on Inf; the guest's own game says otherwise (no OpenShim step on that machine).
local leader = peer(99, true)
assert(not leader.GetLivesPerPlayer(), "host missed the lobby choice")
local version, phase, lives = ack(leader)
assert(lives == 0, "host did not tell the guest")
die(leader, 8)
assert(not leader.IsOutOfLives(), "host ran out of unlimited lives")
local client = peer(6, false)
assert(client.GetLivesPerPlayer() == 6)
client.Receive(1, "K", version, phase, lives)
assert(not client.GetLivesPerPlayer(), "guest ignored the host")
shown = {}
die(client, 8)
assert(not client.IsOutOfLives(), "guest ran out of unlimited lives")
assert(#shown == 8 and not shown[1]:find("Lives left"), "guest respawn message")
-- A restart that still holds the raised counter keeps the choice; a new lobby count replaces it.
hosting, id, handle, native = true, 1, host, 991
leader.Initialize({ getLocalPlayerId = function() return id end })
assert(not leader.GetLivesPerPlayer(), "restart lost the choice")
native = 3
leader.Initialize({ getLocalPlayerId = function() return id end })
assert(leader.GetLivesPerPlayer() == 3, "a later normal game kept unlimited lives")

-- Normal lives: the lobby number, and the host's answer overrides a guest that thinks otherwise.
leader = peer(2, true)
version, phase, lives = ack(leader)
assert(lives == 2)
client = peer(99, false)
client.Receive(1, "K", version, phase, lives)
assert(client.GetLivesPerPlayer() == 2, "guest kept its own count")
die(client, 1)
assert(not client.IsOutOfLives(), "out of lives too early")
die(client, 1)
assert(client.IsOutOfLives(), "the second death should be the last")
-- Without a lives reading (no EXU) the old five apply, on the guest too.
package.loaded.exu = nil
hosting, id, handle = true, 1, host
leader = assert(loadfile(source))()
leader.CreatePlayer(1, "Host", 1)
leader.CreatePlayer(2, "Guest", 2)
leader.Initialize({ getLocalPlayerId = function() return id end })
assert(leader.GetLivesPerPlayer() == 5)
version, phase, lives = ack(leader)
client.Receive(1, "K", version, phase, lives)
assert(client.GetLivesPerPlayer() == 5)
io.write("CRCoop lives checks passed\n")
