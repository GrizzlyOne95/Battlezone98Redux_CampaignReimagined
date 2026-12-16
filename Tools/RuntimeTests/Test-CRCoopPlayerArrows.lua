-- Resolve Scripts/ relative to this file so require() works without LUA_PATH.
local toolsDir = (arg and arg[0] or ""):match([=[^(.*)[/\][^/\]*$]=]) or "."
package.path = toolsDir .. "/../../Scripts/?.lua;" .. package.path
local Arrows = require("CRCoopPlayerArrows")
local checks = 0
local function check(v, label) assert(v, label); checks = checks + 1 end

-- Fake overlay API: records live elements, visibility, size and position so leaks are visible.
local live, shownEl, size, pos, mat = {}, {}, {}, {}, {}
local overlayHidden = false
local exu = { OVERLAY_METRICS = { PIXELS = 1 }, GetGameResolution = function() return 1000, 1000 end }
function exu.CreateOverlay(n) live[n] = true; return true end
function exu.CreateOverlayElement(_, n) assert(not live[n], "duplicate " .. n); live[n] = true; return true end
function exu.DestroyOverlayElement(n) live[n], shownEl[n], size[n], pos[n] = nil, nil, nil, nil; return true end
function exu.DestroyOverlay(n) live[n] = nil; return true end
function exu.ShowOverlayElement(n) shownEl[n] = true; return true end
function exu.HideOverlayElement(n) shownEl[n] = false; return true end
function exu.SetOverlayDimensions(n, w, h) size[n] = { w, h }; return true end
function exu.SetOverlayPosition(n, x, y) pos[n] = { x, y }; return true end
function exu.SetOverlayMaterial(n, m) mat[n] = m; return true end
function exu.HideOverlay() overlayHidden = true; return true end
function exu.ShowOverlay() overlayHidden = false; return true end
for _, fn in ipairs({ "AddOverlay2D", "SetOverlayZOrder", "SetOverlayMetricsMode", "AddOverlayElementChild",
    "RemoveOverlayElementChild", "RemoveOverlay2D" }) do exu[fn] = function() return true end end
local function liveCount() local n = 0 for _ in pairs(live) do n = n + 1 end return n end

-- Fake projection: position() tags the vector's x with the handle so the fakes can find the object.
local objects = {}
-- Like the engine, position() returns userdata with x/y/z, never a table.
local function position(h)
    local v = newproxy(true)
    getmetatable(v).__index = { x = h, y = 10, z = 0 }
    return v
end
function exu.IsPointInView(pt) return objects[pt.x].inView end
function exu.WorldToScreen(pt) local o = objects[pt.x]; return o.sx, o.sy, o.depth end

local active, clock = true, 0
local me = 30
local players = { [20] = { name = "Ian", team = 1, handle = 201 }, [30] = { name = "Ann", team = 2, handle = 301 },
    [40] = { name = "Bo", team = 3, handle = 401 }, [50] = { name = "Cy", team = 4, handle = 501, lateJoin = true },
    [60] = { name = "Foe", team = 9, handle = 601 } }
local statuses = { [20] = { hp = 80, ammo = 50 }, [40] = { hp = 10, ammo = 20 } }
local arrowsOn = true
local comms = { IsActive = function() return active end, GetStatus = function(id) return statuses[id] end,
    PlayerArrowsOn = function() return arrowsOn end }
local coop = { GetLocalPlayerId = function() return me end, GetPlayers = function() return players end,
    IsHumanTeam = function(t) return t >= 1 and t <= 4 end }
local arrows = Arrows.Create({ exu = exu, coop = coop, comms = function() return comms end, time = function() return clock end,
    valid = function(h) return objects[h] ~= nil end, position = position })
local function tick(dt) clock = clock + (dt or 0.6); arrows.Update(false) end
local P = "CR/PlayerArrows/"
-- 1000x1000: arrow 50 px, 20 px above the point.
objects = { [201] = { sx = 500, sy = 400, depth = 50 }, [401] = { sx = 200, sy = 300, depth = 2000 } }
tick(Arrows.TURN)
check(liveCount() == 2 + 4, "overlay, root and 4 arrows created once")
local shown, wide = 0, nil
for i = 1, 4 do if shownEl[P .. i] then shown = shown + 1; wide = size[P .. i] end end
check(shown == 2, "both teammates get an arrow, the far one too; late joiner and other team do not")
check(wide[1] == 50 and wide[2] == 50, "facing the viewer: full width")
local a = pos[P .. 1][1] + 25 == 500 and 1 or 2
check(pos[P .. a][2] + 50 + 20 == 400, "sits above the bars")
comms.MarkersOn = function() return true end; tick(Arrows.TURN)
check(pos[P .. a][2] + 50 + 20 + 55 == 400, "above the stock marker's name label")
comms.MarkersOn = nil; tick(Arrows.TURN)
tick(Arrows.TURN / 8)
check(size[P .. a][1] == 35 and size[P .. a][2] == 50, "turning: narrower, same height")
check(math.abs(pos[P .. a][1] + 17.5 - 500) <= 1, "stays centred while turning")
tick(Arrows.TURN / 8)
check(size[P .. a][1] == math.floor(50 * Arrows.THIN + 0.5), "edge-on: never vanishes")
for k = 0, 40 do local w = Arrows.Width(k * 0.1); check(w >= Arrows.THIN and w <= 1, "width stays in range") end
objects[201].depth = -5; tick()
check(shownEl[P .. a] == false, "behind the camera hides")
objects[201].depth = 50; objects[201].sx = 1200; tick()
check(shownEl[P .. a] == false, "off screen hides")
objects[201].sx = nil; tick()
check(shownEl[P .. a] == false, "no projection hides")
objects[201].sx = 500; tick()
check(shownEl[P .. a] == true, "visible again")
objects[201] = nil; tick()
check(shownEl[P .. a] == false, "dead teammate hides")
arrows.Update(true); check(overlayHidden, "suppressed hides")
arrows.Update(false); check(not overlayHidden, "resumes")
arrowsOn = false; tick(); check(liveCount() == 0, "PDA off removes everything")
arrowsOn = true; tick(); check(liveCount() > 0, "PDA on rebuilds")
active = false; tick(); check(liveCount() == 0, "inactive session removes everything")
active = true; tick(); arrows.Destroy()
check(liveCount() == 0 and next(shownEl) == nil, "no leaks after Destroy")
local quiet = Arrows.Create({ exu = { isStub = true }, coop = coop, comms = function() return comms end,
    time = function() return clock end, valid = function() return true end, position = position })
clock = clock + 1; quiet.Update(false); quiet.Destroy()
check(not quiet.IsShown(), "stub exu shows nothing")
print("CRCoopPlayerArrows: " .. checks .. " checks passed")
