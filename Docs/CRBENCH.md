# crbench: CR benchmark mission

Single-player instant-action benchmark: a Lua port of Battlezone's stock benchmark (native C++ `DemoMission` on
`demo01.bzn`, `BZ1/from_bz2_dll_src/DemoMission.cpp`) dressed in Achilles rain.

| File | Role |
| --- | --- |
| `Missions/crbench.bzn` | `demo01.bzn` with the mission class changed to `LuaMission`, `msn_filename = crbench.bzn`, `TerrainName = demo01` (the stock Redux `demo01.hg2/.mat/.trn/.lgt` load unchanged). Built by `Tools/MissionBuild/Build-CrbenchMap.py`. |
| `Scripts/crbench.lua` | The faithful port (logic = `Scripts/demo01.lua`, which keeps every PORT FIX note and the original C++) plus CRWeather rain and the Environment/Achilles sky. |
| `Config/crbench.ini` | Instant Action listing only (`mapType = instant_action`); not in any campaign. |
| `Text/Shell/crbench.des` | Debrief shown by `SucceedMission(GetTime()+2, "crbench.des")`. |
| `Assets/Textures/openshim_achilles_auto_demo01_control.png` + `Config/cr_terrain_hd.json` entry | HD paint control map for the demo01 terrain (fingerprint `148381fda7096505`). |
| `Tools/MissionTests/Test-Crbench.lua` | Stub-API flow test: 5 cycles, 75 spawns, keep set survives, ending call, determinism, dressing-failure isolation. |

## Behaviour

- Five cycles of 55 s (or until the tank dies), cameras and `KillStuff` as in the stock mission. The keep set
  (native sequence numbers 5..8) is the map's own `abcomm1_commtower`, `abspow1_powerplant`, `abcafe0_i76building`,
  `abcafe1_i76building`; native `KillStuff` removes the other authored objects (seq 2-4) after cycle 1.
- Ending: only `SucceedMission(GetTime()+2, "crbench.des")`. The mission writes nothing and does not quit; OpenShim times it.
- Determinism: `math.randomseed(20261208)`, no other randomness, fixed rain preset with no lightning, no streaming.

## HD paint

The control map was built offline with OpenShim's `scripts/Build-TerrainAutoPaint.py` (achilles recipe), control image only
(layer art is shared with misn17/18). demo01 labels TRN type 3 "ocean" where the recipe expects "river": the recipe's
`typeNames["3"]` must accept both (`["river", "ocean"]`) when `demo01` is added to `build-world-packs.sh` (`achilles` list).
The CR entry is committed here so OpenShim only needs the same recipe change to reproduce it.

## Not done (see PR)

Undergrowth batches, solid trees and the stream/water mesh are not wired in: the misn17 builders
(`Build-Misn17Jungle.py`, `Build-Misn17Forest.py`, `CRJungle17*.lua`) are hard-wired to misn17's heightmap, site tables and
coop runtime, and generalizing them is a separate job.
