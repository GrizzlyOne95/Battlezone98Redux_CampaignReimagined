# Support-unit cockpits

Own cabins for 28 units that used a shared or stock interior: rocket tanks (`bvrckt`, `svrckt`), howitzers, turrets, APCs, tugs, minelayers, scavengers, repair units and `svsav`. Production and construction units keep theirs.

- Builder: `Tools/CockpitsAndRigs/supportcockpits.py` (`CONFIG` holds one line per unit), run with `Build-SupportCockpits.py [unit ...] --jobs N`.
- Every cabin is made from the four faction kits (`References/CockpitKits/*.npz`, `<faction>ckit_{d,N,s,e}.dds`). Name plates and weapon keys come from the unit and its hardpoint types.
- The exterior is the unit's own mesh, seen from its real eye and cut by the cabin box. Hoods that pass just under the eye get a higher, shorter dash so the real surface runs on from it. Parts the engine turns by itself (guns, rotors) come whole, on their own bones.
- `nobones` leaves out hull parts that only show as floating edges from that eye: exterior faces are one-sided and were never meant to be seen from inside.
- `longer` (`avturr`, `bvturr`) draws the gun barrels longer than on the vehicle, in the cabin only: the real ones end about 60 degrees left of the gunner, off the screen. The barrels keep the bones that recoil; `cockpitFlashOffset<N>` in the ODF moves the pilot's muzzle flash to the drawn muzzles.
- `_c` meshes (howitzers and turrets except `cvartl`) are the engine's own first-person slot; the others use `<unit>_cockpit.mesh`.
- `cvartl`: the stock eye is rolled half a turn, so the undeployed unit drove upside down. The view takes its roll from the VDF, not the skeleton; `Build-UnitAnimSlots.py` ships a `cvartl.vdf` with the camera part upright.
- Each folder's `build.json` records sources, outputs, layout, panels and hull provenance. Check with `Test-SupportCockpits.py`.
- Gun recoil is a later stage: see `References/WeaponRigs`.
