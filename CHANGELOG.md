# Changelog

## 2026-12-29

- Enemy bases no longer build spare pilots that walk straight back into the Recycler. The Recycler is free for units instead.
- The AI knows that most vehicles need a pilot. With no pilots left it no longer waits on a tank it cannot build.
- AI pilots finish what they are doing before they go for a walk around the base.

## 2026-12-27

- Combat Training: an NSDF carrier hangs over the training ground, and a dropship flies between it and a landing pad beside a small outpost. Walk or drive aboard, ride up, look round the carrier and ride back down; the lesson waits for you. If you fall off, you are put back beside the pad. The ship has engine flames, dust and sound, and its engine pods swing back for the cruise and upright again to land.
- NSDF and Black Dog dropships in the campaign, single player and co-op: the engine pods point back in flight, swing upright for the landing and swing back again after take-off, and the legs fold away. In co-op, guests no longer see the ramps of a departing ship open and close again in the air.
- Combat Training: the old training ground and the plain next to it now meet in a natural crater rim instead of a straight trench.
- Turrets hit harder everywhere, yours and the enemy's: NSDF and Black Dog turrets do twice the damage, Soviet turrets one and a half times, and CRA turrets, which have the least health, two and a half times. Fire rate, range, ammunition and health are unchanged.
- Mission 16 (Strike at the Heart): the short camera shot of arriving CCA reinforcements is back. It plays 2 seconds after each group arrives, unless a player has Furies close by. In co-op, every player sees it.
- Skirmish, Dynamic AI: the AI now fights in squads. Three or more of its units form a squad that attacks or defends together, sometimes from the flank or from two sides, and badly damaged units pull back to a repair depot if it has one. The AI's build plan still decides what is built and commands the units that are in no squad.
- AI: minefields and new turrets follow the base when its Recycler deploys somewhere else. Enemy units no longer pick a minelayer first as if it were a mine. A unit that a script holds back joins the AI when it is released.
- Mission 2B: the first Soviet patrol uses the same combat behaviour as the enemies that come after it.
- Wingmen that follow you and get stuck on the way are now helped free in most NSDF campaign missions, and in CCA missions 5 and 6. They are pushed, never teleported.
- Hard and Very Hard: enemy pilots that eject snipe you from cover and steal empty craft, in the NSDF campaign and in CCA missions 5 and 6. On the lower difficulties they behave as before.

## 2026-12-26

- The Fury and the Fury Tank have new HD models that follow the original ships closely: same outline, same markings and lights in the same places, with sharper detail.
- Mission 6 (Escape from Mars): the Lincoln in the orbit scene is a new, much larger carrier, one kilometre long. The Soviet cruisers' fire and the explosions have their proper colours, and the ship is lit. In co-op, every player now sees the scene; guests used to see the ships float in the Mars haze. Skipping it no longer leaves the host under a black sky.

## 2026-12-25

- Walk-in buildings: 24 stock buildings have an open door and a furnished room, among them the barracks, cafeterias, command towers, supply depots, field headquarters and hangars of all four sides. The Soviet command tower is taller and can be climbed to its cab. Hangar doors open and close on their own.
- The Soviet launch pad has a control room over the deck, reached by the stairs at its back.
- Mission 3: the original communications tower stands by the launch pad.
- Re-pinned OpenShim to 1.0.0.103. Buildings of the launch pad's class can play their own animation now; most of the other changes are fixes for crashes and stock bugs.
- Cockpits: the instruments of the rebuilt cabins move and show your own ship: hull, ammunition, speed, engine heat, selected hardpoints and weapon types, target lock and radar contacts, with warning lights when hull or ammunition runs low. Enemies appear on the scope only when the ship's radar could see them. When the hull is failing they flicker, black out, soot over and spark together with the rest of the cabin. On OpenGL the instruments stay dark.
- Cockpits: the NSDF and Black Dog turret guns now reach into view at the left, so you see them fire and kick.

## 2026-12-24

- Pilot Mode: with the mode off, the mission's own AI settings are no longer reverted every frame, and your auto repair setting survives switching the mode on and off.
- Settings: Reset to defaults now applies the auto repair setting at once. Rainbow headlight, the greeting and building auto-repair keep working with the PDA closed, and keys pressed while it is closed no longer replay when it opens.
- AI: allied Recyclers no longer attract its minefields, and enemy Constructors get their intended target priority.
- Co-op: pings, shared targets and teammate markers clear correctly when two players mark the same unit, when markers are switched off and when a player leaves. A unit that was handed over can be handed back.
- CRA campaign: in mission 7, changing craft lifts the disguise again. Mission 8's Base nav point is named for co-op guests too. The storm beats of CRA mission 5 and Black Dog mission 9 strike with lightning.
- Mission 17: waterfall, vent and quake sounds fade with distance instead of playing at full volume everywhere, and the fire vents of fallen converter parts appear.
- Mars: an arriving dust front really raises the storm. Moving vehicles shed their dust coat.
- Missions 14 and 15: loading a save no longer resets the weather.
- Mission 4: F6 and F7 no longer trigger developer checks.
- Skirmish fog now ends at the map's view distance.
- Skirmish, Advanced AI: it builds tanks again when its plan also lists many scouts. Before, the waiting scouts could fill every place and leave the Factory idle.
- Strategy Simulator (Skirmish, needs an OpenShim that lists the mode): the AI now only knows what its own units have seen. Its squads drive in formation behind a leader, large ones send a group around the flank, and it drops four APCs of soldiers on your army or your base when you are not near. It holds its silos with turrets, builds barracks, supply depots and hangars beside them at the front, buys RED Field or Phantom VIR against missiles, uses Thumpers and flares, and its commander buys better weapons.
- Combat Training: the drones wear their training paint.
- Cockpit rain, and building light pulses, no longer stick or go missing after a weather or mission change.
- Setup: the campaign waits for an update OpenShim has already prepared, keeps a newer build with the same version number, and no longer asks you to run OpenShimSetup after it has repaired a support file itself.

## 2026-12-23

- 28 more units have their own cockpit, built from the same parts as their faction's tanks: the rocket tanks, howitzers, turrets, APCs, tugs, minelayers, scavengers and repair units that did not have one yet, and the Soviet Fury. Where the hull is in view from the pilot's seat, you now see the real one.
- Sitting in a CRA howitzer no longer turns the view upside down until it deploys, and the NSDF and Black Dog repair units no longer start with the view facing backwards.
- The NSDF campaign starts with Red Arrival again. The "Lunar Proving Grounds" tutorial is out of the campaign: its ships could not be boarded and its objectives window was empty. Basic Training is still in Instant Action.
- New Instant Action mission, Combat Training: all four NSDF trainings in one. Drive, jump, shoot, duel paintball drones, steal a Soviet tank, then command a turret, a Recycler, wingmen and a Factory, and build and defend a powered base. It replaces the broken "Lunar Proving Grounds" tutorial, whose files are gone.
- Basic Training: if you lose your Scout, you can board the replacement. Before, it arrived with a pilot already inside. The instructions now say how to board a ship: walk into it. They used to tell you to press H.
- Re-pinned OpenShim to release 1.0.0.101. The mixed-selection command menu, smart Repair/Reload and Area Select are off in multiplayer (co-op maps aside) and on BZP maps, like Remote Target and Build at Nav.
- Re-pinned OpenShim to release 1.0.0.100. Remote Target (Shift+T, B) and Build at Nav work in single player and on co-op maps only, and stay off on BZP maps, so BZP's own versions of them work again.
- Re-pinned OpenShim to release 1.0.0.99. In Skirmish the AI's scavengers keep working when no scrap is in sight, you start at your own base with a sniper rifle on foot, and the map list shows strategy maps only. Fixed a crash at startup when two enabled mods use the same material name. Interactive ground fog takes the color of the map's own fog.
- The NSDF and CCA cockpits have modelled instrument panels: real dials, switches, lit keys and scopes instead of stretched pictures.
- Golem and Yeren cockpits: the cabin sits level with your view, so you no longer look down into the console, and the blurry patch between the two consoles is gone.
- Mortars, MDM mortars and rocket bombs do the original game's blast damage again (200, was 50), so a near miss kills infantry the way it used to.
- Howitzers, splinters and the RAVE gun do the original blast damage again too (200, was 50), and a howitzer shell's own damage is back to 250 (was 62.5).
- Soviet soldiers have the original game's 250 health again (was 312).
- Skirmish: the AI's Day Wreckers can be turned off with the AI WRECKERS row on the Skirmish screen (`[Skirmish] AiWreckers = 0` in openshim.ini).
- AI constructors no longer keep driving at a building site they gave up on. In Skirmish one could push against a cliff for the rest of the game while the AI sat on full scrap and built nothing more.
- Moon missions: dust and glow no longer shorten your radar range. The Moon has no weather.
- Eagle's Nest 1: the transports no longer drive into the cafeteria when the evacuation starts. Their route began right beside it and ran through a storage building.
- Eagle's Nest 1: the last building the Soviets attack in the ending is now a solar generator instead of a wind generator.
- On foot, the rifle in your hands points at the crosshair, where the shots go. Before, all four pilots held it turned 8 to 11 degrees to the left, and more while running.
- On foot with a wide field of view (FOV 100), you no longer see the open end of the left sleeve on any of the four pilots. The sleeve also no longer looks wrung at the elbow.
- The Soviet rocket in the Mars mission has new textures, closer to the original artwork: dense hull plating with hatches, vents and rivets, wear and soot, and glowing amber and red lamps.
- The Mars picture for Escape from Mars and the Europa picture for Total Destruction are redone in high resolution with the Redux models: the Soviet rocket lifting off its pad, and a frozen Soviet pilot in the ice.
- The Soviet victory picture for Precious Cargo is redone in high resolution with the Redux models: ranks of soldiers under a walker, with columns of fighters and tanks on both sides.

## 2026-12-22

- Re-pinned OpenShim to release v1.0.0.98 (113ab73bd) and EXU to main (8c67416). This also brings in everything from OpenShim 1.0.0.96 and 1.0.0.97; the last Workshop build had 1.0.0.95.
- Damaged units no longer waste time re-copying their cockpit glass material every two seconds. Nothing looks different.
- Fixed two rare crashes while the game starts, a rare hang at startup when GOG Galaxy drops its connection, and a crash when you close the game in its first few seconds (OpenShim).
- Fixed crashes: after loading a save on some Instant Action maps, when an AI follower has no weapon, when a scavenger with nowhere to go meets an enemy, and with more than 32 objective markers.
- Restart keeps your campaign, and the AutoSave and QuickSave load buttons open the right one. The DX11 picture is no longer stretched after Alt-Tab. The sun is no longer deleted and rebuilt during fights.
- Co-op: everyone sees each player's own ship and pilot paint, build effects on the host's Recyclers and Factories, and deployed turrets that hold still. Lobby Player Lives applies to every player.
- New OpenShim options, most of them off by default: Ship Customization, a 1.5 style HUD, Photo Mode, subtitles and other accessibility settings, graphics presets, HDR output and TAA, controller settings, and an extended unit and building cap.
- Combat Training: the prompts name your own keys if you changed the controls. They always named the default keys.
- The Fury has a new high-detail model: its bones, eyes and glowing slits are now real shapes instead of paint. Every enemy Fury in the NSDF missions uses it. It flies, shoots and takes damage as before.
- The Fury Tank, the wide disc-shaped Fury with the eye on a stalk, has a new high-detail model too. Its shape, lights and stats stay the same.
- The Fury Fighter has a new high-detail model as well, with the same swept outline. Its wings, fin and claws now bend as it flies and turns. Its two guns fire from the glowing eyes in the hull instead of from cannons on the wings. Speed, health and weapons stay the same.
- The Io picture for Bring it Home is a new high-resolution render of the original scene, made with the Redux models.
- The Moon picture in the NSDF campaign is redone the same way, with Redux APCs and soldiers.
- The Venus picture for Wrangling the Fleeing Herd is redone too: a Soviet walker coming out of the fog.
- Winning Close Target Wrecky, the first Black Dog mission, now shows a new picture: Black Dog Razors chasing Soviet troopers on Titan.
- The victory picture for Punishing the Black Dogs is redone in high resolution with the Redux models: Soviet Razors, a tank and Furies over a fallen Black Dog flag.

## 2026-12-21

- The stairs inside the Hephaestus transport are solid: pilots can walk up them to the cockpit instead of sinking in and getting stuck. The floor now continues past both sides of the stairs, where there was a pit. The doorway into the cockpit no longer catches pilots who are slightly off centre.
- Pilots have weapon handling sounds in first person: switching to the plasma or sniper rifle, working the sniper's charging handle after a shot (NSDF and Black Dog), and inspecting the weapon (needs the matching OpenShim).
- Pilot rifles kick differently on every shot, ride lower while you run, and turn in the hands when you switch weapon. Running and strafing no longer swing the rifle across the view (needs the matching OpenShim).
- Pilots grip their rifles properly: fingers close around the pistol grip and handguard, and hands no longer pass through the rifle when they work the charging handle, switch weapon, kneel or inspect.
- Inspecting a weapon no longer pulls the pilot's hands off the rifle.
- The Chinese pilot has its own body, armour and rifle, from the CRA Pilot Redux mod, instead of a recoloured Soviet pilot. It works the rifle's charging handle when it kneels to snipe.
- The Soviet pilot has real gloved hands with fingers in first person.

## 2026-12-17

- PDA Options: removed Star Twinkle. It had no visible effect; stars look the same as with it off.

## 2026-12-15

- Scrap on the ground is now torn metal wreckage instead of small plain pyramids.
- The Comet relic (`obcmmi`) has a working model, restored from the N64 version of the game. The stock model never loaded. No mission places it yet.
- Running water on Achilles (CR missions 17 and 18) and in the benchmark: streams now follow the valley floors with banks cut by the terrain, flow downhill with clear shallow edges, and break into white water on steep runs. Most of mission 18's old streams were buried under the ground.
- Waterfalls on CR missions 17 and 18: water drops 100 to 160 m down a cliff over rock ledges, with spray at the foot. Streams now begin as a trickle among boulders instead of at full width out of a hillside.
- With OpenShim's optional screen-space reflections on, dark grass no longer shines as if wet. Water and Titan methane still reflect (needs the matching OpenShim).

## 2026-12-14

- CCA mission 5 (Controlling the High Ground): the Black Dogs now build a small base around their recycler instead of leaving it alone with two tanks. They deploy on the geyser, run scavengers, put up a factory, turrets, a power plant and two gun towers, and keep a few tanks of their own; the final phase adds more. Run by aiCore. Not tested in game yet: covered by automated tests only, so placement, pathing and difficulty still need a live run.

## 2026-12-13 (second update)

- Re-pinned OpenShim to 1.0.0.95 (af0309bf8); EXU and bzfile unchanged.
- About fifteen rare crash and race fixes in OpenShim: hook install order, D3D11 context lifetime, Native UI widget heap, lobby Ban buttons, adapter enumeration, null audio messages, network log shutdown. Also a rare crash while loading a mission, caused by a Windows DirectInput bug that corrupts memory when a USB device such as a headset stops responding (#1462).
- Co-op: the host's gameplay fixes now run on guests even when a guest has them off, and turbo no longer sticks after replaying a map.
- Options: Sun Glare works when an old DisableSunFlashbang key is set, Radar Size returns to Stock, and rows show the right default. The Steam tunnel is cleared when switching to LAN or another server.

## 2026-12-13

- Re-pinned OpenShim to 1.0.0.94 (6fb7c4c1f) and EXU 1.3.7 / bzfile to current main.
- Co-op: guests can order the host's units (F4-F7, as in BZP), see the host's scrap and pilots, and build on the host's factories when the host allows it in the PDA. Shared targets and markers, PDA menu sounds, and an overlay banner (e.g. "Last life") instead of sprite text.
- Fixed a startup crash (eip=0) where a hook could run before its original function was set (#1396), and a crash reading debris-mesh data near the end of a memory page (#1392).
- CCA mission 1: the dropship no longer lands on the stock turrets. Eagle's Nest 1: the evacuation waits for the wave-4 APC and the ambush wing goes into the base.

## 2026-12-12

- Titan missions no longer show two Saturns: the stock Saturn sprite drew behind CR's own hazy Saturn.

## 2026-12-10

- Re-pinned OpenShim to release v1.0.0.91 and EXU to 1.3.6. Neither needs the Visual C++ redistributable any more: without it, the game did not start after SETUP / REPAIR.
- Skirmish (OpenShim): a second AI as ally or enemy, a difficulty per AI, respawning while you still own a Recycler or Factory, a proper end screen with a debrief, safer spawns, and AI Recyclers that start at a geyser. Stock maps no longer pick up content from other installed mods.
- Skirmish AI (aiCore): every AI team runs aiCore at its own difficulty. It builds scavengers first, keeps its army when it changes strategy, forms squads instead of sending units one by one, varies its strategy, and uses its Armory for repairs, ammo and spy cameras. Campaign missions that use aiCore get the same fixes.
- Fixed a 30-60 ms freeze every few seconds when AI teams re-scored their goals.
- New HD outro movie for the NSDF campaign.
- Orange (CCA) and blood-red (Black Dog) engine flames now also work where CR's flame sprites are not loaded, such as stock-map skirmishes.

## 2026-12-09

- Re-pinned OpenShim to release v1.0.0.90 (ec12ddee1); 1.0.0.89 was skipped because its Skirmish hook made every CR mission fail to load. New: a Skirmish setup screen on Single Player (AI modes, build plans, map thumbnail, ship preview; workshop strategy maps without their own Lua), Modern RTS attack-move with squad formations, launcher salvo and shot variance, an opt-in GOG Workshop auto-downloader, a Run Benchmark button in Options, and OpenShim players marked in the lobby Player Status (off by default). Fixes: the world going blank after a DX11 GPU reset, Alt-Tab losing the applied resolution, a ChargeGun salvo crash, a MultG spawn crash, and the first mission load stalling while shaders compiled (they are now prepared on the title menu). Faster frames from GPU instancing of Enhanced passes and fewer per-frame checks.

## 2026-12-07

- Re-pinned OpenShim to release v1.0.0.88 (80d499930). Fixes: memory that grew on every mission load (CR's IBL shaders were compiled again and never freed), FXAA now runs after HDR tone mapping, the multiplayer LAN (no sign-in) screen not opening, single-player quicksave refused after visiting the multiplayer lobby, a DX9 crash when hosting multiplayer, terrain dust sliding with the camera, and frame hitches from repeated log lines or a model retried every frame. New since the last Workshop build (1.0.0.84): a single-player Game Speed option; DX11 Enhanced lighting and shadow upgrades with optional ambient occlusion, contact shadows, HDR and bloom, and Cinematic Look on a new Screen FX page; Phantom VIR and RED Field refraction; faster big battles (CPU and GPU-skinning work) and quicker mission reloads from an in-memory shader cache; a live HDR and Bloom toggle; career accuracy and sniper-kill stats; satellite view rings, terrain styles and orders; opt-in weapon range by the reticle, the 1.5 mission timer and a BZ2 control scheme; multiplayer match modifiers, team reordering, map favourites and filters, a CR Co-op filter and HD flags; opt-in renderer savings for big battles (distant animation rate, half-rate far shadows, no debris shadows, glow only on emissive meshes). EXU stays at 1.3.5 and bzfile at 1.1.0.

## 2026-12-06

- AI nav spam fixed: enemy fighters (svfigh, cvfigh and others carrying `gnavdrop`) no longer drop real nav beacons in every close fight. aiCore listed `gnavdrop` as a mine weapon and fired it whenever an enemy came within 40 m.
- AI missile decoys and RED Field now need a guided missile actually in flight at that unit. Before, any hit from a unit that merely carried a missile weapon (its cannon included) could trigger them. Without the EXU ordnance hooks the old loadout check stays as the fallback. The timed RED Field/Phantom/site-camera roll now also needs an enemy within 200 m. Not yet seen in game.

## 2026-12-03

- misn09 (Venus convoy): the mission now ends with a dropship extraction instead of a bare result screen. When the win triggers (Prescott's arrival or the relic at the factory), an NSDF dropship flies in beside the nearest human, lands and opens its ramp, and the objective tells everyone to board. Once every living human (craft, or pilot if ejected) is inside the hold, the ramp closes and the mission ends; it does not lift off. The ship is kept at full health while it waits and fails stay latched off once the win is called. Reuses the dropship models, timings and sounds of the other missions (`Scripts/CRExtract.lua`, new). Offline and co-op, Pilot Mode included. Not yet seen in game.
- Dropship descent, door and take-off sounds are now audible (played unattached, volume by distance to the ship; the engine dropped one-shots attached to an object more than 150 m from the camera).
- misn06: the mission now opens with a dropship landing like misn04 and misn05: one NSDF dropship brings in the undeployed Wyoming, a second lands the player (and every co-op player) with the two starting tanks, right after the briefing flyover of the 5th Platoon. Offline and co-op.
- misn08: two NSDF dropships now stand landed with their ramps open near the start (by the Utah and construction rig, and by the player start); a few seconds into the mission they close their ramps and fly away. There is no cutscene, descent or carried units, the controls are never locked for more than a frame, and the opening briefing and objectives run unchanged. Offline and co-op.
- misn07: the mission now opens inside a dropship, with no cutscene: you ride down in first person (controls locked) through turbulence that bucks the hull and shakes the screen, the ship lands, the ramp opens and your wingman, tank, armory and turrets deploy to their posts. Offline and co-op. Not yet seen in game.
- An Unexpected Connection (misn05): the mission now opens like misn04: one NSDF dropship brings in the Montana and armory, a second lands the player (and every co-op player). The briefing, AI and attack waves start once the ramp is down. Offline and co-op. Not yet seen in game.
- Re-pinned OpenShim to release v1.0.0.84 (f6e8485d7), including fixes for AI build stalls, moving constructors, save precision and locale parsing, UTF-8 Steam names, music recovery, and custom loading-screen titles. Version and bundled manifest now read 1.0.0.84. EXU remains at 1.3.5 and bzfile at 1.1.0.

- Loading screens: NSDF Mission 3 (The Relic Discovered) plays the stock `misn0435` retrospective again. The `misn0426` line, unused in stock, (the relic spewing out Latin, the Olympians of Icarus) now narrates the end-of-mission camera orbit of the Face, which runs slower to match it. Not yet heard in game.
- Eagle's Nest (misn03): the Recycler now packs up and follows the transports to the launch pad during the evacuation. It was sent an UNDEPLOY command the engine does not have, so it stayed deployed; it is now packed with `Deploy` (the deploy key, which packs a deployed craft). Not yet seen in game.
- The Relic Discovered (misn04): the CCA factory now keeps six combat units (tanks, fighters, a light tank) before its turrets, so the base AI fields its own attack, flank and pincer squads alongside the scripted waves. Its scrap boost starts after 150 s instead of 300 s. Not yet seen in game.
- The Ultimate Quake (misn18): the extraction cinematic is no longer a wall of fog. The camera pod moved from 330 m to 235 m from the Texas, inside the 250 m fog range, and the extraction uses its own storm preset with clearer air and thinner dust. The win line `misn1808` now plays at once instead of queueing behind a line still playing. Not yet seen in game.
- Audio fix: the engine loop sounds are renamed from `cr_snd_*_eN.wav` to short names (`crsrecy0`, `crcmine1`, `crfturr0` and so on). Redux keeps soundThrust, soundTurbo and soundFly in 16-byte buffers, so the old names were cut to 15 characters, the file was not found and the loops stayed silent. `Tools/Validate-CampaignRepository.py` now fails on any ODF soundThrust, soundTurbo or soundFly value over 15 characters.
- Audio (trial): the CRA minelayers (cvmine, cvminea) get their own engine loops (`cr_snd_cra_mine_e0/e1`) instead of sharing the CCA svmine pair; cvremp reuses the CRA recycler loop instead of the NSDF one; the Fury turret hvturr gets its own thrust and turbo loops (`cr_snd_fury_turr_e0/e1`), cut from the stock Fury (hvsav) sounds, pitched and filtered, not the CCA turret loops. Asset swap only, not tested in game.
- Audio (trial): 3 more engine loops and 7 more units off borrowed stock engine sounds. Same loop format as above, from the user's generated engine and hover takes. svhaula/svhaulb now use the svhaul loop, svartla/svarmp the svartl loop, cvminea the minelayer thrust and turbo loops. New `cr_snd_fury_raz_e0/_e1.wav` (crfraz Fury Fighter thrust and turbo) and `cr_snd_fury_sav_e0.wav` (savfury Infected Fury thrust). Steer, deploy and undeploy sounds are unchanged. Checked by log only; not yet heard in game.
- Audio (trial): 13 new seamless engine loops (`cr_snd_*_e0/_e1.wav`, 11025 Hz 8-bit mono, about -6 dB RMS, built by `Tools/Assets/Build-EngineLoops.py`) replace borrowed stock engine sounds: CCA recyclers (svrecy, svrecy8, svremp) and factories (svmuf, svmuf13, svmfs8), CCA svslf, svhaul, svartl, svsav, minelayers svmine and cvmine (thrust and turbo), CRA recyclers (cvrecy, cvrecya, cvrecyd, cvrecye), CRA heavy tanks (cvhtnk, cvhmpa, cvhmpb; thrust and turbo), CRA rocket tank cvrckt (thrust and turbo) and CRA factories (cvmuf, cvmufa, cvmufb, cvmufc, cvmump). Only ODFs that used the borrowed sound changed. Checked by log only; not yet heard in game.
- Tugs (avhaul/bvhaul/svhaul): a carried relic no longer sinks into the cockpit. The pickup animation pulled the cargo hardpoint 4.375 m toward the hull (the Soviet tug's distance), which put the relic's origin behind the pilot's eye; it now pulls 1.25 m (0.6 m on the CCA tug, whose stock pull-in had the same problem) and stops the cargo in front of the cockpit. Verified offline against the hull mesh; not yet seen in game.
- Tugs (avhaul/bvhaul/svhaul/cvhaul): picking up a relic no longer teleports it ~10 m into the tug's arms. The pickup animation now starts the relic on the ground where it lay and lifts it smoothly into the carry position (dropoff reverses it). Very large relics can still clip the hull.
- Audio: 13 stock sounds are replaced with declipped copies (same names, so they override the stock ones): `waspmsl`, `avhraze0`, `b_turbo`, `svtanke0`, `b_eng`, `a_turbo`, `gtagg00`, `avwalke0`, `svwalke0`, `cvtanke0`, `r_exp3`, `gmdmg00` (in `Assets/Sounds`) and the `misn1231` voice line (in `Assets/Audio`). The stock files had 10-27% of their samples at full scale, which crackled on engines, weapons and one voice line. They were repaired with a spline declip plus about -7 dB RMS. This is CR's own repair, not taken from the Workshop "Thunderbolt Engine Sound Fix" mod.
- PDA: new INTEL page (under MISSION) shows the current mission's briefing in single player and co-op, so co-op players, who only see the short multiplayer blurb, can read it too. It reads the briefing files the game already ships (`<mission>.des`, then `<mission>_2.des` to `_9.des`, with `<mission>_N.png` images) through stock `UseItem`, so there is one copy of the text. The page is listed only when the mission has a briefing. Left/Right turns briefing pages; Enter opens a large reader in the centre of the screen with the page image scaled to fit beside the text (above it on narrow screens) and Up/Down/PgUp/PgDn scrolling. Tab or Enter closes it, as does switching PDA page, X, the Escape menu or a cinematic. New `Scripts/CRIntel.lua` and `Materials/cr_intel.material`; `Tools/RuntimeTests/Test-CRIntel.lua` covers it. Not yet tested in game.
- Mod compatibility: CR's RequireFix helper is now loaded as `crreqfix`, so another enabled mod's older `RequireFix.lua` (ISDF Chronicles, Resurgence, EXU's Workshop copy) can no longer replace it. That replacement crashed mission start with "CRParticleTemplates.lua:47: attempt to call field 'getActiveModRoot'". `RequireFix.lua` stays as a one-line shim.
- Co-op: Enter no longer opens chat during play (re-pinned EXU to 8307c88, which fixes the key-binding anchor so `exu.SetChatOnEnter` takes effect; ` (backtick) and Ctrl+C still open chat). Closing chat with Enter no longer also toggles the selected PDA row, which made HOST MARKER blink back off. Verified in a 2-client co-op live test.
- misn06: the Hephaestus (and the Hercules relics) were invisible but still targetable under DirectX 11, which rejected their 1536x512 and 1024x341 screen textures and so dropped the whole mesh. `crviolscreen_d/_e/_N.dds` are now 1024x512 BC1 with full mips. Verified in game.
- Black Dog Recycler (bvrecy): the dog logo on the right-hand wall panel was upside down once the recycler deployed (the deploy clip swings that panel, which turned the painted logo 180 degrees). The logo in `bvrecy_D.dds` is now rotated 180 degrees in place (`Tools/UnitsAndBuildings/Fix-BvrecyLogo.py`); the other two logos, the mesh and the UVs are unchanged. Verified offline by rendering the shipped mesh in its deployed pose; not yet seen in game.
- PDA Options: removed Scavenger Assist (and its default-on at the two easiest difficulties). Its periodic re-order never ran for the player's team, and scavenger behaviour is moving into OpenShim's Smarter Scavengers (start scavenging as soon as built, switch to clearly closer scrap mid-trip). Until that ships, player scavengers behave as in stock. An old `ScavengerAssistEnabled=` line in the CR config is ignored.
- Re-pinned OpenShim to release v1.0.0.77 (5106dd7a3): OpenShim UI translated into six languages, smarter HUD fade and Ctrl+= HUD toggle, laser sight limited to cannon/rocket/mortar hardpoints, Options tidy-up, opt-in extended unit cap and group member list (single player), GPU-skinning scan and no-sign-in LAN readiness fixes. Version now reads 1.0.0.77. EXU and bzfile unchanged.
- Custom Campaign list: the four campaigns are now named "Campaign Reimagined: NSDF", "Campaign Reimagined: Black Dog", "Campaign Reimagined: Chinese (CRA)" and "Campaign Reimagined: Soviet (CCA)" (progress is unaffected: it is keyed by the mod folder). Each has its own thumbnail (`Tools/Assets/Make-CampaignThumbnails.py`) and a corrected description with its mission count and range. The first two briefings of each campaign end with a PDA tip (X opens the PDA; OPTIONS has Subtitles).
- PDA Options: new Interface toggles Dynamic Emissives (empty craft keep their lights lit and occupied craft pulse; one switch for the old Empty Craft Lights and Emissive Pulse) and Star Twinkle, both off by default and applied live. They are saved in the CR config (`DynamicEmissivesEnabled=`, `StarTwinkleEnabled=`) and no longer read from openshim.ini, except once to seed a first-time CR config from old `[Display]` values. Options now has two categories, Interface and Audio & Assistance, instead of four, so there are fewer pages to flip through. Not yet tested in game.
- Re-pinned OpenShim to release v1.0.0.76 (b7d05adc2): the mission-end HUD sprite crash fix, GPU hang and skinning fixes, cross-mission stale-state fixes, and the shipped Headlights = 1 default (new installs only). Version now reads 1.0.0.76. EXU and bzfile unchanged.
- Re-pinned OpenShim to 8d4243828 (still reports 1.0.0.75): the laser-sight reticle convergence stays on the crosshair ray and aims each muzzle at the reticle point, with short convergence ranges clamped; texture tiling capped at one tile per 4 m; fracture caps get an embedded burnt-machinery texture and open chunk boundary loops are capped; the sun is restored in the frame it is rebuilt; auto-group only groups craft (not powerups, pods or mines). EXU and bzfile unchanged.
- Re-pinned OpenShim to 0e1e9326b (still reports 1.0.0.75): opt-in soak telemetry for overnight test runs (`[Diagnostics] SoakTelemetry`, off by default): GPU-stall watchdog naming the render stage, main-loop stalls, lighting changes, heartbeats. Lets the overnight soak runner use the bundled DLL. No change for players. EXU and bzfile unchanged.
- Re-pinned OpenShim to c70a8c204 (still reports 1.0.0.75): terrain rebuilds after a GPU driver reset (it used to go flat for the rest of the mission); Ctrl+Home quick save and Ctrl+End quick load; producer rally points (V) and the HUD group strip; turret tanks take attack orders; optional laser sight (off by default, never in multiplayer); huge dynamic draws no longer crash on a full DynamicMain buffer; fixes from three bug-audit passes. EXU and bzfile unchanged.
- EXU 1.3.3 (8f62897): Lua callbacks `exu.TargetChanged`, `exu.PreGetIn` and `exu.PrePickupPowerup`; `exu.SetLaserSightMode`/`GetLaserSightMode` and `exu.AllowRallyPoints` for the OpenShim laser sight and co-op rally points; plants hidden from radar and untargetable, with a collision bump effect; hardened Lua-facing calls from a bug audit. The version now reads 1.3.3, so missions can tell this build from earlier 1.3.2 ones. OpenShim and bzfile unchanged.
- Dropship scenes (misn04, misns1, misn14, bd01, ch01 openings and the misn18 extraction): each dropship now has engine jets, a hot nozzle glow, a ground dust wash and an engine light on its real lift nozzles (avdrop/bvdrop 6 lift bells, svdrop 8 hover jets, cvdrop 4 leg rockets). They run at full thrust while it descends or climbs, spool down after touchdown and idle while the ramps fold. They are drawn on every peer and need the EXU particle API. Sizes, rates and colours are first guesses; not yet tested in game.
- Dropship openings: once an AI unit is off the ramp, its own AI drives it. It keeps any order the mission gave it at the landing (in Black Dog 1, the stock start paths) or is sent to its spot with a normal Goto. The script no longer turns it to face its spot or slides it there. Not yet tested in game.
- Re-pinned OpenShim to 5bc4f551d: multi-page briefings now actually install (their entry detours were always refused, so the feature had been off since it shipped). EXU and bzfile unchanged.
- Re-pinned OpenShim to 34ccf2415: DX11 multi-pass follow-ups (pass-0 ambient floor; multi-pass suppressed when a pass fails). EXU and bzfile unchanged.
- OpenShim 35513d5bc (still reports 1.0.0.75): shield towers push craft out of a radial bubble and ricochet ordnance; PRODMENU submenus come from ODFs by default and hide the "00" cost; AI no longer stalls building when a producer dies mid-build; DX11 skips shaderless passes instead of crashing and converts multi-pass fixed-function techniques per pass; scrap/gib/casing performance work (pool culling, prewarmed fracture pieces, opt-in scrap draw, shadow and glow distances, fog-distance cull); fracture handles single-GEO models. EXU 0d90f4d: `exu.IsPowered` for gun, comm and shield towers; the player control mask works in network sessions.
- misns8cr: Romeski's betrayal is now a short shared cutscene (about 11 s). The camera shows Romeski's tank and the SAV column, the SAVs turn 3 seconds in, and it cuts to the nearest infected SAV; the music dips and returns. The turned SAVs are a new Fury-blue "Infected Fury" (`savfury`: same stats as before, dark biomechanical hull with glowing cyan veins). Gameplay is unchanged. Offline and co-op; not yet tested in game.
- misns8cr: the CCA Recycler now uses a mission-only ODF (`svrecy8`) that builds the Fury factory (`savmf`)
  instead of the stock `svmuf`, so a rebuilt factory keeps making Fury tanks (`savtnk`). Not tested in game.
- Constructors (all four factions) get a buildable enemies-only Shield Tower (`abshtw`/`sbshtw`/`bbshtw`/`cbshtw`, 8 scrap) on a second build page: the first page keeps six buildings and adds "More" (the hangar and the shield tower). Needs OpenShim's producer build menus (`openshim_producer_build_menus.ini`, `Enabled=1`); without it, and for the AI, the stock seven-item list is unchanged.
- CCA 05 (misns5cr): enemy units now use aiCore's combat behaviour (special weapons, sniping, craft stealing) while the mission keeps all orders and waves. New reusable aiCore combat-only mode (`EnableCombatOnly`, `AddCombatObject`, `BootstrapCombatOnly`). Not tested in game.
- CCA 05 (misns5cr): early enemy pressure. Three Black Dog tanks patrol and a lone sniper holds an overlook from the start, and attacks reach your base at about 105 s (APC raid), 180 s (bombers), then on the Recycler at 300 s (bomber and deploying howitzer), 600 s and 900 s. Waves stop when the final phase begins. Not tested in game.
- bd12cr (Black Dog 12, offline and co-op): a shield or power unit's low-health warning plays again after the unit is repaired above 50 % and drops below 25 % once more. Not yet tested in game.
- misn08cr: the CCA also sends escalating attack waves (a tank or heavy leader plus fighters or tanks) down the two flank paths, 120 s after the CCA recycler spawns and then every 160 s shrinking to 120 s, until its factory or base falls; `CCA_WAVE_LADDER = false` turns it off. Offline and co-op; not tested in game.
- misns6cr: a howitzer is marked once when a human comes within 300 m of it, and reaching the command centre while a howitzer still stands sends a Black Dog squad (2 bvtank, 1 bvrckt, plus co-op extras) against the Recycler, once; both can be switched off in the script (`HOWITZER_MARKERS`, `ARTILLERY_BYPASS_PUNISH`). The idea comes from a Workshop remake. Offline and co-op; not tested in game.
- CR CCA mission 6 plays five more unused stock voice lines: a warning when you first close on the command centre's entrenched turrets, a call to advance when you reach the command centre, an alarm when the recycler drops below half health, a follow-up 10 s later if it still stands, and Karnov's warning when the recycler is lost (the mission now fails 11 s after the loss, not 2 s, so the line finishes).
- CR CCA mission 4 plays its unused stock warning that the convoy is too insecure after the first transport is lost.
- CR CCA mission 2 plays its unused stock warning about American units on the hill when wave 5 attacks the launch pad.
- CR NSDF mission 15: Collins's unused "Thank you, Corporal" line now closes the Tartarus warning.
- CR CCA mission 3 plays its unused stock warning that an American unit is coming your way when the patrol leaves by the second route, in place of the repeated first-route line.
- misns1cr (Venus) and Elysium weather: storm fog stays near the map's own fog (worst case about 14 m start / 68 m end, previously about 20 m of visibility); dense fog is now limited to low basin pools and fog-bank haze patches. misn2bcr: the first scout hunts once it reaches the end of its patrol path instead of waiting there.
- The Black Dog Recycler (bvrecy, bvrecya-bvrecye) sets `collisionRadius = 10.0` like avrecy (and stock bvrecya), so it no longer drives back and forth when it stops slightly off a geyser. Without it, the engine's goto arrival radius fell back to the mesh sphere and kept re-driving the craft past the geyser deploy window. Its reverse and strafe speeds also rise from 10 to 15 to match avrecy. Not yet tested in game (Black Dog mission 1 uses bvrecye).
- Cockpit rain: in a craft, rain is now drawn by a shader (on the F1 cockpit glass, and on a 6x4 grid of screen panels in the F2/F5 views or a craft without a glass submesh). Beads cling, then break loose and run with the airflow and gravity in the craft's frame: at speed the streaks fan out from where you are heading, when you stop they run down, and in acid rain they are yellow-green. This replaces the scrolling streak texture, where every streak moved up together. It needs EXU `SetMaterialShaderVector`; without it the old texture layers stay. On foot keeps the old texture layers. The cockpit damage shader (`CR_cockpit_damage-sm4.hlsl`) is now in the shipping lock, so it installs.
- OpenShim e7b20a9aa (still reports 1.0.0.75): on DX11, Options > Graphics > Full Screen offers No / Yes / Borderless (replacing the separate borderless row; DX9 keeps No / Yes); headlights get a Natural beam (`HeadlightBeam = Natural`) and a Headlight Reach row on the Lighting page, with defaults unchanged; pre-launch briefings can have up to nine pages (`<mission>_2.des` to `_9.des`), turned with the arrows or Left/Right and PgUp/PgDn.
- OpenShim 7c0a0b6d3 (still reports 1.0.0.75): DirectX 11 can run borderless fullscreen (`[Graphics] BorderlessFullscreen`, off by default) and Alt-Enter on DX11 no longer leaves a small borderless window; Emissive Pulse works on Enhanced DX11 again; transparent and fading objects on the DX11 fallback render like stock; Daywrecker seismic spires no longer stretch across the map; the sniper eject aim is fixed (single-player toggle); HD terrain paint shows concrete base pads on the Moon, Venus, Io, Europa and Titan; Options shows the release version; multiplayer hosts can allow any nation, `.tga` files pass the multiplayer mod check, and the free camera (GK9) is blocked in multiplayer; Steam players can skip the Rebellion launcher.
- EXU (4bc36d1): `exu.SetPlayerInputs` / `exu.ClearPlayerInputs` let a script drive the local player's controls.
- Cockpits: the CZar cabin is built on the eye's side instead of mirrored; the svfigh nacelle pods animate in view; the avfigh and bvraz scouts show their real nose through a notched sill; the avtank and bvtank front hull plates sit lower and flatter. Scouts get thruster housings under the engine flames.
- CCA and Black Dog jet flames are orange and blood red again, and higher-resolution sun, ping, puff, smoke, shockwave, plasma and flame sprites ship.
- CR Soviet (CCA) missions now field Black Dog units instead of NSDF ones.
- misns8cr: once the Black Dog base breaks, they counterattack your Recycler with Razors and light tanks, then a walker strike about 6 minutes later, while Soviet command sends three allied waves (fighters, tanks, walkers) to guard it. Offline and co-op; not yet tested in game.
- misns8cr: a Black Dog APC with one of your units within 120 m now attacks it and unloads its soldiers there, instead of only driving at your Recycler. Offline and co-op; not yet tested in game.
- CR Soviet (CCA) missions: enemy bases are Black Dog buildings too (map structures, the misns6 AIP and the misns4/7/8 build orders), the misns2 enemy camera net uses Black Dog cameras, and misns8's retaliation tanks spawn again (stock asked for a misspelled `bvtavk`). Nav beacons the CR scripts place now match the player's faction: CCA `spcamr`, Black Dog `bpcamr`, Chinese `cpcamr`.
- Unit voice lines play the line that matches each slot (for example, a walker's death message no longer says "Sasquatch here"), and references to missing voice files are removed.
- Enhanced lighting: base passes declare the default emissive colour so emissive maps keep their brightness under the new DX11 shader; misn2bcr captures its native lighting baseline only after the master light exists.
- misn03cr: garrison foot soldiers get their patrol/guard orders back when they drop them, and the evacuating Recycler finishes packing before it is told to follow. misn05cr: the authored `path_24` mine is armed (24 mines), deployment waves 3 and 4 also patrol `attackpatrol2`, and Lemnos is marked when the defend orders arrive. Offline and co-op; not yet tested in game.
- OpenShim 1.0.0.75: Options > Banned Players lists everyone you banned and unbans them live; optional No Damage Slowdown (single player, off by default) stops low health slowing your craft; HD terrain packs for the Soviet missions, chmisn07 and sammy__1, with liquid on stock terrain programs (mult01 HD no longer declines); the staged-update notice sits in a framed box. A live terrain-paint prototype ships off by default.
- HD terrain paint on the remaining unpainted CR missions: Soviet misns1cr-misns3cr and misns5cr-misns8cr (Venus, Io, Titan; CR and stock terrain), the Chinese ch07cr (Europa) and Evolve co-op (evolvecr, Elysium). These maps had no paint map, so OpenShim kept the stock atlas.
- OpenShim 1.0.0.74: Steam players can host from their own PC with no port forwarding (Multiplayer > Local host tools > Steam list: On > Start host, over Steam's relay); friends join from a Steam invite or Join Game; opt-in public Steam listing; invites to passworded private lobbies no longer stall; host bans (`/ban`, optional lobby Ban button) persist in `bans.cfg`; Lives: Infinite in MP setup; the TRO main-menu banner plays odyssey.ogv; the Options description box shows its whole text; Options > Graphic Options > Resolution opens a list of resolutions; the Menu Colors page names the failed requirement (usually DirectX 11 not active); switching between DX9 and DX11 keeps the resolution and fullscreen setting (DX11 no longer starts at 1024x768); the installer warns when the x86 VC++ 2015-2022 runtime is missing. Player guide: OpenShim `Docs/PLAYER_CONNECTION_GUIDE.md`.
- HD mission-briefing planet videos (1440x1080, previously 320x240) for all nine stock worlds: Moon, Mars, Venus, Io, Europa, Ganymede, Titan, Achilles and Elysium. Each plays its approach once with the stock briefing sound, then spins seamlessly. CR missions now use custom planets (`cr<world>.ogv` with a `.pvi` timing sidecar), which needs OpenShim's Custom Planet Video Playback patch; the bundled catalog now enables it on Steam as well as GOG. Rebuild with `Tools/Terrain/Build-HdPlanetIntros.ps1`.
- The briefing planet panel shows each world's facts again (it read "NO DESCRIPTION" on the HD custom planets), with the stock figures corrected against NASA fact sheets: Titan and Ganymede gravity, Mars temperature and distance, Venus and Jupiter-moon distances, the Moon's minimum distance, and diameters. Achilles and Elysium keep their lore values.
- Campaign listings renamed to one pattern: "CR: NSDF" (was "Campaign Reimagined"), "CR: Soviet (CCA)", "CR: Black Dog" and "CR: Chinese (CRA)". The four campaign blurbs share one template (missions, worlds, co-op, first-time setup), co-op `.mpdes` blurbs point at the new names, and Black Dog gets its own `campaignID`.
- EXU 1.3.2: camera and overlay features use the main viewport instead of the last-drawn one.
- 8K Milky Way in the Moon, Io, Europa, Ganymede and Mars night skies; no shooting stars on the airless Moon and Io. avtur2b turret muzzle flash offsets corrected.
- OpenShim 1.0.0.73: ships a precompiled DX11 shader seed, so the first launch after install or update no longer compiles terrain shaders on load; the multiplayer staging room no longer stalls (8 s, previously 19-31 s); terrain seam blending now applies to the mission being loaded, never the previous one, and HD terrain tiles load on maps whose shader scan used to decline them.
- OpenShim 1.0.0.72: campaign-folder mounting is deferred until a campaign is picked, so menus open faster.
- OpenShim 1.0.0.71: unused-quality-tier shader techniques are pruned at load (MP game room 19-31 s -> 6 s).

- OpenShim 1.0.0.70: cold-cache terrain shader compiles are 4-5x faster; the first load of a CR mission after an update or driver change no longer stalls for minutes (Black Dog cold load 105 s -> 29 s on GOG).
- OpenShim 1.0.0.69: terrain on missions whose HD paint map finishes late no longer renders flat grey (tessellation now waits for the paint map). Release stress harness: waits for the real mission load end, no longer drops log lines written mid-read, picks a real Instant Action map, and the upload gate refuses a pass with pending test settings or no `Bin\` hashes; only docs may change after the pass.
- Black Dog and CRA co-op missions renamed from bdmisnNNcr/chmisnNNcr to bdNNcr/chNNcr (BZN, Lua, INI, briefing, VXT and preview files; terrain keeps the stock stem). Redux copies only the first 8 characters of a mission BZN stem when it looks up the mission Lua, so the 10-character names ran no script in game. Saves made for the old names cannot be loaded; career stats keep their old keys. `Validate-CampaignRepository.py` now fails on a shipped mission BZN stem over 8 characters. Co-op-capable mission scripts now call `RequireFix.Initialize` before requiring `CRCCARuntime`: a mission chunk has no mod directory on `package.path` and the asset searcher cuts module names to 11 characters, so that require failed and the script died before removing the MultST spawn buoys. The validator flags a long require with no fix ahead of it.
- Single-player campaign presentation: the CR NSDF, CCA, CRA and Black Dog campaign INIs now set the briefing background and text colour, gift images and movies, Black Dog intro voices and per-planet loading screens that stock uses, and NSDF ships a `<stem>.des` briefing for its renamed missions (stock text, edited only where the CR script differs). Multiplayer listings and `.mpdes` blurbs are unchanged.
- CCA, CRA and Black Dog campaigns: ship a single-player `<stem>.des` briefing for all 31 missions (stock text, edited only where the CR script differs; the renamed `*cr` stems no longer found the stock file) and rewrite the multiplayer `<stem>.mpdes` blurbs to state the objective, roster and solo campaign entry like misn03cr-misn14cr.
- New installs ship with ODF AI gameplay tuning on (`[SinglePlayer] AiOdfGameplayTuning = 1`). Existing
  `openshim.ini` files are not overwritten; switch it on in Options -> SinglePlayer.
- Autosave and its notice are now handled by OpenShim; the Lua autosave is removed.
- CRA (Chinese) co-op campaign listing, maps and weather sites, in progress: a new "CR Chinese" campaign listing and
  multiplayer entries for `ch01cr` through `ch08cr` (2-4 players or offline), on co-op maps with the enemy on
  team 5, CRA starting rosters, Ganymede, Elysium and Europa terrain and per-mission weather sites. Mission scripts
  follow. Not yet tested in game.
- chmisn08 (Stolen Convoy) co-op/weather port: the APC convoy capture and fort assault, with a sticky-by-identity
  "player" rule (whoever captures APC #5 stays the player for the rest of the mission, even after jumping out),
  reinforcement-wave scaling proportional to player count, and Ganymede weather beats. `Scripts/ch08cr.lua`
  shadows its natives as chunk globals inside a private `setfenv` sandbox to stay under Lua 5.1's 60-upvalue limit
  while still restoring the real global table for the engine's own entry points (`Docs/CHMISN08_COOP.md`).
- Port the stock Chinese campaign mission chmisn08 (the fort assault) to Lua as `Scripts/ch08.lua`, faithful to the
  original `Chinese08Mission` logic: APC convoy capture, mag-mine power and comm tower timer, and the timed demolition
  finale. Source parity and behaviour tests are in CI; see `Docs/CH08_LUA_PORT.md`. Single player only.
- Black Dog co-op campaign: a new "CR Black Dog" campaign listing and multiplayer entries for `bd01cr` through
  `bd15cr` (2-4 players or offline), on co-op maps with the enemy on team 5, Black Dog starting rosters, Ganymede
  and Elysium terrain and Ganymede weather. Every mission wraps its faithful port the same way as the CCA campaign:
  scaled waves that arrive out of sight, orders aimed at the nearest human, shared unskippable cutscenes in network
  games and weather that follows the battle. Coherent cut content is restored per mission (each listed in
  `Docs/BDMISN<nn>_COOP.md`), including unused shipped voice lines in missions 04, 05, 06, 08, 11, 12, 13 and 15, the
  cut bomber routes (02), wave attack (07) and turret convoy (14). Stock bugs fixed in the co-op layer include the
  mission 15 enemy waves that kept building after the breach and the mission 11 win lost to a Recycler destroyed after
  the blast. Not yet tested in game.
- CCA (Soviet) co-op campaign: a new "CR Soviet" campaign listing and multiplayer entries for `misns1cr` through
  `misns8cr` (2-4 players or offline), on co-op maps with the enemy on team 5, terrain and per-mission weather (Venus,
  Io, Titan). Every mission wraps its faithful port: enemy waves scale with the player count and arrive out of sight,
  orders aimed at "the player" go to the nearest human, cutscenes are shared and unskippable in network games, and
  weather follows the battle. Coherent cut content is restored per mission (each listed in `Docs/MISNS<n>_COOP.md`), including
  unused shipped voice lines in missions 04, 06, 07 and 08.
  The Black Dog and American bases in missions 01, 04, 05 and 06 now build their bases: their stock AI plans asked
  for Soviet gun towers they cannot build. Not yet tested in game.
- Port the stock Chinese campaign mission chmisn08 (the fort assault) to Lua as `Scripts/ch08.lua`, faithful to the
  original `Chinese08Mission` logic: APC convoy capture, mag-mine power and comm tower timer, and the timed demolition
  finale. Source parity and behaviour tests are in CI; see `Docs/CH08_LUA_PORT.md`. Single player only.
- Ganymede and Elysium terrain now use the OpenShim terrain paint packs like Mars and the other worlds (the
  evolve maps, Black Dog and Chinese campaigns); their DDS tile packs are removed from the payload.
- Bundle OpenShim 1.0.0.66. The under-attack alert beep sounds again after the first match of a game session:
  OpenShim's alert cooldown is now reset when a mission ends, like the stock timer. The Sound Channels option
  description now names the voice cap.
- Bundle OpenShim 1.0.0.65. The OpenShim Options rows get a wider label column so full names fit; descriptions are
  fitted and several corrected; Target Popup values read Stock / Suppress Neutral / Suppress All; and headlights
  (player and AI), the pilot flashlight, satellite fog of war and the reactive reticle tint now also run in
  multiplayer (hit markers stay single player).
- Rename the 15 campaign missions that shared a stock name (misn02b is now misn2bcr; misn03 through misn14, misn17 and
  misn18 gain a `cr` suffix) so a save loaded from the main menu mounts Campaign Reimagined instead of quitting. Saves
  made before this update for those missions cannot be loaded; restart the mission. The co-op map files are renamed to
  match, and career stats keep their existing keys.
- Bundle OpenShim 1.0.0.64. It fixes the crash on the first frame after a mission ends, seen on Wine after a
  mission win, after a save load and after a restart following a death: OpenShim now turns off the sky dome and sky
  plane and releases its pooled gib and shell-casing meshes before the engine frees every mesh at mission end. It
  also adds guards against writes to freed lights (headlights and emissive pulse), a terrain rain and ice shader
  payload, and the MP setup screen with a Local server choice.
- Bundle ExtraUtilities 1.3.2 (main f502a5d): only touches the sun while it is a live light, respects material
  groups and balances native material references, and fixes DX11 font bridge reference counts (the ISDF Chronicles
  status-ring crash).
- Weather and worlds:
  - rain wetness, puddles and ripples on terrain, plus Achilles shape masks;
  - Europa gets lighter snow cover, ice glitter as plume fallout, and frost and ice on the cockpit glass;
  - Jovian moons draw at three times true size, with a faint night side;
  - thruster wash trails fade out instead of popping;
  - barrel-less craft guns flash at their hardpoint.

- Bundle ExtraUtilities 1.3.1 (main 8c175e5): adds `exu.SetChatOnEnter`, so the co-op PDA takes Enter for rows
  instead of opening chat, plus the surface/snow vertex vector API used by the weather surfaces.
- Fix the crash when loading a save of a CR mission (misn02b first reported): `aiCore.Load` no longer rebuilds its
  object cache inside the mission `Load()` callback, where units still hold load placeholders instead of AI
  processes; the rebuild runs on the first `Update()` after the load. Bundle OpenShim 1.0.0.62, whose Lua
  `GetIndependence` returns 0 instead of faulting for an object whose AI process is not yet attached.
- Bundle OpenShim 1.0.0.61: authored muzzle flashes and mesh recoil are on by default (existing installs at the old
  shipped off migrate to on; a later choice is kept), so CR's weapon flashes and craft recoil show without a settings
  change; Shell Casings gains a Settings > Video row and stays off by default.
- Rebuild every skinned CR mesh with the stock two-stream vertex layout so DX11 no longer draws them flat grey
  (cockpits included); `Tools/ogrelayout.py` writes the layout and CI guards it.
- Bundle OpenShim 1.0.0.60: terrain paint reuses the height pass's near taps and Micro Detail culls off-screen relief
  patches (each about +11-12% fps at 4K); paint packs gain a MAT-aligned Base-pad layer, a variation-rule list and
  per-layer contrast; native weapon muzzle flash and mesh recoil are now allowed on the Steam executable too.
- Per-world Enhanced DX11/DX9 sky domes: Moon (catalog star box, NASA Milky Way, phase-lit Earth with city lights and
  earthshine; misn03 is a lunar night), Mars (day cycle, cirrus, dust veils, night Milky Way), Venus (a live cloud deck
  driven by the storm, lightning and fog banks), Io and Europa (black star skies, Jupiter at true size and phase,
  eclipse and Jupiter-shine), Titan (haze dome with Saturn through the haze; misn15 at night) and Achilles (storm dome
  with Uranus and its rings; misn18 at night). Art is original or credited in `Docs/SKY_ART_CREDITS.md`. OpenGL keeps
  the stock domes.
- Per-world scrap geyser effects (`CRGeysers`) on Achilles, Mars, Titan and the Moon, hidden while a Recycler, Factory,
  Armory or Construction Rig is deployed on the vent; Europa's and Io's existing plumes get the same gate (Venus not
  yet). Visual only: no sim objects, network traffic or random numbers, and no per-mission edits. See
  `Docs/WORLD_GEYSERS.md`.
- Give Moon, Venus, Io, Europa and Titan a Base pad layer, so the stock base tiles (misn02b and others) show a
  concrete pad again instead of the surrounding ground. Each world now uses an eight-layer recipe (18 slices),
  like Mars, Ganymede and Elysium. The pads use the world's own HD base tile art (mn44sa0, ve22sa0, eu44sa0,
  ti11sa0), chosen to match the stock tile style; Io uses a darkened FreePBR futuristic-panels1 set. The layer 0-3 art,
  Venus's sulphur and Io's lava are unchanged; the control maps are rebuilt with the pad layer. Moon misn01 and misn02 (CR copies) are now painted too.
- Move Mars onto the terrain paint binding with an eight-layer recipe (sand, rock, gravel, cracked rock, Base pad, dark
  streaks, pale crust, scree) for misn04 to misn06, replacing the 72 `crhd_mars` DDS tiles.
- Send the Workshop description with the Steam-client upload when `PublishDescription` is true in
  `workshop.config.json`; it stays off by default.
- Bundle OpenShim 1.0.0.59 (hotfix): Terrain Micro Detail computes height and slope analytically in one pass, roughly
  halving its cost (adaptive 7.6 to 3.4 ms at 4K) with unchanged visuals, and stays opt-in; the HD paint shader shares
  blend weights and diffuse taps per pixel (about 0.9 ms faster at 4K); Enhanced DX11 gives every map's first sun a native
  power and colour-grade baseline matching CR's calibration, so stock and non-CR maps light like CR worlds.
- Replace the Moon terrain paint's mossy Dust and lichen-crusted Cratered dust layers with Poly Haven lunar regolith
  scans (CC0) with cavity shading, and desaturate the wide blue rock, so no green remains on the Moon.
- Bundle OpenShim 1.0.0.58 (hotfix for the shader/lighting flap and the frame-rate drop at pilot spawn):
  generated terrain programs are named by content so the Ogre microcode cache hits from the second launch on
  instead of recompiling ~40 terrain shaders (a 14-22 s frame) every launch; the per-planet IBL cubemaps are
  exposure-calibrated against the neutral set (the raw bakes were ~15x darker and read as a lighting failure
  when they swapped in) and the swap retries every frame so it lands when the textures load; Terrain Micro Detail
  returns to off by default (roughly halved 4K frame rate on the Moon start) while HD terrain tiles stay on.
- Move the multiplayer co-op blurbs from root `misnNN.des` to `misnNN.mpdes` so single-player briefings fall back to the stock localized text; the MP map list reads `<stem>.mpdes` (needs the OpenShim build that prefers it). Prefix the co-op map names with their campaign order (`CR 01: Red Arrival Coop` ... `CR 17: The Ultimate Quake Coop`) so the list sorts in story order.
- Give the misn14 NSDF Fury squad (`avsav14`) a mesh: the Resurgence addon's Fury, pointed at a CR
  `avsav14` material using `avsav2_d.dds`. Redux has no `avsav` mesh, so the squad was invisible and
  flooded the Ogre log with "Cannot locate resource avsav.mesh" every frame.
- Bundle EXU's HUD material and shaders (`exu_hud.material`, `exu_hud_tint.*`, the two HUD textures) so
  EXU's DX11 overlay text gets its `EXU_HUD/Text` shader material instead of falling back to the
  fixed-function font material.

- Rework the Mars dust devil: many small light puffs swept into a tapering
  two-strand helix with a ground debris skirt, paler and more transparent
  towards the top, fading with distance against the live fog visibility.
  Replaces the per-particle column photograph that read as a dark smoke plume.
- Place muzzle flashes at the visible barrel tip on dedicated-barrel craft with per-slot
  `[CraftClass] flashOffset<N>` keys (needs the OpenShim build that reads them; older builds ignore the keys). The
  offsets are generated from each craft's barrel mesh by `Tools/Weapons/Build-WeaponFlashes.py` (`--measure`, `--check`):
  NSDF/Black Dog tanks `0.20 0.10 2.41`, CCA tanks `0.00 0.00 3.42`, howitzers, gun towers and Soviet towers.
  Hull-mounted hardpoints keep the weapon's zero offset.
- Make OpenShim mesh recoil opt-in on the weapon too: every cannon-category (CANN, non-machinegun) weapon ODF gets a generated `[WeaponClass] recoilKick = 1.0` block, so the slot-1 barrel slide on the tank crafts (distance = `recoilDistance1` x kick) happens only for weapons with a kick; machineguns and miniguns get none and a craft can override per slot with `recoilKick<N>`. Needs the OpenShim build that reads `recoilKick`; generated and checked by `Tools/Weapons/Build-WeaponFlashes.py`.
- Enable OpenShim mesh recoil (slot 1 cannon barrel slide) on the NSDF, Black Dog and CCA tank ODFs:
  avtank/avtamp/avdemo (AGR11BGA), bvtank/bvtanka (bGR11BGA) and svtank/svtanka/svtas8/svtk13/svtnk7
  (SCZ11BGB). Takes effect only with Settings > Video > Muzzle Recoil on (single-player, exact GOG).

- Promote the accepted HD terrain art for all nine worlds, including fine Moon
  regolith, varied crater relief and authored detail. Preserve original world
  colours while refining ground materials and lighting; blend atmospheric skies
  smoothly into the horizon fog. Per-world terrain art controls remain editable.
  See `Docs/WORLD_ART_PROMOTION.md` for acceptance, provenance and validation.

- Bundle OpenShim main 1.0.0.53 (6789591), ExtraUtilities main (bc283dd) and bzfile main (44f012e). Brings the
  ODF muzzle flash/smoke/light and recoil companions, DX11 Enhanced FXAA on the 3D scene only (HUD and text stay
  sharp), the deferred Modable rebuild (faster Instant Action, multiplayer and campaign-list menu transitions), and
  the current network defaults.

- Bundle ExtraUtilities main (5c3051c). The bundled build was from 2026-10-11 and lacked
  `exu.SetShowKillMessages` and the point-light API, so co-op kept the stock kill feed ("BUILDING DESTROYED" lines
  over the misn03 launch film) and the scripted engine/vent lights (misn03/misn06 launch, CR06 orbit film, misn17
  vents, misn18 tornado) were silently skipped. Also brings `exu.SetSkyClearColor` and `exu.GetClock`.

- Independent 1K HD terrain packs for all nine stock planet families, including
  sparse configurable base emissive accents and portable Toolbox recipes.
  Europa snowy-rock relief is corrected against its authored height. DX11
  Enhanced and the native HD option remain required; stock atlases remain the
  fallback. See `Docs/HD_TERRAIN_PACKS.md` for authoring and validation limits.

- Optional 1K Moon HD terrain: 11 independent diffuse/normal/specular tile sets,
  built with the Modding Toolbox. Source-height checks correct the ground/rock
  normal polarity. Requires the native HD OpenShim build, authored manifest and
  DX11 Enhanced; Redux/Retro and disabled HD tiles retain the ordinary atlas.
  See `Docs/MOON_HD_TERRAIN.md` for setup, evidence and memory limits.

- Campaign skies with a star field gain occasional shooting stars: a short streak crosses part of the sky in
  0.3-0.8 s, about one every 25 s across the whole sky (Moon: Missions 1-2 and the setup map; Io: Missions 9-10
  and `misns4`). The Moon also gets three satellites that drift across it over one to three minutes, some with a
  brief glint. Both are procedural `[Stars]` entries (`CRMETEOR.MAP`, `CRSATELL.MAP`) on DX11 and DX9, on by
  default; `openshim.ini [Display] SkyEvents=0` switches them off. Star Twinkle is unchanged.

- Venus acid rain on the cockpit glass (misn07, misn08, misn09): the rain level the Venus director already computes now also
  drives the `CRWetGlass` rain layers, drawn in faint yellow-green instead of the Earth-like blue-grey, and long exposure
  builds a very faint pitted etch haze that clears slowly after the rain. Render only, local to each peer, and can be
  switched off (`AllowGlassAcid` / `glassAcid`, `AllowAcidRain`, `CRWeather.Quality` 0). New `CRWetGlass.Weather("acid", level)`,
  `crwx_acidbeads/acidrivulet/acidstreak.png` and `crwx_winetch.png` (`Tools/Shaders/Generate-GlassWeatherAssets.py`). Stacks on the
  cockpit-glass snow/grit work (#256) and the pool effects (#255). See `Docs/VENUS_WEATHER.md` and `Docs/CR_STORMFX_PORT.md`.

- Cockpit-glass weather: a few soft-white snow flakes land on and melt off the glass on Europa (misn12, misn13; scaled to the
  Europa activity ladder), and fine dust grit builds on the glass in Mars storms (misn04, misn05, misn06; builds with the
  severity, clears slowly, with a few small splats at the upper rungs). Both ride the existing CRWetGlass layers
  (`CRWetGlass.Weather`), are render only, local to each peer, and can be switched off (`AllowGlassSnow`, `AllowGlassGrit`,
  `CRWeather.Quality` 0). New `crwx_winsnow.png` and `crwx_wingrit.png` (`Tools/Shaders/Generate-GlassWeatherAssets.py`; the large
  crystals are ISDF Chronicles' `snowflak.dds` sprite) and `crwx_glassweather.material`. See `Docs/CR_STORMFX_PORT.md`.

- Mission 18 gains water and landscaping: four standing pools in closed basins, six streams that run downhill into and out
  of them and one 22 m cascade with mist, baked from the original heightmap (nothing is carved; `Missions/misn18.hg2` is
  untouched) and kept clear of the start, transport, spawns, ambush column, Fury paths and the tornado's keep-clear circles.
  The storm drives it: streams turn muddy and scroll faster as the level rises, the mist thickens, and collapse/final/ascent
  are the most violent. Vehicles raise water spray over the water and a new dark `mud` wake (`CRWake/MudClods`) elsewhere.
  New `CR18/*` water materials on a `STORMWATER` variant of the CR17 water shader. Unrendered so far; see
  `Docs/MISN18_STORM.md` and `Docs/VEHICLE_WAKES.md`.

- Add Mission 18's shared offline/co-op port, The Ultimate Quake, on the original 1.5 map: the opening
  cinematics play for everyone, any player can find the Fury transport and destroy its four
  thrusters, one shared 180 s countdown ends in a win only when every pilot is within 200 m of the
  Texas and a loss if any is beyond 400 m (each peer sees its own ship left behind). Furies are team 6,
  scaled by one extra per two players through concealed arrivals with a 12-craft cap. Restore the
  earthquake pulse, the Texas-under-attack (`misn1817`) and Texas-destroyed (`misn1818`) lines and the
  two cut return-wave Furies, and the cut transport-destroyed shot (the countdown now starts when it ends); add an optional storm hook (`CRStorm18`). Not yet qualified in a live
  2/4-client session; see `Docs/MISN18_COOP.md`.

- Mission 18 ends with a dropship extraction: when everyone makes it, NSDF dropships land beside the Texas, load each
  human's ship and the Recycler and Factory (at most five ships), and lift into the storm in two unskippable,
  replicated shots; the mission succeeds, and the normal outro plays, only afterwards. Nothing can fail it once
  the win has latched. The storm gains `extract` and `ascent` phases, owns the earthquake (the mission's quakes go
  through `Storm.Quake`) and its tornado now pulls the craft each peer owns. Timings and camera offsets need a
  live tune; see `Docs/MISN18_COOP.md`.

- Add Mission 18's apocalyptic storm (`CRStorm18`, wired into the co-op port):
  ten leader-driven phases from a bruised, gusting opening to the collapse of the
  Fury transport's moon, with a swirling red sky deck, escalating lightning, quakes,
  glowing ground cracks, landslides, a roaming giant tornado, scorched ground cover
  and a collapse entry timed to the thruster cinematic. Design, tunables and wiring
  in `Docs/MISN18_STORM.md`; in-game rendering still needs a live smoke.

- Add Mission 16's shared offline/co-op prototype: Fury-corrupted CCA base
  copies, 200 m Bolt Buddy towers, restored warnings and an evacuation finale
  using the stock Fury transport on a Titan-textured pad beyond the map edge.
  Keep the amended terrain as the base; this is not full gameplay qualification.

- Add Mission 15's shared offline/co-op prototype on the shipped misn15b layout:
  recover allied survivors, secure 75 shared scrap and escort the Texas to Supply.
  Restore the Alaska rescue and withdrawal dialogue; add the map-specific Titan
  weather/methane mask and a warned Tartarus response with persistent-intrusion
  arc mines. Native progression and tuning remain under qualification.

- Match co-op starting ships to mission production: Light Tank from 04, Rocket Tank
  from 07, Bomber from 08 and Walker from 09. Keep the pilot start in 02b, the
  mobile escort kit in 11 and the capture-based infiltration kit in 12.

- Apply weather-driven sensor effects across all weather-enabled campaign
  missions, including Titan and mission 06. Preserve Mars/Venus tuning; restore
  native values when conditions clear, without restarting the radar sweep for
  range-only changes. See `Docs/WEATHER_SENSOR_POLICY.md`.
- Coop Diagnostics shows local UDP send/receive byte and packet rates, recent
  observed route and last-receive age when the updated EXU/OpenShim are available.
- Add Coop Diagnostics as the second co-op PDA page: native per-player ping/loss,
  co-op admission/phase and heartbeat freshness, plus message receipts/retries.
  Quiet or stalled co-op traffic no longer retains a stale Synced label.
- Add subtle sun/light progression to Moon 02b/03 and Venus 07–09, retaining
  authored Moon fog and avoiding a full night cycle in those missions.
- Cap composed atmosphere fog to TRN visibility, preserve explicit TRN sunlight
  colors, and keep time-of-day lighting effective under weather.
- Add story-driven Plains weather and visual day/night lighting to Escape from
  Mars (06), with co-op weather synchronization and save/load support. Its new
  atmosphere does not add wind handling or sensor penalties.
- Co-op starts with the stock scoreboard and destruction/death notices hidden.
  M still toggles the scoreboard. Notice suppression requires the new EXU
  presentation switch; normal chat and campaign messages remain available.
- Fix DX11 subtitle rendering: overlay panels use a vertex shader matching their
  geometry, and missions without PDA settings receive an explicit subtitle border
  material. This prevents repeated vertex-layout and missing-shader exceptions.
- Titan: the methane lakes are now a reflective liquid surface. `CRTitanWeather` lays one flat sheet over
  the map's flat methane sea through EXU StaticGeometry (render-only: no collision, radar, AI path or
  targeting; identical on every co-op peer from static data), clipped to a generated wet mask
  (`cr_titan14_wet.png`, the same MAT/HG2 rule as the pools and splashes) and shaded by a new CR shader
  ported from ISDF Chronicles' WATER kind (`Shaders/cr_methane.hlsl`, DX11 SM4 and DX9 SM3): the floor
  shows through near the camera, the haze sky reflects at grazing angles, a warm glare and glints follow
  the low Titan sun, the wind ripples it and drizzle rings it. The haze ladder drives drizzle rings,
  glare, wetness and chop through `exu.SetMaterialPassColors`; the pale pool-sheen cards drop to 30 %
  while the surface is up. Without StaticGeometry, the material, or on OpenGL the particle-only look
  stays. New `Tools/Terrain/Build-MethaneSurface.py` (mesh, ripple map, wet masks; `--check` in CI) and
  `Tools/Shaders/Test-MethaneShader.ps1` (fxc compile of every delegate, in the DX11 shader workflow)
  (`Docs/TITAN_WEATHER.md` section 5).
- Venus weather: add rare dense-fog moments ("fog banks") matching the concept art: 30-75 s of
  sulphur green-yellow pea-soup fog with a bright sun and a glowing ochre ground-haze sheet, smooth
  roll-in/out, a few per mission from a seeded timeline every co-op peer computes. A storm or a
  `ForceLevel` set piece suppresses them. New `CRVenusWeather.RequestFogBank()` and a host-only
  drama hook that may pick the timing when hostile walkers or groups close on a human. Visual only:
  no sensor, unit or health access (the engine does not use terrain fog for AI sight or radar).
  misn07/08/09 forward the new `VenusFog` op in their presentation streams (`Docs/VENUS_WEATHER.md`).
- Add Mission 14, The Three Beacons, to the campaign (MISSION13, Titan, retrospective misn1422) and as a 2-4
  player co-op listing (`CR: The Three Beacons Coop`) on the original Battlezone 1.5 Titan terrain, rebuilt
  around the NSDF's own Furies (Concept C, `Docs/MISN14_COOP.md`). A dormant squad of NSDF Furies (the cut
  stock `avsav`, shipped as the commandable `ODF/avsav14.odf` because Redux has no `SAVFriend` AI) stands by the
  Texas; the restored activation scene (misn1402, misn1423, misn1424) hands each human their pair, then control
  fails (misn1425, misn1426) and the squad turns on NSDF and CCA alike. Rogue Fury waves scale per human
  (+1 hvsav each, Fury Tanks from wave 4, at most 12 live, never spawning within 400 m of a human), and the CCA
  surrender now also follows the Furies breaking its base. Restored from the shipped 1.5 exe: both power plants
  surrender with the base and rescued pilots hold position. CCA team 5, Furies team 6, survivors and the
  surrendered base team 7; any human (or human-driven APC) can rescue. The briefing names the Recycler Texas
  (the stock text said Utah). Restored nags misn1420/misn1427; the second beacon's pilot is Razor Two. A single
  guarded hook is left for a Titan weather director.
- Add Mission 13, Total Destruction, to the campaign as a 2-4 player co-op listing
  (`CR: Total Destruction Coop`) on the original Battlezone 1.5 Europa terrain. The CCA moves to
  team 5 (the strategic AI is enabled once at load and runs `misn13`/`a`/`c.aip` from its Unit
  Factory), freeing teams 2-4 for guests; the Texas Recycler base is shared and host-run. The map
  ships without the 1.5 snapshot's 133 unnamed runtime paths, frozen unit orders and velocities.
  The win now matches the briefing: destroy the Unit Factory, the hangar and all four silos (the
  objectives list shows progress). The DLL's cut reinforcement waves 2-4 are restored (a CCA squad
  from a spawn geyser every 300 s via `choke_point2/3` and `turret_path3`, scaled by player count),
  the unused misn1301 Collins line plays after the opening, the five idle CCA wingmen get roles
  (artillery escort, factory reserve), and the factory-safety count, artillery warning and
  first-come tracked objects now work for every human (`Docs/MISN13_COOP.md`). The Europa weather
  director runs here too.
- Add Mission 12, Flying Solo, to the campaign as a 2-4 player co-op listing
  (`CR: Flying Solo Coop`) on the original Battlezone 1.5 Europa terrain. The CCA moves to team 5,
  freeing teams 2-4 for guests, the six hidden nav-camera pods move to the support team (7), and four
  team-start buoys sit at the authored start. The listing text now states the real uplink range and
  time (within 60 m for 45 s); the stock briefing said 50 m and one minute. Every human infiltrates in
  their own hijacked key ship (one per human, staggered) and cover blown by anyone fails the mission for
  everyone; checkpoint progress and the uplink link are per human, the first human to hold the uplink
  completes it, the win needs every human at the Drop Zone, and the cockpit timer, camera shots and
  nav-console reveals are shared. The unused misn1224 Razor One line is restored: after the uplink he
  leads the way out over the map's unused east-side route and its 100 m jump (`Docs/MISN12_COOP.md`).
  New `CREuropaWeather` director (cryovolcanic plumes and ice fall, ice quakes, Jupiter radiation surges,
  frost haze; cosmetic and stealth-safe, `Docs/EUROPA_WEATHER.md`).
- Add Mission 11, Bring it Home, to the campaign as a 2-4 player co-op listing
  (`CR: Bring it Home Coop`) on the original Battlezone 1.5 Io terrain, with the Io terrain
  repainted with real lava (and `Lava=1` set, so it damages hovering craft). The CCA moves to
  team 5, freeing teams 2-4 for guests, with four team-start buoys at the authored start.
- Enable the enemy strategic AI in co-op misn02b, misn05 and misn07: their maps use MultSTMission, so
  team 5/6 was never flagged and `SetAIP` silently skipped, leaving the CCA plan idle. Each now calls
  `SetAIControl(ENEMY_TEAM, true)` once at chunk load (never in `Start`, which crashes the host as in misn08).
- Fix the misn08 co-op host crash at load (null read in `AI_UnitRemove`): `SetAIControl(5, true)`
  moves from `Start` to chunk load, before the engine builds its AI team records, as misn10 and
  misn14 already do. The 146 `flat.dds` texture warnings in the log are unrelated and harmless.
- Ship the restored cut voice lines of Missions 02b, 04 and 06 (misn0232, misn0407,
  misn0426, misn0428, misn0615-0627, misn0639, misn0641, misn0652), which Redux's
  German, Spanish, French and Italian archives lack, so those players hear voice
  instead of silent subtitles. The English take overrides any same-named localized one.
- Bundle OpenShim 1.0.0.52. Lua Send/Receive now carries map-authored objects (geysers,
  beacons) by label, so co-op orders that target them no longer arrive as nil. The
  shipping lock and manifest validators now follow the renderer files the Workshop
  build actually stages (`*.payload`).
- Bundle OpenShim 1.0.0.50. OpenShim now also stages a newer Workshop
  suite at the main menu and offers Restart now, refreshes its renderer
  and menu UI files from the Workshop item at startup, and can be turned
  off with Auto-Install Updates in OpenShim Options.
- Restored unused original voice lines in Missions 02b-05: the scavenger
  order after a skipped intro, a clean-escort win line, a transport escort
  reminder, a wingman relic sighting, Collins's relic-loss and recon rebukes,
  a mission-complete line, and an incoming-CCA alert. The Relic Discovered
  now opens with its longer retrospective, and back-to-back dialogue no longer
  drops earlier subtitles in Missions 04 and 05.
- OpenShim updates now install automatically: starting a single-player
  campaign mission stages a newer bundled OpenShim and installs it when you
  quit. Turn it off with `AutoStage=0` under `[Updater]` in openshim.ini.
- First-time install is now OpenShimSetup.exe (linked on the Workshop page);
  the Setup / Repair mission remains as the in-game alternative.
- The OpenShim manifest now lists the renderer shader files and custom UI
  images by hash, so OpenShim can refresh them from the Workshop item at
  game start.
- Ship the multiplayer pre-lobby panel image (osh_prelobby_center.png),
  missing from the package since OpenShim 1.0.0.48; the UI image list now
  comes from the OpenShim release instead of a hand-kept copy.

- Add Mission 06, Escape from Mars, to the campaign, plus a 2-4 player co-op
  version with shared films and outcomes. It uses the original Battlezone 1.5
  map and unsmoothed terrain. In co-op every player must reach dust off with
  Wyoming.
- Add Mission 07, Behind Enemy Lines, to the campaign, plus a 2-4 player co-op
  version on the original Battlezone 1.5 map. The alarm is per player: any
  player who has not parachuted in still trips the tank tripwire, and the alarm
  soldiers hunt the nearest player. Allied tanks now drive in to the
  rendezvous, Razor One glides into the outpost and steals a Soviet vehicle
  (his ship slowly heals when left alone),
  and the cut test range returns once the radar array is down (Razor One drives
  to it and is ambushed, with the Nav Beacons through the minefield, the
  streamed mines and the MAG-cannon film). After the film the CCA begins
  fielding prototype svtnk7 tanks until its factory falls. Collins reminds you
  about the Utah if it is not deployed. Razor One's overlook call is randomly
  the original or the alternate take (misn0717).
- Mission 07 co-op: objective markers and film cameras now always land on the real object
  (the rendezvous nav, the radar array, spawned units) instead of being dropped or aimed
  elsewhere on guests.
- Mission 07 now has Venus weather: sulphurous overcast, fog pooling in the lowlands,
  lightning storms that favour the Lightning Power generators (knockback and radar
  scramble, never damage), sulfur pools, volcano plumes and acid rain. The storm builds
  with the mission and peaks during the CCA evacuation; in co-op every player sees the
  same sky.
- Ship the restored voice lines misn0717 and misn0719 (Mission 07), which the German,
  Spanish, French and Italian game archives lack, so every language hears them.
- Add Mission 08, A Nasty Surprise, to the campaign as a 2-4 player co-op map on
  the original Battlezone 1.5 terrain. Any player's presence now counts for the
  walker warnings, the Colorado hold-off and the relic. The loss of the
  Colorado is witnessed: the third walker and a CCA strike force destroy it
  once its protection stops (a scripted blast remains only as a late fallback),
  and Collins rebukes players who approach it. Walker 3 now continues on to
  your base, the "pull out" warning plays when any player is close to a
  walker, the relic and Colorado heals actually run, the Utah loss uses
  Collins's abort line, and guests' relic selections count.
- Mission 08 now has Venus weather (replacing the stock lightning): calm while the
  Colorado is still talking, rising when the walkers attack, a violent spike during the
  Colorado massacre, and a steady storm while the CCA builds walkers. In co-op every
  player sees the same sky. The Colorado starts allied with an escort and a small base
  (scavenger, factory, two turrets, up to three APCs) that falls with it.
- Add Mission 09, Wrangling the Fleeing Herd, to the campaign as a 2-4 player co-op
  listing (`CR: Wrangling the Fleeing Herd Coop`) on the original Battlezone 1.5
  Venus terrain. The CCA moves to team 5, freeing teams 2-4 for guests, with four
  team-start buoys at the authored start; the stock lightning is removed so the Venus
  weather director owns the sky.
  The Colorado now starts allied with an escort and builds a small base with a
  few APCs before the Soviets destroy all of it on screen, and once the walker
  story is over the CCA keeps fielding walkers (up to three with four players)
  until its base falls.
- Add Mission 10, The Race is On, to the campaign as a 2-4 player co-op listing
  (`CR: The Race is On Coop`) on the original Battlezone 1.5 Io terrain. The CCA moves
  to team 5, freeing teams 2-4 for guests, with four team-start buoys at the authored
  start. The CCA gains +10 scrap and one relic-carrier hunter per extra player (up to four),
  any player's tug can carry the relic, artillery shells the nearest player, and the Io weather
  (ash, plumes, lava haze, random quakes) is shared. Restores the CCA tug rebuild, the
  misn10b escalation and a quake on the first relic pickup.
- Add a 2-4 player co-op version of Mission 05 (Lemnos Factory), with shared
  films and outcomes.
- Co-op: a player who dies respawns near a teammate. Each player has 5
  lives, and running out fails the mission. Ejecting or hopping out costs
  no life.
- Co-op PDA: X opens it in network games. It adds pings, rescue requests and
  a Co-op page. CR keys are ignored while you type in chat, and alliances
  are locked.
- Red Arrival co-op: everyone starts on foot beside the vehicles, and the
  intro plays as it does offline.
- Co-op guests joining at mission start are no longer admitted before the
  mission finishes setting up.
- Subtitles stay on screen when one line of dialogue replaces another.
- Stop shipping prebuilt chunk meshes (about 1,500 files, 43 MB). OpenShim
  generates them at runtime from the stock models. Setup / Repair removes the
  old `chunkMeshes` folder left by earlier releases.
- Remove the co-op spawn buoys from single-player play in Red Arrival,
  Eagle's Nest and The Relic Discovered.
- The Relic Discovered: the end film now orbits the Face from a safe height
  instead of hugging the slope.
- Bundle OpenShim 1.0.0.48: DX11 no longer faults on a particle system's
  first frame or floods the log when a mod adds glow-only materials, and the
  starfield no longer turns black with DX11 legacy-material compatibility on.
- Bundle OpenShim 1.0.0.49: the shim rebuilds every light list when the game
  replaces the sun (as it does on a pilot class swap), aimed at the world
  going dark except for the pilot flashlight, and AutoSave no longer crashes
  when it fires before the mission object exists. It also adds the redesigned
  native Options screen with a nine-category Settings hub and a new
  key-binding editor. DX11 now recovers from a lost device, and network play
  resends reliable messages more dependably.
- Bundle the updated ExtraUtilities: an out-of-range material lookup by a
  mission script now returns nothing instead of corrupting memory (a DX9
  freeze seen with ISDF Chronicles), and the overlay font now uses a mod's own
  `bzfont.dds` when the mod ships one.
- Add `CRMoonWeather`, a Moon weather director for misn02b "Red Arrival" and misn03 "Eagle's Nest": a pale grey-blue
  ground mist that pools in craters and thins over ridges (flat particle sheets from generated map data plus a layer
  that follows the player), rare slow "glow" periods, and slow-settling impact and hover dust. Global fog, sky and
  Earth are untouched; cosmetic only and co-op safe (`Docs/MOON_WEATHER.md`).

## 2026-10-05

- Add 2-4 player co-op versions of Red Arrival, Eagle's Nest and The Relic
  Discovered.
  Pick them from the multiplayer map list ("CR: ... Coop"). The host plays
  team 1 and each guest gets their own team. Everyone must start together;
  a player who joins late means restarting the mission. Solo play is
  unchanged in the CR custom campaign.
- Eagle's Nest co-op: fix camera-stack overflows on guests during cutscenes,
  and remove the offline player craft that the host's ship spawned on top of.
- Locate the game folder more reliably when the install path is unusual, so
  bundled DLLs load in multiplayer.
- Bundle OpenShim 1.0.0.47.
- Compress CR model textures and add missing mip chains for faster loading.

## 2026-09-30

- Fix a crash on the second visit to Instant Action (or when launching Setup /
  Repair) before OpenShim is installed: Ogre rejected CR's particle templates
  ("CR/Impact/SparkSmall already exists") when the menu rebuilt resources.
  CR's particle definitions now ship as payloads and load once when a CR
  mission starts, so Setup / Repair runs on an unmodified game.
- Bundle EXU 1.3.1 (in-memory script parsing and a particle template query).
- Setup / Repair now installs `openshim\OpenShimAssets.ini`, so OpenShim
  Settings reports the bundled asset pack instead of "Not Detected". Existing
  installs pick it up by running Setup / Repair once; no restart needed.
- Rename the campaign entry to `crcampgn` so its description and preview load.
  Redux cuts menu resource names to 16 characters, so it looked for
  `campaignreimagin` and found nothing.
- Give Setup / Repair a preview image and shorten both menu descriptions to
  fit their boxes.

## 2026-09-29 release candidate

- Move Reimagined content from the global Mods toggle into its own Custom
  Campaign entry, containing the four current early NSDF map rewrites (Red
  Arrival through An Unexpected Connection). Keep Setup / Repair separately
  available in Instant Action. Installed OpenShim engine fixes remain global.
- Keep campaign startup's OpenShim check read-only. Installation and repair
  happen in Setup / Repair; support-file differences no longer stage updates
  or incorrectly complete a playable campaign mission.
- Bundle OpenShim 1.0.0.34's complete bootstrap, loader and runtime plugin.
  Campaign setup and updates now install all three DLLs, network defaults and
  patch definitions together after the game exits, with verified backups and
  rollback if replacement fails.
- Verify the replacement helper and each bundled component before staging.
  Setup diagnostics report missing or outdated loader/plugin files and refuse
  incomplete packages or incompatible older staging APIs.
- Repair the setup mission's map serialization so the setup/repair entry
  actually loads in the game and runs its installer diagnostics.
- Include the completed OpenShim/EXU audit fixes and current EXU 1.3.0 runtime,
  plus the recent DX11 effect and shader compatibility fixes. Preserve player
  OpenShim settings when updating.
- Native producer-menu routing remains disabled while its real hook sites are
  being qualified. The unsafe former target is removed.

These are candidate package notes. Public Workshop publication and final
Steam subscription verification are recorded separately in the release handoff.

## 2026-09-21

### AI pilot behavior

- Restored the missing `footpatrol` route in misn03's BZN so respawned foot
  patrol soldiers receive a valid loop instead of idling at the recycler.
- Added a special-combat registration path so scripted mission units can use
  aiSpecial weapon switching, cloaking, sniping, and craft stealing without
  entering aiCore production, base-planning, or squad-order ownership.
- Misn02b and misn03 now use that path for Team 2 forces while disabling the
  normal base/economy/tactical-order loops that could reorder scripted units.
- Stock and faction pilot variants now register from the stock pilot ODF family
  and `handgun` sidearm definition, restoring sniper/steal chances for both
  managed teams.
- Snipers can now find the nearest eligible occupied enemy craft from the
  one-second AI object cache when the nearest enemy is infantry or another
  non-snippable object.
- Fixed independence-locked objects being marked tracked before they could be
  registered after unlocking, and made the configured advanced-weapon chances
  effective for thumpers, field projectors, double weapons, and AI howitzers.

### AI weapon selection

- Fixed standard `avtank` AI from treating the inert MDM Mortar (`gmdmgun`)
  as its mortar weapon, which could leave tanks using the mortar instead of
  their primary weapon.
- Mortar selection is now target-driven: it is reserved for infantry at a
  useful range, while armour, buildings, and close targets use the ODF/default
  weapon.

### Player Pilot Mode

- Pilot Mode now toggles against the existing player AI team instead of
  resetting it, preserving managers, queues, strategy, and tracked units.
- Enabling recalculates team registration and native combat tuning every time;
  disabling restores the pre-mode configuration and only clears commands that
  Pilot Mode itself issued.
- Added save/load state for the mode baseline and cargo-production cooldowns,
  using relative cooldowns so loading a save cannot duplicate a tug or create
  free units/scrap.
- Uses the engine's supported multi-return Lua save contract: normal game
  saves/autosaves persist mission state, aiCore state, and Pilot Mode state as
  separate values; the native mission-save path intentionally skips Lua
  Save/Load and remains subject to that engine limitation.
- Added objective-context adapters for misn02b, misn03, and misn04. Pilot Mode
  can support the current mission phase with eligible combat craft while
  mission-owned transports, recyclers, and scripted set pieces remain protected.
- Load-time setup in those missions now reuses restored aiCore teams instead of
  rebuilding them and discarding saved AI state.

## 2026-09-12

### OpenShim 1.0.0.29

**Muting a player now sticks.** A mute applied from the multiplayer player list
used to last only as long as that session: the same person rejoining, or you
restarting the game, brought their voice back. Mutes are now remembered against
the same stable Steam/GOG identity that bans already use, so a muted player
stays muted across rejoins and restarts, even if they change their display
name. Nothing about how muting behaves in a match has changed -- OpenShim adds
no filtering of its own, it simply re-applies the game's own mute.

**The Create Game vehicle preview is no longer black on DX11.** Picking a
starting vehicle when hosting showed a solid black panel instead of the craft.
The preview window has shadows turned off but was still being drawn with the
shadowed version of the material, so it read uninitialised shadow data and
rendered nothing. It now uses the matching no-shadow path and shows the craft.

**Title screen stability.** The Career page added to the title screen could
still touch menu widgets that had just been destroyed when returning from a
game. That was already being caught and recovered from, so it was not visible
in play, but the underlying access is now prevented rather than absorbed.

**For bug reports: a full network capture switch.** `RelayLogging` under
`[Diagnostics]` records a detailed two-client BZRNet trace. It ships off and
should stay off for normal play; it exists so a reproducible multiplayer
problem can be captured in full and attached to a report.

**Smaller download.** Campaign Reimagined was shipping its own copies of three
static lighting maps that OpenShim already bundles byte-for-byte. It now uses
OpenShim's copies. There is no visual change.


## 2026-09-08

### OpenShim 1.0.0.22

**Fixed a crash when leaving Multiplayer for the main menu.** OpenShim adds a
Career page to the title screen, and kept re-applying that page's hidden state
to widgets the title screen had already destroyed. Going into Multiplayer and
coming back could then fault inside the stock shell. Repeated Multiplayer
visits in a single session are safe again.

**Battlezone Pro compatibility in the multiplayer waiting room.** Several
OpenShim additions were drawing over BZP/BZP-T's own lobby, or replacing its
data:

- The mod-scoped starting-vehicle reload now ships off. BZP's map vehicle list
  is faction-only, and the reload replaced it with stock ships. The map-list
  scroll wheel is unaffected and still works. Turn `VehicleListModScoping` back
  on for Workshop maps that need the vehicle list to follow the selected mod.
- The nickname field and route readout stay on -- they sit in the empty left
  column and do not cover BZP's faction picker. The Ban User button and the
  flag selector ship off, because those do sit on the faction/vehicle cluster.
  `/ban` still works.
- OpenShim no longer forces the reticle range back down in network games, so
  BZP's longer reticle is honored.

The crash fix is in the shim itself and reaches every install. The waiting-room
defaults above are settings, and an existing `openshim.ini` is never
overwritten, so an install created before this update keeps its current values
until they are changed by hand.

### OpenShim 1.0.0.21

- The disabled Multiplayer entry now explains whether platform sign-in,
  service transport, or authorization is blocking it instead of showing only
  the same bare `Not Ready` caption for every cause.
- A low-volume `[MPREADY]` log records readiness state changes without logging
  the player's name, giving support reports useful evidence immediately.
- GOG no longer runs the Steam-only multiplayer map-sort frame probe.

### OpenShim 1.0.0.20

**Steam installs were quietly missing several fixes.** Steam's copy-protection
layer rewrites part of the game a fraction of a second after launch. The
patcher looked for its patch sites too early, found nothing, and gave up for
the rest of the session -- so a number of fixes never applied at all on Steam
while the same build worked correctly on GOG. It now waits for the image to
settle and retries. On Steam that restores the pilot carrier crash guard, the
AI build-prerequisite fixes, and correct multi-producer build behaviour.

The log was also misreporting this: a patch whose signature failed to match was
announced as a missing config file, which pointed at redeploying something that
was already correct. Signature failures and missing entries now report
separately.

**Two crash fixes.** Moving between pilot and vehicle could crash -- the pilot
flashlight was destroyed while Ogre still held it in the current frame's light
list. And a mission whose pilot ODF declares its hardpoints under the wrong
section never allocates a weapon carrier, which the game then walked without
checking; that crashed on the first simulation frame. Found loading Hell Gate
II, and it affects any mission authored the same way.

**Less disk churn.** The shader microcode cache was rewritten every ten seconds
for the whole session even when nothing had changed -- an identical 164 KB
file, roughly 75 MB of pointless writes in a 90-minute session, and more
expensive on Linux where it crosses the Proton file layer. Ogre never clears
its own cache-dirty flag after a save, so the shim now clears it and writes
only on a real change.

Also in this build: turret tanks converge fixed weapons through the same path
as wingmen and walkers; radar size scaling with the projection re-anchored to
the backdrop; faction jet flames in blue, CCA orange and Black Dog red;
satellite zoom/pan limits and optional ordnance velocity inheritance as
single-player keys; and launching the bare executable no longer resumes the
rolling AutoSave recovery slot.

For mission authors: `.bzn` loads can be traced object by object with
structural checks on the file, off by default. World Builder source-folder
saving is present as a developer prototype, off by default and not yet
qualified.

Interactive ground fog wakes are in the build but not enabled and have no
in-game effect yet.
## 2026-09-07

### Mars weather: continuous transitions and a real-time clock

- Fog, ambient, sun diffuse and sun power no longer snap when the weather
  changes rung. The atmosphere contribution read only the *incoming* preset at
  weight `Blend`, and `SetPreset` restarts `Blend` at 0, so every change dropped
  the whole atmosphere back to the bare mission baseline for a frame and then
  ramped the new preset in over 18-30 seconds. `CRWeather` now keeps a weight per
  live preset and only ever moves ramp targets, which makes a change continuous
  by construction — including a change that interrupts a transition still in
  flight, which a single incoming/outgoing pair cannot express.
- The weather clock now comes from `GetTime()` instead of the caller's fixed
  `1.0 / M.TPS`. `Update` runs once per rendered frame, so that delta was a frame
  count: at 120 fps the weather ran six times real speed, rungs whose dwell is
  35-160 s re-rolled every 6-25 s, and gusts fired several times a second. This
  is what made the atmosphere snap repeatedly rather than occasionally.
- A preset displaced part way through a transition no longer strands its particle
  systems in the scene. The sweep only ever matched a single `Previous`, so those
  systems stayed for the rest of the mission at zero weight.
- `Tools/TexturesAndSky/Test-CRMarsWeather.lua` asserts atmosphere continuity across a preset
  change and across an interrupted transition, and that no particle system
  outlives the preset that owns it.

### Mars weather for misn04

- Added `CRMarsWeather`, a Mars weather director layered on `CRWeather`. Weather
  now walks a five-rung ladder (calm, breezy, rising, storm, severe) one rung at
  a time, biased toward a target the mission sets. Integer crossings swap the
  preset; the fractional ladder position drives wind, sensors and visibility, so
  those slide through a transition instead of stepping when the preset changes.
- Wind is live rather than a preset constant: a prevailing bearing that wanders
  under a turn-rate cap, a base speed from the ladder, and discrete gusts with a
  rise/hold/fall envelope that also veer the bearing as they pass. `CRWeather`
  gained a wind override so the dust follows it -- steering emitter direction and
  scaling emitter velocity, because a gust that only changes particle *count*
  reads as a density flicker rather than as wind.
- Added dust devils: world-placed, spawned upwind of the player, drifting
  downwind and re-sampling terrain height, spinning up and down through their
  emission rate. They only form on the calmer half of the ladder, which is
  physical rather than a budget dodge.
- Added three Mars presets (`MarsHaze`, `MarsDustRising`, `MarsDustStormSevere`)
  and extended `MarsDustStorm` with a ground-hugging sheet-dust layer, a haze
  layer and a gust envelope. New particle templates: `CR/Weather/MarsHaze`,
  `DustSheet` and `DustDevil`.
- Weather now degrades sensors. Radar range, radar refresh and velocity jamming
  scale with storm severity through a **new gameplay-modifier hook** in
  `Environment`, so `ProcessObjectNightEffects` stays the single writer. A direct
  write would have been clobbered within the second, and worse, would have been
  captured as the craft's stock baseline and made the degradation permanent.
- Wind adds a small lateral component to gravity, so a gale is felt through the
  controls and unguided ordnance drifts downwind. Capped, opt-out, and restored
  on shutdown.
- Wired into misn04. Weather beats are recomputed from mission state each frame
  rather than latched, so a mid-mission save lands on the right weather; the one
  exception is the set piece, where the final CCA wave arrives inside a forced
  severe storm.
- Fixed a latent save-load bug in `CRWeather`: loading a save rebuilds the Ogre
  scene and destroys every particle system, but `LiveSystems` still named them,
  so the next preset application "retargeted" systems that no longer existed and
  the weather silently never rendered again. Added `CRWeather.ResetSystems()`,
  which the load path now calls.
- Fixed both `Environment` modifier loops iterating a list they mutate: a
  throwing modifier is unregistered from inside the loop, and `table.remove` on
  the live list shifted the next entry past the cursor and skipped it.

### Reactive presentation and dynamic weather (first pass)

- Added `CRWeather`, a proper atmospheric weather controller. Weather is now
  camera-centred Ogre particle systems plus fog, sky and lighting state, not
  scripted explosion effects. Six data-driven presets ship: MarsDustStorm,
  LunaLightSnow, EuropaBlizzard, VolcanicAsh, FurySporeStorm and
  AcidRainVisual, with crossfaded transitions, gust phases, a shared wind
  vector, and lightning as an illumination event rather than an object.
- Added `CRReactive`, a shared reactive-presentation layer. Impacts now produce
  weapon-specific particles at the contact point and a directional first-person
  reaction on the player's craft; craft progress through persistent damage
  bands with their own smoke, sparks and arcing; status lighting dims and
  flickers as damage rises; and weapon heat accumulates and decays per shot.
  None of it changes damage, balance or AI.
- `Environment` gained a modifier hook so fog and sun state keep exactly one
  writer. Weather contributes into Environment's own per-frame targets instead
  of issuing competing renderer writes, which is what would otherwise show up
  as flicker during a storm.
- Both systems are bounded by design: precipitation is a camera-local volume,
  off-screen storms stop simulating, impact effects reuse a fixed pool, damage
  VFX are capped and distance-gated, and health polling walks a rotating slice
  so a large battle costs the same per frame as a small one.
- Both systems release everything on mission teardown -- particle systems,
  material overrides, emissive clones, the sky swap, and the ordnance callback
  chain -- so nothing carries into the next mission.
- Damage-state materials and cockpit animations are named but not yet authored.
  The systems check for them and skip what is missing, so everything else runs.
  `Docs/CR_REACTIVE_PRESENTATION.md` carries the wiring guide and asset list.

## 2026-09-05 (third update)

### OpenShim 1.0.0.17

**Several settings were quietly doing nothing.** On a default install, two
internal timers that most of OpenShim's per-frame and per-tick work hangs off
were switched off along with an unrelated chunk-rendering option. The headlight
controls were the most visible casualty: turning player or AI headlights on,
picking a colour, or choosing a beam shape had no effect at all, because the
code that applies them never ran. The radar layout fix, the multiplayer flag
fallback, the satellite fog-of-war sync and the periodic multiplayer safety
check were in the same boat. All of them work now. If you tried the headlight
settings before and concluded they were broken, they were -- try them again.

**New, off by default: a flashlight on your pilot.** When you are on foot your
pilot can now carry a spotlight that points where you look. Battlezone only
ever gave lights to vehicles, so this is a new one, built the same way the game
builds a vehicle headlight.

Turn it on with `[SinglePlayer] PilotFlashlight = 1`, or from the OpenShim
Settings page, which also has colour and beam-shape rows. The ini additionally
exposes `PilotFlashlightOffset`, `PilotFlashlightPitch` and
`PilotFlashlightBone` if you want to move the light off your eye line -- for
example to sit it low and to the right like a torch held in one hand.

It is single-player only and stands down for the duration of a network game.

## 2026-09-05 (second update)

### OpenShim 1.0.0.16

**Fixes a crash that could end your game mid-match.** Typing `/nickname` (or
its `/name` alias) during a multiplayer match could terminate Battlezone
outright. The lobby screen and its widgets are destroyed when a match starts,
but the display refresh that runs after every accepted rename was still
handing one of those destroyed widgets to the engine. It only checked that it
had a pointer, not that the pointer still pointed at anything.

This is worth spelling out because the obvious workaround did not work: the
refresh ran outside the live-nickname setting, so turning that setting off did
not protect you. If you have had an unexplained multiplayer crash shortly after
someone changed their name, this is a likely cause.

**Renaming now tells you the truth.** Changing your multiplayer name mid-session
used to report "applied live". It was not applied live -- no other player ever
saw the new name. The name is read only when a connection is authorised, so
changing it afterwards did nothing until you reconnected. It now says it has
been saved for the next connection, which is what actually happened.

**Optional, off by default: renaming without restarting.** Setting `[Network]
ReauthOnNicknameChange = 1` lets a rename made in a lounge or lobby re-authorise
your existing connection, so the new name appears to other players without
restarting the game. It is experimental and deliberately off. It does nothing
during a match, and it never reconnects you on its own. Leave it off unless you
are helping test it.

## 2026-09-05

### OpenShim 1.0.0.15

No change to how the game plays. This release adds an opt-in diagnostic and
refreshes the public roadmap; if you are not chasing a specific multiplayer
bug, there is nothing here you need to turn on.

**Multiplayer player-kill research trace.** Redux records a multiplayer death
against a *team* rather than against the object that fired, so killing another
player and killing that player's AI wingman look identical to the scoreboard.
A new `[Diagnostics] TracePlayerKills` setting writes one compact record per
authoritative death with the candidate ownership fields for both victim and
killer, plus how confidently the death can be tied back to the last damage
event. It is off by default and none of its hooks are installed unless it is
switched on. It changes no scoring and no career statistics, and what it
prints is a hypothesis being tested, not a verdict -- an object is never
called player-controlled merely because its team has a network player, since
wingmen share their owner's team.

**Roadmap corrections.** The Splinter multiplayer payload-duplication entry
carried a root cause that turns out to be contradicted: the deployed producer
clears its payload's send flag immediately after building it, and the send
path only handles a nonzero flag, so that payload is never transmitted and the
other peer is not receiving a duplicate of it. The bug report stays open, but
the explanation was wrong and the fix people kept proposing would not have
helped. The two Daywrecker entries are now marked as blocked on a two-peer
capture rather than on further static analysis.

**Platform support is now stated on the Workshop page.** Windows and Linux are
both supported, on Steam and on GOG; Linux and Steam Deck run the same 32-bit
Windows files through Proton rather than a separate build.

## 2026-09-03

### OpenShim 1.0.0.14

- Fixed Enhanced renderer resources being reported as unavailable when they
  were supplied by the active Campaign Reimagined Steam Workshop mod rather
  than copied beside the game executable. OpenShim now validates the same
  addon, mod, packaged-mod, and Workshop content roots that Redux loads.

## 2026-09-02

### OpenShim 1.0.0.13

Updated the bundled OpenShim DLL to 1.0.0.13.

**The Options page is reachable again on affected installs.** A previous release switched every OpenShim setting off by default, including the two keys that are not features but the way you reach every other feature. On an install that received those defaults the OpenShim Options page did not appear at all, so there was no way to turn anything back on without editing `openshim.ini` by hand. The shipped defaults were corrected the next day, but the config-migration version was never advanced, so existing installs kept the broken values and no later update could repair them. This release advances it and reopens both pages. A setting you deliberately changed yourself is left alone.

**Career statistics now work everywhere, with no scripting.** Kills, deaths and missions played are recorded across single player and multiplayer without any mission needing to implement tracking, written to a local `career_stats.cfg`. Nothing is uploaded anywhere. It is on by default and can be switched off, and there is a two-click Reset Career Stats row beside it that keeps a backup of the previous record. Previously only multiplayer was tracked natively and single player relied on campaign scripts.

**Stock Factions host rule.** New `[Network] StockFactionsOnly` (off by default) restores the restricted multiplayer starting-vehicle pool that Battlezone 1.5 offered when Any Nation was turned off. Redux merged the two 1.5 pools into one and removed the choice. This only ever removes factions from the list; it can never add a craft, and a map that supplies its own vehicle list still wins.

**Fixed a crash when quitting a mission.** The first-person pilot tracer could follow a scene manager that had already been destroyed and take the process down with it.

**The main menu now shows the OpenShim build version** next to the game version, so you can confirm which DLL is actually loaded.

Also included: a native event layer that these features are built on, and an opt-in walker cockpit diagnostic that is off unless you enable it.

## 2026-09-01

### Legacy terrain restored from the original Battlezone 1.5 heightmaps

- Added unsmoothed `.hg2` terrain for 36 stock campaign maps, converted directly
  from the Battlezone 1.5 `.hgt` originals. Redux normally cooks legacy `.hgt`
  at load time and finishes with a 3x3 box blur, which rounds off authored
  stair-steps, mesa rims and ridge lines. These files perform the same 2x
  piecewise-planar upsample the engine does and skip that blur, so every
  original 1.5 height sample is reproduced exactly and the geometry between
  samples is the surface the 1998 engine actually rendered.
- Redux loads `.hg2` in preference to `.hgt`, so no `.trn` or mission change is
  needed; the terrain is simply no longer smoothed.
- `misn02b` is a deliberate exception to "matches stock": Rebellion shipped
  hand-modified terrain there rather than a conversion of the 1.5 map, so this
  reverts that mission to the authentic 1.5 geometry.


## 2026-08-30

### OpenShim 1.0.0.9 and conservative player defaults

- Updated the bundled OpenShim DLL to 1.0.0.9. The native OpenShim Options and
  keybinding pages now render distinct value buttons and reliably receive row
  clicks. Raw Mouse Input is available directly on the Options page and remains
  off by default.
- Workshop installation now deliberately replaces `openshim.ini` with the
  complete conservative player preset, where OpenShim features and diagnostics
  are opt-in. The previous file is retained as `openshim.ini.pre-workshop.bak`.
- Added the OpenShim Enhanced renderer resources and the four native Options UI
  tiles to the Workshop package so the DLL cannot be paired with missing data.

## 2026-08-23

### Settings split: engine options moved to openshim.ini

The campaign's settings file is now strictly campaign settings. Options that
are implemented by the OpenShim patch itself -- and therefore work with or
without Extra Utilities, in the stock campaign, Instant Action and custom maps
alike -- have moved to `openshim.ini`, where they are documented in full.

Moved out of `campaignReimagined_settings.cfg`:

| Was (campaign setting) | Now (openshim.ini) |
| --- | --- |
| `UnderAttackAlertMode` | `[Display] UnderAttackAlert` |
| `TargetReticlePopupMode` | `[Display] TargetPolicy` |
| `TurretAimPitchEnabled` | `[SinglePlayer] TurretAimPitch` |
| `AttackRevealEnabled` | `[SinglePlayer] AttackRevealPerceivedTeam` |
| `BomberAiRangeEnabled` | `[SinglePlayer] BomberAiRange` |
| `AiOdfGameplayTuningEnabled` | `[SinglePlayer] AiOdfGameplayTuning` |

The first four already existed in `openshim.ini`; the campaign was setting them
a second time through Extra Utilities and winning, so the setting you chose in
the OpenShim Options page was silently overridden while the campaign was
loaded. That no longer happens. `BomberAiRange` and `AiOdfGameplayTuning` are
new `openshim.ini` keys -- the features were always native, but until now the
only way to switch them on was the campaign.

The **Attack Beep** and **Hit Reticle** rows are gone from the campaign's PDA
settings page. Both live on the OpenShim page of the Options screen and in
`openshim.ini`.

Two settings were removed outright: `HowitzerVolleyEnabled` and
`WeaponMaskCarrierBiasEnabled`. Neither has done anything for some time -- the
patch reads neither value -- so they were dead switches on the menu.

Existing settings files need no migration: the removed keys are ignored on load
and dropped the next time settings are saved.

### Unchanged

Everything the campaign actually implements stays where it was -- lighting
modes, headlights, subtitles, the PDA overlay and its colours, radar scale,
team colours, auto-repair, pilot mode, scavenger assist and the Lua autosave.
Those depend on Extra Utilities and are campaign behaviour, not engine
behaviour.

## 2026-08-20 (experimental, visual validation pending)

### DX11 Enhanced dynamic-light audit

- Confirmed that Enhanced High already accepts up to 24 lights per renderable;
  Ogre's default value of eight acts as a sentinel and does not truncate this
  ordinary non-iterated pass path. No CR material or shader change was needed.
- The paired OpenShim experiment contribution-ranks the existing candidate list
  with deterministic tie-breaking and small cutoff hysteresis. Classic and DX9
  behavior remain unchanged.
- Native tests, all 208 DX11 SM4 shader permutations, and an unattended runtime
  probe pass. Interactive visual/frame-time acceptance is still required.

## 2026-08-17

Covers everything since the 2026-08-15 Workshop upload.

### AutoSave

- **AutoSave now actually runs.** OpenShim's own autosave has been present and
  fully wired for some time — settings, interval, mission detection, the lot —
  and had never executed once. The shim asks "is this a supported build?" before
  starting it, and the answer was hardcoded to no: the version check ran, passed,
  and then never recorded that it had passed. Any AutoSave you have been getting
  came from the campaign's bundled Lua script, not from the patch.
- With that fixed, AutoSave works in **any** single-player content — the stock
  campaign, rewritten missions, custom maps, Instant Action — with no dependency
  on Lua or Extra Utilities. It writes a rolling recovery slot roughly ten
  seconds into a mission and every two minutes after that, and never while you
  are paused, in a menu, or in edit mode.
- It also stays out of the way of the Lua autosave rather than fighting it: if
  something else updates the save, OpenShim notices and waits its turn.
- Turn it on or off and set the interval (1, 2, 3, 5 or 10 minutes) from the
  OpenShim page of the Options screen. Both apply immediately, no restart.
- AutoSave is a *recovery* slot, not a replacement for saving. It is one rolling
  file and it overwrites itself. Keep making your own saves.

### Single-player fixes

These shipped in the last build's source but were left out of its notes.

- **Smart reticle range no longer disturbs anything else.** The reticle's range
  was being written into a constant the compiler shares between many unrelated
  parts of the engine, so changing it altered that value everywhere it was used,
  not just for the reticle. The reticle now reads its range from a private
  location of OpenShim's own, and stands down and leaves the shared value alone
  if the code does not look the way it expects. This also makes reticle
  convergence aim where it should, since that range is what caps how far down
  the sight the aim point can land.
- **Jump-snipe crouch restored for real.** The player-object lookup it depends on
  was only ever set up inside a diagnostic probe that is off unless a developer
  environment variable is set, so it silently did nothing in normal play.

### Multiplayer netcode

- The shim now applies the full network tuning block itself. It previously set
  only the four auto-kick values and left the send-rate governor and the
  bandwidth floor/ceiling to `net.ini` — and `net.ini` does not reliably reach
  the game, because Battlezone only parses that file for the session's active
  mod. A match on 2026-08-12 was measured collapsing to 4,000 bytes/sec, the
  stock floor, while `net.ini` asked for 16,000. All ten values are now written
  directly, so the tuning actually takes effect.
- The practical effect: the send rate no longer collapses to a trickle after a
  bad stretch and then take minutes to recover. The floor is four times higher,
  the ceiling no longer throttles a healthy connection, and recovery now runs
  twice as fast as back-off instead of five times slower.
- Fixed a bug that could jump your send rate tenfold in the middle of a match.
  The shim watches for the value the game writes at match start and raises it;
  it was also matching that same value when the rate simply fell that far during
  a bad patch, and treating it as a new match. Those two cases are now told
  apart, and both are logged so the difference is visible.
- Every network address the shim writes is now checked before it is written. If
  a game update moves one, that value is skipped and reported rather than
  written blind.
- The shim now measures its own outbound traffic — peak packets per second and
  how long it spends bursting. This is what separates a normal session from one
  where a connection is flooding, and until now nothing recorded it.

Thanks to the PiercingXX Battlezone netcode-patch project, whose field testing
established most of the above.

### Diagnostics

- Relay and lobby-server logging is now a single switch: `RelayLogging` in the
  `[Diagnostics]` section of `openshim.ini`. It captures the lobby connection,
  the peer-routing negotiation, and the underlying traffic together, and now
  says in the log whether it started — previously "logging was off" and "logging
  was on but caught nothing" looked identical in a report.
- Two further switches for deeper work: `RelayLogAllControl` records the whole
  lobby conversation rather than just the routing messages, and
  `RelayLogDatagrams` records every packet on the relay ports unsampled.
- Map-list and jump-snipe tracing are now normal INI settings instead of
  environment variables only.
- `net.ini` is rewritten to document every setting it accepts, what each one
  does, and the evidence behind the chosen value. `openshim.ini` documents the
  new diagnostics.

Privacy note: relay logs record public addresses, account identity and lobby
metadata for everyone in the session, not just you. They are off by default.
Read one before sharing it.

## 2026-08-15

Covers everything since the 2026-08-06 Workshop upload.

### Destruction Chunks
- Buildings and vehicles now break apart into their real modelled pieces in many
  places that previously threw generic rock debris. The number of visible pieces
  falling back to a generic placeholder dropped from 177 to 62.
- Fixed the Hadean relic buildings, whose models name their pieces after
  modelling-tool nodes rather than the names the game asks for. The correct
  mapping was recovered by matching each Redux piece against the original
  Battlezone geometry of the same building.
- Fixed the NSDF hangar, which shipped every piece under a duplicate bone name
  and so exploded entirely into placeholders.
- Added the missing Black Dog storage bay and second barracks pieces, and the
  NSDF/Black Dog landing pad piece whose model bone carries a stray underscore.
- Black Dog buildings now use their own textures when they shatter instead of
  borrowing the NSDF equivalents.
- Chunk pieces keep the shading the artists authored. A toolchain change had
  started rebuilding normals from scratch, which shades blocky debris as though
  it were smooth.
- Interior caps are generated for the new pieces, so freshly broken chunks read
  as solid rather than hollow shells.

### AutoSave
- The AutoSave button on the load screen now names the mission it will restore
  instead of just reading "AutoSave". This works without EXU installed.
- Career statistics no longer file every autosave-resumed session under a single
  bogus mission.

### Rendering (DX11 Enhanced)
- Static image-based lighting across base and terrain shaders, with a neutral
  reference asset set.
- Legacy-PBR lighting for base and terrain, with terrain tuning that preserves
  emissive surfaces across level-of-detail changes.
- Atmospheric rendering pass, and an experimental linear-light colour path.
- PDA and EXU overlays render correctly on DX11: programmable overlay and font
  materials, a tint shader, and a corrected panel vertex input layout.
- Added a DX11 shader validator and wired it into CI, plus a colour-space audit
  and runtime probe.

### Missions
- Scripted enemies in missions 02B, 03, 04 and 05 are kept out of the general AI
  pool, including across save and load.
- Restored Mission 04's fallback defender position and fixed an overlay call left
  behind by an ownership refactor.

### Multiplayer and Engine
- Lobby name panel: clicks register, long names truncate correctly, and renaming
  applies at connect time.
- Ogre runtime resolver and an animation/render overhead profiler for diagnosing
  performance.
- HD terrain path and semantic terrain streaming, opt-in.
- `openshim.ini` is now an exhaustive configuration reference and runtime feature
  gates are driven from it rather than environment variables.
- Observational network instrumentation for diagnosing multiplayer issues; it
  records nothing without being explicitly enabled and redacts identities.

### Housekeeping
- Retired legacy scripts, hardened the campaign runtime, and defined the
  project's actual scope in the README.
- Workshop publishing is automated and the capped chunk-mesh tree is routed
  through deploy correctly.

## 2026-07-16

### PDA Navigation and Readability
- Reorganized the PDA into `COMBAT`, `RECORDS`, `LOGISTICS`, and `SYSTEM` groups with short contextual sub-tabs.
- Reordered pages around player workflow while retaining all seven views and their existing controls.
- Streamlined the unit, target, career, command, queue, and loadout readouts; weapon details now use an Up/Down inspection cursor instead of expanding every hardpoint at once.
- Split Settings into focused `Interface`, `Lighting`, `Audio & Alerts`, `Assistance`, `Saves`, and `System` categories while preserving continuous Up/Down navigation through every option.

### AutoSave Notice
- Extended the `Autosaving...` notice to five seconds and moved its dedicated EXU overlay to the bottom center of the screen.

## 2026-07-13

### Neutral Hit Reticle
- Restored the persistent PDA `NEUTRAL ONLY` hit-reticle option now that OpenShim reads the Redux GameObject team through the correct `+0x18` interface subobject.
- Saved mode `2` values are preserved and applied again instead of being migrated back to `DEFAULT`.

## 2026-07-12

### Empty Craft Running Lights
- Added a persistent `Empty Craft Lights` PDA setting. By default, valid craft without a pilot now use an Ogre material variant with emissive lighting disabled; enabling the setting restores normal emissive running lights on empty craft.
- The runtime visual pass uses `IsAliveAndPilot()` and reapplies the occupied emissive variant when a pilot enters the craft.
- Added an optional persistent `Light Pulse` PDA setting. In enhanced lighting mode, occupied/emissive material variants now use a slow 2.4-second shader intensity pulse while empty variants remain black.
- Added a persistent `Star Twinkle` PDA setting. The dedicated `STARS.MAP` pass now uses the campaign Ogre sky shader and gives star cells independent, time-driven brightness variation without per-frame Lua updates.

## 2026-03-24

### Mission Startup Hang Fix
- Fixed a mission-start hang that reproduced on `misn02b.bzn /edit` after `Game Simulation Initialized` completed.
- Root cause: startup still had two blocking `bzfile` read paths. `PersistentConfig` could scan the live `bzlogger.txt` stream while the game was still writing it, and `CareerStats` could open a missing `career_stats.cfg` as a zombie handle and then hang on the first read.
- `PersistentConfig` now relies on `exu.GetSteam64()` for Steam identification and keeps the `bzlogger.txt` fallback disabled until a non-blocking reader exists.
- `CareerStats` now checks file existence before opening `career_stats.cfg`, which avoids the zombie-handle read hang while preserving normal stats loads when the file is present.

## 2026-03-16

### Subtitle Overlay Migration
- Ported mission subtitles from the legacy subtitle DLL path to the built-in EXU/Ogre overlay runtime, while keeping the old DLL submission path as a fallback.
- Reworked subtitle rendering to use PDA-style overlay panels/materials instead of the previous shell-style subtitle window.
- Wired subtitle pause/suspension, opacity, and font scaling to the same persistent PDA settings used by the rest of the HUD.

### Target Page and Weapon Selection
- Updated the PDA `TARGET` page to use `exu.GetSelectedWeaponMask()` so it shows the player's currently selected weapons instead of collapsing to the top weapon slot.
- Added per-weapon in-range markers against the current target using the selected-weapon mask path.

### AutoSave HUD
- Moved the `Autosaving...` notification to a compact bottom-left overlay layout.
- Added an immediate mission-start autosave trigger when autosave is enabled so the overlay can be verified without waiting for the interval timer.

### HUD Settings
- Added a persistent `Radar Size` PDA setting backed by `exu.GetRadarSizeScale()` / `exu.SetRadarSizeScale()`.
- Reapply the saved radar size automatically if the stock HUD scaling menu overwrites the live radar layout scale.

### Verification
- `luac -p _Source/Scripts/ScriptSubtitles.lua`
- `luac -p _Source/Scripts/PersistentConfig.lua`
- `luac -p _Source/Scripts/AutoSave.lua`

## 2026-03-09

### PDA / Weapon HUD Expansion
- Reworked the weapon HUD into a multi-page PDA with `STATS`, `TARGET`, `SETTINGS`, and `PRESETS` pages.
- Moved the PDA panel to the left-middle of the screen and scaled it from EXU HUD/UI scale, screen aspect, and user size presets.
- Added PDA settings for text size, window size, and HUD color presets (`dark green`, `green`, `blue`, `white`).
- Added page navigation on `[` and `]`, plus arrow-key editing for `SETTINGS` and `PRESETS`.
- Added stock menu sound effects for PDA page changes and interactive settings changes.
- Updated the in-game help text to document the new PDA controls.

### Targeting and Weapon Data
- Added reticle-aware aim fallback so the PDA updates immediately from `GetReticleObject()` or `GetReticlePos()` when there is no explicit target lock.
- Added a dedicated `TARGET` page with unit name, target distance, closure/ETA, speed, ammo, hull, and hardpoint summaries.
- Improved weapon stat extraction to read `CannonClass` timing/range fields and ordnance damage correctly for cases like `gtminis2.odf`.
- Added cached ODF-driven weapon stats for range, damage, DPS, shot delay, shot speed, and ballistic detection.
- Added elevation-adjusted ballistic range estimation so mortar-style weapons show a more realistic effective range versus uphill or downhill targets.

### Unit Presets
- Added a `PRESETS` PDA page that inspects live recycler/factory build lists and armory upgrade pools.
- Added persistent per-unit, per-slot loadout presets sourced from actual armory powerups and mapped back to weapon ODFs.
- New player-built units now receive preset weapons on creation and charge a positive-only scrap surcharge when the preset is applied.
- Preset application is now gated by nearby production structure proximity so mission-spawned allied units are far less likely to be modified accidentally.
- Added `Armory not available` handling when no valid armory exists.

### Subtitle Runtime
- Bundled an updated `subtitles.dll` with channelized subtitle layout support used by the PDA window.

### Verification
- `luac -p _Source/Scripts/PersistentConfig.lua`

## 2026-03-08

### AI and Mission Fixes
- Fixed `aiCore` enemy-team selection so neutral `team 0` is no longer chosen as a primary enemy target set.
- Stopped misn04 CCA AI from fixating on neutral geysers during base assault behavior.
- Updated scripted mission control flow so player-team (`team 1`) command wrappers default to priority `0` and no longer steal unit control.
- Fixed misn04 player wingman scripted patrol and retreat orders to use commandable priorities.
- Fixed wingman auto-repair command restore priority so restored orders do not come back as uncommandable for player-owned units.

### Player Howitzer Improvements
- Added player howitzer range-assist behavior: attack orders issued against out-of-range targets now move the unit into firing position and resume attack automatically.
- Reworked the howitzer assist to use the currently equipped weapon and live weapon mask instead of a fixed hardcoded range.
- Added ODF-driven range probing for active weapons with fallbacks for direct range fields, projectile travel distance, and ballistic estimation.
- Fixed the helper ordering bug that caused `aiCore.lua` to error when loading before the `aiCore` table was initialized.

### PDA / Weapon HUD
- Moved the weapon details HUD into a right-side, vertically centered PDA-style panel.
- Added screen/aspect-aware panel sizing using EXU resolution helpers when available.
- Added player speed readout in meters per second.
- Added target closure rate and ETA when a valid hostile target is selected.
- Rebound the PDA / weapon HUD toggle from `Ctrl+S` to `Y`.
- Updated the in-game help overlay to match the new `Y` binding.

### Verification
- `luac -p _Source/Scripts/aiCore.lua`
- `luac -p _Source/Scripts/misn04.lua`
- `luac -p _Source/Scripts/PersistentConfig.lua`
- Fixed network V help and Z give shortcuts while the co-op PDA is closed; chat and navigation gating remain intact.
