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
