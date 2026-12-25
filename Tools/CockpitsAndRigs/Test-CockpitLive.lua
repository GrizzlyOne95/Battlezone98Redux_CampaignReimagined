-- Scripts/CRCockpitLive.lua against a made-up ship: what each instrument is told, that a still ship sends nothing, that
-- hidden enemies stay off the scope, and that Reset puts the cosmetic values back. Run from the repository root.
package.path = "Scripts/?.lua;" .. package.path
local now, sent, calls = 0, {}, 0
local world = { hull = 1, ammo = 1, vel = 0, omega = 0, mask = 1, target = nil, hill = false }
local V = function(x, y, z) return { x = x, y = y, z = z } end
local me = { odf = "avtank", team = 1, pos = V(0, 0, 0) }
local units = {}
local radarRange
local talking = false
package.loaded.ScriptSubtitles = { IsActive = function() return talking end }
function GetTime() return now end
function GetPlayerHandle() return me end
function IsValid(h) return h ~= nil and not h.gone end
function IsPerson(h) return h.person == true end
function IsCraft() return true end
function IsAlive() return true end
function GetOdf(h) return h.odf end
function OpenODF() return "file" end
function GetODFString(_, _, key, default) return ({ weaponHard1 = "GC_TANK_1", weaponHard2 = "GR_TANK_1" })[key] or default, true end
function GetODFFloat(_, section, _, default) return section == "HoverCraftClass" and 20 or default, true end
function GetHealth() return world.hull end
function GetAmmo() return world.ammo end
function GetMaxAmmo() return 1000 end
function GetVelocity() return V(0, 0, world.vel) end
function GetOmega() return V(0, world.omega, 0) end
function GetUserTarget() return world.target end
function GetPosition(h) return h.pos end
function GetDistance(a, b) return math.sqrt((a.pos.x - b.pos.x) ^ 2 + (a.pos.z - b.pos.z) ^ 2) end
function GetTransform() return { front_x = 0, front_z = 1, posit_x = 0, posit_z = 0 } end
function GetTeamNum(h) return h.team end
function GetPerceivedTeam(h) return h.team end
function IsTeamAllied(a, b) return a == b end
function IsCloaked(h) return h.cloaked == true end
function GetWeaponClass() return "gstab_c" end
function GetTerrainHeightAndNormal() return world.hill and 50 or -5 end
function SetVector(x, y, z) return V(x, y, z) end
function ObjectsInRange() local i = 0 return function() i = i + 1 return units[i] end end
local exu = {
    GetWeaponSelectionInfo = function() return { selectedMountedMask = world.mask } end,
    GetRadarRange = function() return radarRange or 100 end,
    SetMaterialShaderVector = function(m, n, a, b, c, d) calls = calls + 1 sent[m] = sent[m] or {} sent[m][n] = { a, b, c, d } return 1 end,
}
local Live = require("CRCockpitLive")
local NSDF = "CRV/NSDFCockpitKitLive"
local TILES = { "CANNON", "ROCKET", "MORTAR", "SPECIAL", "ARMED", "SAFE", "LOCK", "HEAT", "BRAKE", "COMM", "LAMPS", "COOLANT", "ENG L", "ENG R", "HULL", "AMMO", "HARD1", "HARD2", "HARD3", "HARD4", "HARD5" }
local function tile(name, m)
    for i, n in ipairs(TILES) do if n == name then return math.floor(sent[m or NSDF].shipTiles[math.floor((i - 1) / 6) + 1] / 4 ^ ((i - 1) % 6)) % 4 end end
end
local function run(seconds) for _ = 1, seconds * 20 do now = now + 0.051 Live.Update(exu) end end
local count = 0
local function check(ok, what) count = count + 1 if not ok then error("FAILED: " .. what, 2) end end
local function near(a, b) return math.abs(a - b) < 0.02 end

run(5)
local s = sent[NSDF]
check(s and s.shipState[4] == 1 and s.shipState[1] == 1 and s.shipState[2] == 1 and s.shipState[3] == 0, "a fresh, parked ship")
check(near(s.shipDials[2], 0.75) and near(s.shipDials[3], 0.8) and near(s.shipDials[4], 0.7), "healthy dials")
check(tile("CANNON") == 1 and tile("ROCKET") == 0 and tile("ARMED") == 1 and tile("SAFE") == 0, "the armed weapon's caption")
check(tile("HARD1") == 1 and tile("HARD2") == 0 and tile("HARD3") == 0, "the key of the first hardpoint")
check(tile("BRAKE") == 1 and tile("HULL") == 0 and tile("AMMO") == 0 and tile("LOCK") == 0 and tile("COMM") == 1, "quiet captions")
local before = calls run(3) check(calls == before, "a still ship sends nothing")

world.hull, world.ammo, world.vel, world.mask, world.target = 0.2, 0.1, 20, 2, me
now = now + 0.051 Live.Update(exu) check(sent[NSDF].shipDials[4] < 0.45, "the volts sag on a hit")
run(15) s = sent[NSDF]
check(near(s.shipState[1], 0.2) and near(s.shipState[2], 0.1) and near(s.shipState[3], 1), "damage, ammunition and speed")
check(near(s.shipDials[4], 0.7) and s.shipDials[1] > 10 / 12, "volts recover, the engine runs hot")
check(tile("HULL") == 2 and tile("AMMO") == 2 and tile("ENG L") == 2 and tile("HEAT") == 1 and tile("COOLANT") == 2, "warnings blink")
check(tile("ROCKET") == 1 and tile("CANNON") == 0 and tile("LOCK") == 1 and tile("BRAKE") == 0, "weapon change, lock, moving")
check(tile("HARD1") == 0 and tile("HARD2") == 1, "the key follows the weapon change")
world.mask = 24 now = now + 0.051 Live.Update(exu)
check(tile("HARD4") == 1 and tile("HARD5") == 1 and tile("HARD2") == 0 and tile("ROCKET") == 0 and tile("HULL") > 0, "linked hardpoints light together, at once")
world.mask = 2
talking = true run(1) check(tile("COMM") == 2, "COMM blinks while someone talks") talking = false
world.ammo = 0 run(1) check(tile("ARMED") == 0 and tile("SAFE") == 1, "no ammunition is not armed")

local friend, enemy = { team = 1, pos = V(50, 0, 0) }, { team = 2, pos = V(0, 0, 60) }
units = { me, enemy, friend, { team = 0, pos = V(5, 0, 5) }, { team = 2, person = true, pos = V(9, 0, 9) } } run(1)
local r = sent[NSDF].shipRadar0
check(near(r[1], 4) and near(r[2], 0.6) and near(r[3], 0.5) and near(r[4], 0), "an enemy ahead comes first, then a friend to the right")
check(sent[NSDF].shipRadar1[1] == 90, "no neutrals, no people on foot")
world.hill = true run(1) check(sent[NSDF].shipRadar0[1] < 2, "an enemy behind a hill is not shown") world.hill = false
enemy.cloaked = true run(1) check(sent[NSDF].shipRadar0[1] < 2, "a cloaked enemy is not shown") enemy.cloaked = nil
run(1) check(sent[NSDF].shipRadar0[1] > 2, "and it is back") enemy.gone = true now = now + 0.051 Live.Update(exu) check(sent[NSDF].shipRadar0[1] < 2, "a destroyed contact goes at once")
enemy.gone = nil run(1) enemy.cloaked = true now = now + 0.051 Live.Update(exu) check(sent[NSDF].shipRadar0[1] < 2, "an enemy that cloaks goes at once") enemy.cloaked = nil
for i = 4, 20 do units[i] = { team = 1, pos = V(i, 0, 0) } end run(1)
check(sent[NSDF].shipRadar0[1] > 2 and sent[NSDF].shipRadar3[3] < 1, "eight contacts at most, and a crowd of friends does not hide the enemy")
radarRange = 0 now = now + 0.051 Live.Update(exu) check(sent[NSDF].shipRadar0[1] == 90 and sent[NSDF].shipRadar3[3] == 90, "a blinded radar shows nothing") radarRange = nil
run(1) now = now - 100 units = {} run(1) check(sent[NSDF].shipRadar0[1] == 90, "the list keeps going when a load turns the clock back")

local cabin = { 0.8, 1, 4.5, 0.3, { 0.6, 3, 5, 0.25 } }
package.loaded.CRSurfaceEffects = { CockpitDamage = function(h) if h == me and cabin then return unpack(cabin) end end } run(1)
check(sent[NSDF].shipDamage[1] == 0.8 and sent[NSDF].shipDamage[2] == 1 and sent[NSDF].shipDamage[3] == 4.5 and sent[NSDF].shipDamage[4] == 0.3, "a failing hull reaches the instruments as it reaches the cabin")
check(sent[NSDF].shipSpark[1] == 0.6 and sent[NSDF].shipSpark[2] == 3 and sent[NSDF].shipSpark[4] == 0.25, "and so does an arc")
cabin[3] = 4.55 Live.Update(exu) check(sent[NSDF].shipDamage[3] == 4.55, "without waiting for the next reading")
cabin = nil run(1) check(sent[NSDF].shipDamage[1] == 0 and sent[NSDF].shipSpark[1] == 0, "no damage effects, no flicker") cabin = { 0.8, 1, 4.5, 0.3 } run(1)
check(sent[NSDF].shipDamage[1] == 0.8 and sent[NSDF].shipSpark[1] == 0, "hurt without an arc")

me = { odf = "cvtnk", team = 1, pos = V(0, 0, 0) } run(1)
check(sent["CRV/CRACockpitKitLive"].shipState[4] == 1, "each faction has its own panel")
before = calls me = { odf = "hvfury", team = 1, pos = V(0, 0, 0) } run(1) check(calls == before, "a ship without a kit cabin sends nothing")
me = { odf = "aspilo", person = true, team = 1, pos = V(0, 0, 0) } run(1) check(calls == before, "nor does a pilot on foot")
Live.Reset(exu)
for _, m in ipairs({ NSDF, "CRV/CRACockpitKitLive" }) do check(sent[m].shipState[4] == 0 and sent[m].shipRadar3[1] == 90 and sent[m].shipSystems[1] == 1 and sent[m].shipDamage[1] == 0, "Reset " .. m) end
Live.Update(nil) Live.Update({}) Live.Reset(nil)
print("COCKPIT_LIVE_PASS " .. count)
