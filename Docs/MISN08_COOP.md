# Mission 08 offline and co-op

A Nasty Surprise shares `misn08.bzn` / `misn08.lua` between the campaign mission (`crcampgn.ini`)
and the strategy listing `CR: A Nasty Surprise Coop`. Use matching CR, EXU and OpenShim builds. Host
on team 1, with guests on distinct teams 2-4; select an NSDF tank, scout, light tank, rocket tank,
or bomber and start together. Late join/rejoin requires a restart. Host departure ends the mission.

Starting choices follow [the co-op production progression](COOP_STARTING_UNITS.md).

## Map

`Tools/MissionBuild/Build-CoopMap.py --mission misn08` (see its entry) rebuilt `Missions/misn08.bzn` from the
Battlezone 1.5 original (class `Misn08Mission`) as for misn06/07: class
`MultSTMission`, the 16 authored CCA objects on team 5 (`perceivedTeam 5`),
four zero-motion `pspwn_1` team starts (`coop_spawn1`-`4`) 25 m apart at the
authored start, unsmoothed terrain. The Colorado (`avrecy`, label `colorado`)
sat on team 3, a guest team in co-op; it is now team 7 (the support team,
allied with every human and hostile to the CCA) perceived as NSDF (1). No object
stays on teams 2-4. The unknown ships are `svwalk` walkers: `sovgech1`/`2` on
the map plus the third walker the script spawns at `gech_spawn`.

## Mission ownership

The Utah (`avrecycle`, an `avrec8`), the navs and the objective buildings stay
on team 1 / neutral. CCA units, the walkers, the strike force and the APC use
team 5; `SetAIControl`, `SetAIP("misn08*.aip", 5)`, `SetScrap(5, 40)` and
`SetPilot(5, 40)` target it. The DLL's `SetScrap(1, 30)` becomes each human
team's starting scrap, with native capacity reserved first (as in misn05-07).
The AIPs are the stock files from `bzone.zfs` (authored for team 2).

Only the campaign leader runs AI, spawns, orders, timers and the win/loss
gates; the co-op preamble returns for guests before the mission body.
Objectives, markers, dialogue (the first line of a block plays and the rest
queue), removals and results go to every peer through the ordered, acknowledged
E/A event stream. Map-object markers travel by map label and each guest's wait
for a late replica is bounded on its own clock (the #186 pattern; the adapter
is a self-contained block so a newer version drops in). C carries camera
snapshots; misn08 has no film, so none is sent. Respawns rally at the Utah
(`avrecycle`).

## Co-op rule table

| DLL test | Co-op rule |
|---|---|
| Colorado attack waits while the player is > 400 m from `cam5` | no player within 400 m of `cam5` |
| Impatient-player acceleration (< 700 m of `cam5`) and the patrol ambush `Attack(patrol, user)` | any player; each patrol attacks its nearest player |
| Early walker discovery (< 400 m), stumbling onto the other walker (< 100 m) | any player |
| Relic (`hbcerb`) found (< 70 m) | any player; victory needs the CCA base dead as in the DLL |
| `IsInfo("hbblde"/"hbbldf")` | selection is local UI state: guests relay the two prefixes (`I`) and the leader honours a report for 1 s |
| `CountUnitsNearObject(..., team 1, ...)` for the AIP choice | summed over every human team |
| `AddObject` (no team filter) | marked filter: factory (`avmu8`) and gun towers (`abtowe`) from human teams, the APC (`svapc`) from team 5 |
| Utah (`avrecycle`) lost | the DLL fails everyone, as before; exhausting the five-life respawn service (`COOP_RESPAWN.md`) also fails everyone |
| Back-to-back `AudioMessage` (0802+0804, 0818+0826) | `Play` then `Queue` |

## Restored and changed behavior

All of it sits between `-- CR ... >>` / `<<` marker lines; the source parity test
strips them and proves the DLL body is otherwise unchanged.

* **The Colorado base** (`CR Colorado base`). The Colorado is allied from the start
  (team 7, allied with every human, perceived NSDF) and the leader gives it a small
  escort (two `avtank`, one `avfigh`, spawned within 60 m) and a modest base of
  Lua-built objects: after 15 s an `avscav`, after 40 s an `avmuf` that is
  `Deploy`ed, after 70 s and 100 s an `avturr` turret each (turrets suit the hilly ground better than gun towers), and from 90 s the factory
  produces `avapc` every 40 s up to three alive (the mission VO has the Colorado's
  APCs leading the assault on the gun tower, so APCs are its only production). Every
  build is charged to team-7 scrap (60 at the start; the ODFs' `scrapCost`) and the
  whole base is exactly 10 objects. Production stops when the CCA attack begins.
  *Route:* Lua on the leader, not an AIP. No evidence in this repository shows that
  a non-slot team's strategic AI executes an AIP in `MultSTMission` (the existing
  `SetAIP(..., 5)` calls are equally unverified), `SetAIControl` is startup-only and
  crash-prone, and CR ships no AIP of its own (all come from `bzone.zfs`; there is no
  convention for authoring one). A timed build list is deterministic, capped and
  testable, and follows the misn07 `svtnk7` production. If a live run shows team 7
  can run an AIP, an AIP could replace the builds without touching the massacre.
* **The Colorado massacre** (`CR Colorado massacre`). The whole Colorado force falls. The DLL cuts the radio
  scene with `Damage(colorado, 20000)`. Now walker 3 (spawned 106 m from the
  Colorado and ordered onto it) and the CCA strike units (the fighter and light
  tank the DLL spawns; the fighter's handle was lost to a retained source quirk
  and is kept) attack it. The DLL's heal (+500 hp/s) protects the Colorado until
  the scripted `kill_colorado` moment, then stops, and the attackers finish it
  on screen. The orders are refreshed every 10 s and, once the Colorado is
  dead, retarget the nearest surviving piece of its base. When the heal stops, a
  base that big earns extra CCA strike units (up to four alternating `svtank` /
  `svfigh`, team 5) spawned at `gech_spawn` on the walker's approach so they arrive
  within seconds. The old `Damage` call remains as a fallback for the Colorado only,
  run only if it is still alive 120 s after the heal stopped; 150 s after the heal
  stopped anything of the Colorado's force still alive is swept with `Damage` so
  the story beat holds. The rest of the timeline (nav removal, 0805, the CCA recycler/AIP) continues from
  the Colorado's death; the strike units resume the DLL's order to the Drop Zone once
  the whole force is gone. 0824 (Collins: stay clear of the Colorado) plays
  once for the first player who either trips the impatient-player test (< 700 m
  before the attack) or comes within 400 m of the Colorado during it.
* **Walker 3 to the base** (`CR restored walker content`). The DLL's disabled
  block: after the CCA recycler spawns, when walker 3 passes within 30 m of
  `stop_geyser2` it is sent along `gech_path2` again and `gech3_there_time` is
  armed 97 s out, so the base-arrival block sends it at the Utah like walkers 1
  and 2. Fallback: 150 s after the recycler spawn it advances anyway.
* **0816 "pull out"**: the second disabled block. Once a walker has been found
  or has reached its trigger, any player within 75 m of walker 1, 2 or 3 plays
  it once (shared with the popper warning).
* **CCA walker production** (`CR CCA walkers`). After the CCA recycler spawn (walker
  3 heading for the base), the leader builds ordinary `svwalk` (two `gblast` cannons
  and a `gpopgun`; `svmuf.odf` already lists it) at the CCA factory (`svmuf`): the
  first 60 s later, then one per 150 s, charged 12 team-5 scrap each (a retry every
  15 s without scrap), at most 1 alive solo +1 per extra human team (max 3), each
  ordered onto the Utah (else the nearest player). Production stops when that factory
  or the CCA base (recycler and factory) is destroyed.
* **CCA wave ladder** (`CR CCA wave ladder`, a CR addition, not cut content). The idea
  came from a Workshop remake of this mission; the code is our own. After the CCA recycler
  spawn the leader builds escalating attack waves at `svmuf`: the first 120 s later, then
  every 160 s shrinking by 10 s per tier to a 120 s floor. Tiers (the last repeats):
  `svtank`+1 `svfigh`, `svtank`+2 `svfigh`, `svltnk`+2 `svtank`, `svhraz`+2 `svtank`,
  `svhraz`+3 `svtank`. The wave leader takes `gech_path1` / `gech_path2` alternately and the
  followers `Follow` it; after 90 s every 30 s each live wave unit is re-ordered to attack
  the Utah (waves 3, 6, 9... the player factory), else whichever is alive, else the nearest
  player (deterministic, no random). No scrap cost. A wave is skipped (retry 15 s) when it
  would push live wave units past the cap: 6 solo, +2 per extra human team, max 12.
  Spawning stops when the CCA factory or base falls. Set `CCA_WAVE_LADDER = false` at
  the top of `misn08cr.lua` to disable it.
* **Relic and Colorado heal** (`CR relic heal fix`). The DLL initializes
  `next_second` / `next_second2` to the 99999 "never" sentinel, so neither
  500 hp/s heal ever ran. Both are armed at `Start` (due immediately, then each
  second): the Colorado heal runs until the scripted fall, and the Cerberus
  relic heals for the whole mission so stray fire cannot destroy the objective.
  Healing a building at full health does nothing.
* **Utah lost**: the DLL plays 0421 ("We've lost the Recycler!"); the adapter
  substitutes 0823 (Collins's abort order) for every peer. 0825 is not used.

## Venus weather

`Scripts/CRVenusWeather.lua` (see `VENUS_WEATHER.md`) gives the mission its sulphurous
overcast, altitude-pooled fog, lightning storms, sulfur pools, volcano plumes and acid rain;
`Missions/misn08.trn` no longer carries the stock `[LightningBolt]` section, so the director
replaces stock lightning. misn08 uses the same wiring as misn07, inside
`-- CR Venus weather` regions (stripped by the parity test): `InitVenusWeather` on every peer
with `CRVenusSites08` (generated by `Tools/Terrain/Build-VenusSites.py misn08 --types 1`: 505
Liquid Sulphur cells in 3 pools, 23 vents, the playable box from `edge_path`; the stock map
has no Lightning Power generators and no named volcano vents), authority = offline or the
leader, the three Venus ops (`VenusState`, `VenusStrike`, `VenusErupt`) riding the ordered
presentation stream with the same 15 s event TTL and never waiting on a handle, `Update` on
every peer, `AnnounceState` once when the session is ready, `AddObject` forwarding and the
director's state saved with the mission. Offline play is the leader path with nothing sent.

Beats (leader/offline only, each once; guests follow `VenusState`):

1. Opening and the approach to the Colorado: calm, target level 2.
2. Level 3 when the scripted walker attacks begin (walker 3 attacking the Colorado, or the
   first base walkers setting off).
3. `ForceLevel(5, 60, 10)` when the Colorado's heal stops and the massacre begins.
4. Target level 3 once the CCA has its recycler and `svwalk` production runs.

The director never damages anything, so the Colorado fight and the walkers are unaffected
beyond knockback and brief radar scrambles near strikes.

## Dropship departure [CR addition, offline and co-op]

The mission opens with two NSDF dropships (`avdropo`, `CRDropIn`) already landed with their ramps down: one between the
Utah (`avrecycle`) and the construction rig (`avcnst0_constructionrig`), one by the `player0_hover` start. They carry
nothing and there is no camera, descent or cutscene. `Drop.PARKED` (a ship delay of minus the flight and ramp-open times)
has each ship already landed at `DropGo`, so the drop releases on the first update and the control lock is cleared in
the same frame. After `LIFT_AFTER` (6 s) each ship closes its ramps and lifts once no craft is within 45 m; every craft
counts as blocking when the landing sites are chosen, so the sites land at least 45 m clear. The door-open sound is not
played for a parked ship; the close and take-off sounds are.

The leader plans the ships on its first authority update, before the co-op bootstrap removes the `player0_hover`
placeholder (authored coordinates are the fallback), and advances them every frame; the stock opening (0800 and 0801
objectives) runs in the same frame and never waits. Guests apply the `DropShip` and `DropGo` ops through the presentation
stream and update their own copy each frame. Only a new mission starts the ships (`M.cr08dropPending`); a load never does.
`Tools/MissionTests/Test-Misn08DropLive.ps1` is the live check (not yet run).

## Focused checks

```sh
lua5.1 Tools/MissionTests/Test-Misn08.lua
lua5.1 Tools/MissionTests/Test-Misn08Coop.lua
lua5.1 Tools/MissionTests/Test-Misn08Presentation.lua
lua5.1 Tools/TexturesAndSky/Test-CRVenusWeather.lua Scripts
python Tools/MissionTests/Test-Misn08SourceParity.py
python Tools/MissionTests/Test-Misn08CoopContract.py
python Tools/MissionTests/Test-SetupMissionShell.py
python Tools/Validate-CampaignRepository.py
```

`Test-Misn08.lua` (125) is the offline host flow over the real CRCoop with one
player. `Test-Misn08Coop.lua` (312) runs the whole script in four peers plus an
offline peer over the E/A/C transport with a small damage model: startup and
teams, nav names reaching guests whose map handles arrive invalid, the massacre
(the Colorado dies after its heal stops, killed by an attacker, no scripted
damage), the fallback, the hold-off and 0824, walker 3 to the base, 0816 at
75 m, the heal fix, the 0823 failure, the any-player win gate in both orders,
the `IsInfo` relay, the team-filtered `AddObject`, the human-summed AIP
choice, the Colorado's escort and capped base (kinds, scrap, deployment), the whole
base falling to the attackers alone with extra strike units, the cleanup sweep
after a stalled strike, and walker production (delay, scrap, caps of 1/2/3, loss
replacement, no scrap, factory or base destroyed), and the Venus wiring (authority, ordered ops reaching guests, the three beats, save). `Test-Misn08Presentation.lua` (97) covers the adapter: label-aware cameras, label
markers with skewed guest clocks, late replicas, a vanished target, the
`IsInfo` relay and the 0421 substitution. The parity test pins
`References/Misn08Source/Misn08Mission.cpp` (the DLL source extracted from the
old Lua archive comment) and lists each co-op substitution as an API-count delta.
These mocks do not qualify native wire serialization, AI navigation, weapon
damage or voice queuing.

## Not yet verified

No live run: Windows GOG two- and four-client co-op and the campaign
progression from MISSION7. Specifically unproven: how long the real walker and strike fighter need to
kill the Colorado once its heal stops (the mock uses invented damage rates;
the 120 s fallback is the net),
that `SetAIControl(5, true)` at startup enables the CCA strategic AI the way
the DLL's `AiMission` did for team 2, the AIPs' behavior on team 5, the
walker routes against real terrain (the 30 m `stop_geyser2` pass), the base's positions and terrain around the Colorado, whether `Deploy` on a
Lua-built `avmuf` works, whether a team-7 AIP would have run, the real effect of
the heal on the relic, and the `IsInfo` relay and label markers in a live
four-client session. The Venus sky, fog pooling, bolt look, storm pacing against the
massacre and the sulfur and vent placement on the misn08 terrain are judged live only
(see `VENUS_WEATHER.md`). Steam and Wine/Proton are unverified. The CCA wave ladder
(waves, flank paths, cap, pacing against the walkers) is mock-tested only: play it in game.
