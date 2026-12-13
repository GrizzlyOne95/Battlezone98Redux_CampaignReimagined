-- Lua 5.1: CRCoopBanner overlay lifecycle against a recording fake EXU.
local toolsDir = (arg and arg[0] or ""):match([=[^(.*)[/\][^/\]*$]=]) or "."
package.path = toolsDir .. "/../../Scripts/?.lua;" .. package.path
local Banner = require("CRCoopBanner")
local checks = 0
local function check(value, label) assert(value, label); checks = checks + 1 end
local now = 0
local elements, overlays, captions, colors, visible = {}, {}, {}, {}, {}
local exu = {
    OVERLAY_METRICS = { PIXELS = 1 },
    GetGameResolution = function() return 1920, 1080 end,
    CreateOverlay = function(n) overlays[n] = true; return true end,
    DestroyOverlay = function(n) overlays[n] = nil; return true end,
    CreateOverlayElement = function(_, n) if elements[n] then return false end elements[n] = true; return true end,
    DestroyOverlayElement = function(n) elements[n] = nil; return true end,
    SetOverlayCaption = function(n, t) captions[n] = t; return true end,
    SetOverlayTextColor = function(n, r, g, b, a) colors[n] = { r, g, b, a }; return true end,
    ShowOverlay = function(n) visible[n] = true; return true end,
    HideOverlay = function(n) visible[n] = false; return true end,
    ShowOverlayElement = function(n) visible[n] = true; return true end,
}
for _, fn in ipairs({ "AddOverlay2D", "RemoveOverlay2D", "SetOverlayZOrder", "SetOverlayMetricsMode", "SetOverlayPosition",
    "SetOverlayDimensions", "AddOverlayElementChild", "RemoveOverlayElementChild", "SetOverlayTextFont",
    "SetOverlayMaterial", "SetOverlayParameter", "SetOverlayTextCharHeight" }) do
    exu[fn] = function() return true end
end
local P = "CR/CoopBanner/"
local b = Banner.Create({ exu = exu, time = function() return now end })

check(b.Show("RESPAWNED", "Lives left: 3", "info", 3), "notice shown")
check(captions[P .. "Title"] == "RESPAWNED" and captions[P .. "Sub"] == "Lives left: 3", "captions set")
check(visible[P .. "Overlay"] == true and colors[P .. "Title"][4] == 1, "visible at full alpha")
check(visible[P .. "Title"] == true and visible[P .. "Sub"] == true, "text elements shown (they start hidden)")
check(b.Show("LAST LIFE", "x", "danger", 5), "higher priority replaces")
check(not b.Show("UNIT SENT", "", "good", 3), "lower priority waits while a higher one shows")
check(captions[P .. "Title"] == "LAST LIFE", "danger notice kept")
check(colors[P .. "Title"][1] == 1.0 and colors[P .. "Title"][2] < 0.5, "danger is red")
now = 4.7; b.Update(false)
check(colors[P .. "Title"][4] > 0 and colors[P .. "Title"][4] < 1, "fades near the end")
b.Update(true)
check(visible[P .. "Overlay"] == false, "hidden while suppressed")
b.Update(false)
check(visible[P .. "Overlay"] == true, "back after suppression")
now = 5.1; b.Update(false)
check(b.Current() == nil and not overlays[P .. "Overlay"] and not elements[P .. "Title"], "expired notice torn down")
check(b.Show("UNIT SENT", "", "good", 3), "lower priority shows once the higher one ended")
-- A stale element from an earlier Lua state does not block a rebuild.
local b2 = Banner.Create({ exu = exu, time = function() return now end })
check(b2.Show("RIDE INBOUND", "Stay put.", "info", 3), "rebuild over leftovers")
b2.Destroy()
check(not overlays[P .. "Overlay"], "destroy removes the overlay")
-- Without the overlay API nothing is shown and nothing fails.
local b3 = Banner.Create({ exu = { isStub = true }, time = function() return now end })
check(b3.Show("X", "", "info", 1) == false and b3.Current() == nil, "no EXU: silent")
b3.Update(false)
print("CRCoopBanner: " .. checks .. " checks passed")
