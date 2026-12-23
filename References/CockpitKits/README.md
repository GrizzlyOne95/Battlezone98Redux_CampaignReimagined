# NSDF and CCA cockpit kits

Modelled, Substance-painted cockpit parts for eleven NSDF and CCA cabins. They
replace the generated panel sheets (`crvatkp`, `crvstkp`, `crvarcp`, and the `crvascp` /
`crvsmcp` uses in those cabins). No generated images; lettering is stencil-cut
from the game's own font, and the badge is existing art.

- `avckit.npz` / `svckit.npz`: kit modules (positions, normals, UVs) exported
  from the authoring kit. Runtime maps: `avckit_{d,N,s,e}.dds` and
  `svckit_{d,N,s,e}.dds`; materials in `Materials/CR_cockpit_kits.material`.
- `Tools/CockpitsAndRigs/cockpitkit.py` places modules, `kithardware.py` holds
  the per-cabin board layout, `kitcabins.py` the cabins, `kitchecks.py` the
  shared test checks (panel fit, stretch, part scale).
- NSDF: petrol metal, cyan displays. CCA: cream enamel and teal, analog dials,
  amber scope; the Flanker, light tank and Golem cabins use cream housings.
- Cabins using a kit: `avfigh avhraz avltnk avrckt avtank avwalk svfigh svhraz
  svltnk svtank svwalk`. Black Dog and CRA cabins, and the stock-style howitzer
  and turret cockpits, are unchanged.

Gun arms on the Sasquatch and Black Dog walker are placed from the **stock**
`avwalk.vdf`. CR's copy later moved the firing points to the exterior muzzle, and
building from it shifts the approved arms 0.85 m forward and 0.55 m down.

After a cabin rebuild: commit the pre-rig mesh, pin that commit under
`stage_revisions` in `References/WeaponRigs/models.json`, then run
`Build-WeaponRigs.py --models <unit>`. The builders also rewrite the vehicles'
`CR_*_cockpit.material` files and `Assets/ModelFixes/avltnk.mesh`; restore those
unless the change is meant. Pinned commits need a merge commit, not a squash.
