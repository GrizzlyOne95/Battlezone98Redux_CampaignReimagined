# CCA 05 "Controlling the High Ground": co-op and weather (misns5cr)

`Scripts/misns5cr.lua` is `Scripts/misns5.lua` (the faithful DLL port, `Tools/MissionTests/Test-Misns5.lua`) plus marked
`-- CR ... >>` / `<<` regions. Outside the regions the file is the faithful port byte for byte
(`Tools/MissionTests/Test-Misns5CoopSourceParity.py`). The runtime contract is `Docs/CCA_COOP_RUNTIME.md`; the template is
`Docs/MISNS1_COOP.md`. The map is `Missions/misns5cr.bzn` (terrain `misns5`); weather is Titan
(`CRTitanWeather`, sites `Scripts/CRTitanSitesS5.lua`, 25 pool anchors, generated).
The authored NSDF turret in the map now uses the matching Black Dog ODF; its map label is preserved.

## Teams

| Team | Role |
| --- | --- |
| 1-4 | Humans (host/leader = team 1). The Soviet base (recycler, factory, depot, plants, towers) is team 1 and shared. |
| 5 | The Black Dogs (the DLL's team 2). The body still says 2; the CR layer maps it. |

Mapped in the CR layer: `BuildObject(..., 2, ...)` (runtime `Spawn`), `SetAIP` (always team 5), `SetPilot(2, 30)` and
`AddScrap(2, ...)` (local wrappers), and the body's `GetTeamNum(h) ~= 2` filter in `AddObject` (a local wrapper
reports team 5 as 2 to the body only). `SetAIControl(5, true)` runs once by the runtime at chunk load.

## Scaled

`BeginEvent()` precedes the first scaled spawn of each event; the extras are `min(floor(humans/2), 2)` units of the
same kind, same entry and same orders. `liveCap` 12 drops only extras. The runtime resolves NSDF `avfigh` and `avapc`
requests to Black Dog `bvraz` and `bvapc`; `bvltnk` is already Black Dog.
`bvhraz`.

| Event | Spawn | Scaled |
| --- | --- | --- |
| Chaff fighter (every 50-80 s, from 180 s after the opening) | `spawn5` | the fighter |
| APC strike (70 s into the mission) | `spawn6` | the first APC (the second APC is not an event primary) |
| Factory wave 1 (3 razors) | `spawn6` | the first razor |
| Factory waves 2, 3, and the waves that continue past 3 (3 light tanks) | `spawn5` | the first tank |

Not scaled: the two opening artillery pieces (`spawn1`, `spawn2`), the commander walker (`spawn3`), the enemy
recycler `killme` and its two guards (`spawn7`), the two final-phase scavengers, the intelligence pod. Authored entry
`spawn5`/`spawn6` is 600-1000 m from the base; when a human is within 460 m the request takes the next of
`spawn5`, `spawn6`, `spawn7`, `edge_path`, otherwise it waits (saved with the mission). `spawn1`..`spawn4` are inside
the base and are never fallbacks.

Scrap: `AddScrap(1, 10)` becomes `10 + 10 * (humans - 1)` on team 1 (the shared base), bounded by the head count.
The orders of the faithful body (`Goto`, `Attack`, `Defend2`) go through `R.Order`: on a ticket they are recorded
and replayed on the real unit and its extras; `AddObject` orders (route to the player recycler) run on the authority
only.

## Early ladder, patrols and sniper

Inspired by the Workshop remake "cca05r" (ideas only, no code copied). Region `-- CR early ladder >>` in
`Scripts/misns5cr.lua`; authority only (the runtime stops `Update` on guests). State is `M.cr_t0` (the mission clock
at the opening) and `M.cr_step` (next rung), saved with `M`; `Load` never replays the opening.

Opening: three `bvtank` patrol the new loops `cr_patrol1`..`cr_patrol3` (west/south-west, 800-1000 m from the base),
and one `bsheav` (Heavy Infantry, the only Black Dog person with the `gsnipe` rifle) holds `cr_sniper` (south-east).

| Rung (s after the opening) | Spawn | Target |
| --- | --- | --- |
| 105 | one `avapc` (runtime: `bvapc`) at `spawn6` | factory |
| 180 | two `bvhraz` bombers at `spawn5` | factory |
| 300 | one bomber at `spawn6`, plus a `bvartl` howitzer at `cr_howitzer` that deploys and shells whatever enters its range (no order) | player recycler (bomber) |
| 600 | two bombers at `spawn5` | player recycler |
| 900 | three bombers at `spawn6` | player recycler |

The APC and bombers are scaled units (`BeginEvent` before each rung: extras per head count, difficulty extras offline,
entry fallbacks, live cap). The howitzer, patrol tanks and sniper are not scaled. The ladder stops when the final
phase opens (`last_phase`) or the mission is won or lost. It does not stop on `killme`: the enemy recycler already
exists from the 70 s APC strike. No Black Dog bomber-class ODF exists; `bvhraz` (unit name "Bomber") is the one the
mission's own wave 1 uses. The new paths `cr_patrol1`, `cr_patrol2`, `cr_patrol3`, `cr_sniper` and `cr_howitzer`
are used only by this region. Their coordinates are hand-picked near the cca05r hints and not checked against the
terrain in game.

## Cutscene

The opening is one audio-driven `CameraPath("campath", ..., sbhang0_repairdepot)` shot. In a network game it is
shared and unskippable (`CameraCancelled` is false; a skip releases only the skipper's own camera); offline it is
skippable as in the faithful port. No camera is held (`holdCamera` off): the body re-issues the path every frame.
There are no other cameras, so `Tools/MissionTests/Test-Misns5Presentation.lua` covers the shared opening stream.

## Restored content

| Flag | What | Source block | Status |
| --- | --- | --- | --- |
| `RESTORED_INTEL` | The intelligence camera pod (`spcamr` at `camera1`) is marked on the HUD (named "Intelligence Camera") together with the enemy recycler. | `SetObjectiveOn(killme);  // should be sam` | Restored. The map carries `camera1`; the pod is built for the humans (team 1), so it works offline and in co-op. The recycler marker stays. |

## Skipped (documented, not restored)

| Block | Reason |
| --- | --- |
| `if ((second_message) && IsAudioMessageDone(aud) && !third_message) { aud=AudioMessage("misns503.wav"); third_message=true; }` (opening) | It repeats the same line the live block already plays (`misns503.wav`); restoring it would play that line twice. |
| `(GetTime()>camera_time)` in the opening exit | A 17 s deadline the stock mission leaves audio-driven (two lines last longer); restoring it would cut the briefing. `camera_time` stays unused. |
| `// BuildObject("avtank",2,"spawn3");` | An alternative to the walker; the walker is the commander the wave trigger depends on. |
| `//wave_type=rand()%2` | Unused random wave type; the waves are deterministic in the shipping source. |
| `// killme=BuildObject("avrecy",2,"spawn7");` (wave 3) | Superseded: the recycler is already built with the APC strike. Building it again would duplicate it. |
| Unused map content: `spawn4`, `avturr0_turrettank`, `svtank2_wingman`, `svtank59_wingman`, `svmine59_minelayer`, `svltnk0_wingman`, `svscav1_scavenger`, `svscav2_scavenger`, `sbtowe0_turret`, `sbtowe1_turret`, `sbtowe2_turret`, `eggeizr10_geyser`, `eggeizr15_geyser`, `sfield0_scrapfield`, `sfield2_scrapfield`, `sfield3_scrapfield` | No script uses them; they are the player's starting units and scenery. `avturr0_turrettank` is the single authored enemy craft (team 5, no orders). |

`misns502.wav` has no caller in the source and is not restored (no line or objective is attached to it).

## Stock bugs and gaps fixed (CR layer only; `Scripts/misns5.lua` is untouched)

1. `AddObject` filters on team 2 and `Start` calls `SetAIControl(2, true)`: with the enemy on team 5 the commander
   was never captured and the units were never routed. Fixed by the team wrappers above; `SetAIControl` becomes a
   no-op because the runtime enables team 5 at chunk load (`SetAIControl` is a chunk-root call).
2. `AddObject` runs on every peer: a guest would have ordered replicated enemy units. Guests now stop after the
   runtime's own `AddObject`.
3. `SetPilot(2, 30)` and `AddScrap(2, ...)` named the DLL team (see Teams).
4. Stock `misns5.aip` puts `svturr` (5 Soviet turrets) at priority 15, above the razors and tanks; the Black Dog
   recycler cannot build Soviet units. The CR layer maps it to `ODF/crns5.aip`, the same plan with `bvturr`.

Kept as stock (documented, not changed): the enemy recycler dying before the final phase does not win until wave 3
opens the final phase (then the win lands immediately); the waves continue past wave 3 during the ten-second result
delay.

## Combat-only aiCore

The enemy units the script spawns (real team 5) get aiCore's combat layer (special-combat weapon and cloak managers,
sniping, craft stealing) and nothing else: `aiCore.EnableCombatOnly(5, CCA)` turns off factories, base, tactical
orders, autoManage, autoBuild and paratroopers, and `aiCore.AddCombatObject` registers units through
`AddSpecialObject` only. The script keeps every order and wave. The one exception is the Black Dog base (next
section): once the enemy recycler exists, aiCore's base brain runs on the same team for the base's own production,
and the native AIP (`SetAIP`) runs only when that base was released. Host/authority only: the first Update after the
session is ready calls `EnableCombatOnly` and `BootstrapCombatOnly(5)`, `AddObject` registers later units, and
`Update` runs `aiCore.UpdateCombatOnly()`. Guests run none of it. Human-occupied and non-local craft are skipped.
`UpdateCombatOnly` runs only the post-load finish, ordnance hooks, object-cache refresh, ordnance-threat and missile
tracking, the 60 s state cleanup, `Update` of combat-only teams, and `exu.UpdateCommandReplacements`. It skips
EnsureHumanTeams, UpdatePlayerRushAggression, SyncPilotPersonTracking, SyncNativeTactics, InstallNativeTargetScoring
and the global depot/offense managers, so human teams are never registered and no craft gets orders from aiCore. The
cache still holds every team's objects (`BootstrapCombatOnly` and `AddObject` call `TrackWorldObject`) so target lookups
see the human team. Pilot specials stay on: team-5 pilot persons can be retasked by sniping and craft stealing.
Dynamic mass is applied to team-5 craft by `AddSpecialObject`, and `FinishPostLoad` applies it to all craft after a
load. `Load` re-enables the mode only on the authority. `Save()` returns aiCore's data as a new trailing value; a save
without it loads and enables the mode on its first Update.

## Black Dog base

A player's tip: for most of the mission the Black Dogs have no base, only the recycler (`M.killme`, built at
`spawn7` with the 70 s APC strike) and its two guard tanks, until wave 3 loads `crns5.aip`. The
`-- CR Black Dog base` region gives them a small one, run by aiCore. All of it is in `Scripts/misns5cr.lua` (no new
shipped file); the plan is the literal table `BD.plan`.

What the base does, in order:

1. On the first authority Update with a live enemy recycler: team 5 becomes Black Dog for aiCore
   (`team.faction = BDOG`), the base flags go on (`manageBase`, `manageFactories`, `manageConstructor`, `autoManage`,
   `resourceBoost`; `autoBuild`, `manageTacticalOrders` and paratroopers stay off), the plan is set and locked, the
   recycler is sent to the geyser `eggeizr15_geyser`, and the team gets 30 pilots (the stock final-phase amount).
2. The script supplies one constructor (`bvcnst`) at `spawn7`, only while no human is within the runtime's safe
   radius (460 m). A lost constructor is replaced after 180 s, at most twice.
3. When the recycler has deployed, the team gets 30 scrap once. After that its income is its own scavengers plus
   aiCore's resource boost (about 20 scrap and 5 pilots every two minutes, scaled by difficulty).
4. Recycler slots, in order: 2 scavengers (`bvscav`), the factory (`bvmuf`), 2 turrets (`bvturr`). The factory is
   sent to the second geyser `cr_bd_geyser` and keeps 1 tank (`bvtank`) and 1 rocket tank (`bvrckt`).
5. The constructor raises a power plant (`bbspow`, at `cr_bd_power`) and then two gun towers (`bbtowe`, at
   `cr_bd_tower1` south and `cr_bd_tower2` west). aiCore refuses a tower without power in range, so the power plant is
   planned first and the towers sit 139 m and 81 m from it (range 200 m).
6. Final phase (wave 3): with the base running, `SetAIP("misns5.aip")` goes to the base brain instead of the native
   planner (one brain per team). It adds 3 turrets and 2 razors (`bvraz`) to the recycler and 2 tanks and 1 rocket
   tank to the factory. The script's own two final-phase scavengers join the base. The full base is then 2 + 2
   scavengers, 5 turrets, 2 towers, and a pool of up to 3 tanks, 2 rocket tanks and 2 razors.

aiCore replaces a lost unit or building of a slot (buildings after its rebuild cool-down). Units of the pool are
aiCore's to order (defend the base, or attack in squads when it judges the pool strong enough).

Ownership (who orders what) is decided in `AddObject` by `BD.Claim`: the base takes team-5 craft and buildings within
400 m of the recycler that appear outside the script's own Update (what the recycler, factory and constructor make),
its own constructor, and any `bvscav` near the recycler. Everything else on team 5 (waves, the early ladder, the
guard tanks, patrols, the recycler itself) stays combat-only, so the script's orders are never overridden.

Why the plan names ODFs and supplies the constructor: `ODF/bvrecy.odf` builds `avcnst` and `bvraz`, not the `bvcnst`
and `bvfigh` that aiCore's Black Dog unit table names, and only `bvcnst` builds the `bb*` buildings. So the plan is an
empty locked `SetMaintainList` plus explicit `AddUnitToBuildList` slots (no constructor, armory or scout slot), and
`autoBuild` is off so aiCore never queues its own.

Unchanged: objectives, win (the recycler dies in the final phase) and loss, waves, the early ladder, scaling, and
co-op (authority only; guests run none of it). The base adds no objective and no HUD text.

Fallbacks:

- Final phase with the recycler not deployed (it never reached the geyser): the base is released (`M.cr_base = -1`,
  base flags off) and the native `crns5.aip` loads as before.
- A save made before this change: the map in the save has no `cr_bd_geyser` and no `cr_bd_*` paths. The base is still
  set up on the first Update, without a factory slot and without buildings (scavengers and turrets only). A save
  already in the final phase keeps the native planner.
- `BD.plan.enabled = false` turns the whole thing off.

State: `M.cr_base` (nil not set up, 1 set up, 2 starter scrap granted, -1 released), `M.cr_base_final`,
`M.cr_base_cnst`, `M.cr_base_cnst_n`, `M.cr_base_cnst_at`. aiCore saves the lists, config and plans with the team.

Map: `Tools/MissionBuild/Add-Misns5BlackDogBase.py` added `cr_bd_geyser` (a copy of the `eggeizr15_geyser` object,
about 85 m north-west of it) and the three one-point paths to `Missions/misns5cr.bzn`; `--check` verifies them. The four
spots are on the flat basin floor (height 5.0, checked against `misns5.hg2` with aiCore's own placement limits,
not seen in game).

Tests: `Tools/MissionTests/Test-Misns5Coop.lua` (the mission's side, stand-in aiCore) and
`Tools/RuntimeTests/Test-AiCoreMisns5Base.lua` (the same region against the real aiCore with the repo's ODFs, a
mock engine building what is ordered). PDA "Enemy AI = Classic" does not apply here: this mission's combat block is
inline and never read that setting.

## Weather (Titan)

`weather = { module = "CRTitanWeather", sites = "CRTitanSitesS5", ops = { "TitanState", "TitanRoll" },
startLevel = 1 (Still), targetLevel = 2 (Hazy) }`. A missing module or sites file disables weather, never the
mission. Beats (authority only, once each, saved in `M.crcca`):

| Beat | Trigger | Target |
| --- | --- | --- |
| Hazy | the opening ends and the commander walker is out (`defender`) | 2 Hazy |
| Drizzle | the APC strike is launched (`h1`) | 3 Drizzle |
| Shroud | the final phase opens (`last_phase`, wave 3, enemy recycler + intelligence) | 4 Shroud |
| Easing | victory | 2 Hazy |

## Live-test checklist (not covered by the mocks)

1. Host + 1-3 guests: the opening shot plays for all, no skip, objectives appear for all together.
2. `crns5.aip` (stock `misns5.aip` with Black Dog build and building-match entries) actually builds and sends Black Dog units for team 5.
3. The commander walker, chaff fighters and waves route to the player recycler; guests never see double orders.
4. APC strike and waves arrive from `spawn5`/`spawn6` (not from inside the base); with 4 players they bring
   2 extra units; the live cap does not stall late waves.
5. The marked intelligence pod and enemy recycler are visible on every HUD; killing the recycler in the final phase
   ends the mission for everyone with `misns5w1.des`; losing the recycler gives `misns5l1.des`.
6. Titan drizzle/shroud reach guests; a mid-mission save/load keeps the beats (no replay) and the pending strike.
7. Offline play: opening skippable, all waves and the win/loss unchanged from the faithful mission.

Black Dog base (none of it has been seen in game):

8. After the APC strike, the enemy recycler drives from `spawn7` to its geyser and deploys (about 45 m). If it does
   not, nothing else below happens and the final phase falls back to `crns5.aip`.
9. Team 5 can hold scrap and pilots once deployed, and the recycler builds two scavengers, then the factory, then
   two turrets. The scavengers collect scrap.
10. The new geyser `cr_bd_geyser` shows in the map and the factory deploys on it.
11. The constructor arrives at `spawn7`, raises the power plant and then both gun towers on clear ground, and the
    towers are powered and fire.
12. The factory keeps one tank and one rocket tank; they defend or attack sensibly, and the two guard tanks and the
    waves still behave as before.
13. Final phase: three more turrets, two razors, two tanks and a rocket tank appear over time; killing the recycler
    still wins. Difficulty feels right on Easy and Hard.
14. Co-op: guests see the same base, with no doubled units or orders.
15. Save and load mid-base: production continues, nothing is built twice. An old save from before the base loads
    and plays.
