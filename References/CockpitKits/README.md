# Faction cockpit kits

Modelled, Substance-painted cockpit parts for the NSDF, CCA, CRA and Black Dog
cabins. They replace the generated panel sheets. No generated images; lettering
is stencil-cut from the game's own font, badges and insignia are existing art.

- `avckit.npz` / `svckit.npz` / `cvckit.npz` / `bvckit.npz`: kit modules
  (positions, normals, UVs) exported from the authoring kits. Runtime maps:
  `<kit>_{d,N,s,e}.dds`; materials in `Materials/CR_cockpit_kits.material`.
- `Tools/CockpitsAndRigs/cockpitkit.py` places modules, `kithardware.py` holds
  the per-cabin board layout, `kitcabins.py` the cabins, `kitchecks.py` the
  shared test checks (panel fit, stretch, part scale).
- NSDF: petrol metal, cyan displays. CCA: cream enamel and teal, analog dials,
  amber scope. CRA: olive and red, green CRTs, Chinese lettering. Black Dog:
  near-black armour, red dials, red and black hazard stripes, no screens.
- Weapon keys carry the **hardpoint type** (CANNON, ROCKET, MORTAR, SPECIAL),
  never a weapon name: the player can change the weapon. `HARD` in
  `kithardware.py` lists each unit's hardpoints in order.
- `KitHardware.dress()` puts hazard rails, an insignia hatch, grab handles and
  stencils on bare walls the pilot can see, clear of the instruments.
- Cabins using a kit: `avfigh avhraz avltnk avrckt avtank avwalk`, `svfigh
  svhraz svltnk svtank svwalk`, `cvfigh cvhraz cvhtnk cvltnk cvmru cvrckt cvtnk
  cvturr cvwalk`, `bvhraz bvltnk bvraz bvrdev bvtank bvwalk`. The other
  howitzer and turret cockpits are stock-style and unchanged.

Gun arms on the Sasquatch and Black Dog walker are placed from the **stock**
`avwalk.vdf`. CR's copy later moved the firing points to the exterior muzzle, and
building from it shifts the approved arms 0.85 m forward and 0.55 m down.

After a cabin rebuild: commit the pre-rig mesh, pin that commit under
`stage_revisions` in `References/WeaponRigs/models.json`, then run
`Build-WeaponRigs.py --models <unit>`. The builders also rewrite the vehicles'
`CR_*_cockpit.material` files (dropping the baked `ACTMap` lines) and
`Assets/ModelFixes/{avltnk,bvltnk}.mesh`; restore those unless the change is
meant. Pinned commits need a merge commit, not a squash.

## Moving instruments

Every kit cabin has one extra submesh, material `<kit>Live`, always the last: radar, needles, bars, horizon, lamps and
caption tiles, drawn by `Shaders/CR_cockpit_live.hlsl` over the painted panel. It moves by itself; with EXU,
`Scripts/CRCockpitLive.lua` (called from `PersistentConfig.UpdateInputs`) feeds it the ship's real state.
Hull damage: `CRSurfaceEffects.CockpitDamage` hands over the cabin's own flicker, brownout, soot and arc values, and
`HURT=1` in the shader applies them to the instruments. Change an effect in the cabin shaders, change it there too.

| Instrument | Shows |
|---|---|
| HULL, OIL | hull |
| AMMO, PRESS | ammunition |
| TEMP, COOL, HEAT, COOLANT | engine heat: speed plus hull damage |
| VOLTS | steady, dips when a gun fires or a hit lands |
| Engine bars, PUMP | speed; the left and right bars part in a turn |
| Radar | friends, and enemies the ship's radar could see: in range, not cloaked, no hill between |
| CANNON, ROCKET, MORTAR, SPECIAL | the types of the selected weapons |
| The weapon keys numbered 1 to 5 | the selected hardpoints, one key each |
| ARMED or SAFE, LOCK, BRAKE | weapon ready, a target is set, standing still |
| COMM, RADIO | blink and swing while someone talks |
| HULL, AMMO, ENG L, ENG R | off until low, then blinking |

- `Tools/CockpitsAndRigs/Build-LiveCockpits.py [mesh stem ...]` adds the layer. It is the **last** stage: run it after any
  cabin or weapon-rig build, then `Test-LiveCockpits.py`. It finds the instruments by their place in the kit sheet, takes
  the modelled needles out of the index list and records them in `References/LiveCockpits/build.json`.
- Earlier-stage tests read a cockpit through `livecockpits.still()` (`shared.read_still`), which gives back the mesh as it
  was before this stage. Use it in any new cockpit test or builder that reads a shipped kit cabin.
- The caption tiles are numbered alike in `livelayer.TILES` and `CRCockpitLive.lua`; the test compares them.
  The numbered weapon keys are `HARD1` to `HARD5`: the layer finds them above the printed numbers, and the test holds them against
  the ship's `weaponHard` lines.
- OpenGL has no program: the instruments stay dark there.
