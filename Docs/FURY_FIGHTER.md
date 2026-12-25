# Restored Fury fighter prototype

Owner request, 16 October 2026: restore the cut `hvraz` as a primary enemy in
NSDF Missions 14 onward, give it balanced custom Fury weapons, review its texture,
and investigate the reported destruction crash.

## Source and asset contract

Since 24 December 2026 `crfraz` is an original HD model (9,522 triangles) that keeps the old ship's outline. It
replaces the mesh, skeleton, VDF, GEOs, textures and material. It is not a pass over the old mesh: never regenerate
it from the old port.

- One skin, sixteen parts named `cfr11*`. The mesh bends between the parts: claw tips are class 67 (they curl on
  throttle and steering), wings and fin class 68 (they sway on steering), the root class 66 rolls on strafing. The
  engine animates at most eight class 67 parts; this ship has four.
- The six `...NacelleRun/Jump` and `rollSteerFinRun/Jump` keys in `ODF/crfraz.odf` set how far the parts move.
  They are visual only.
- GC1 and GC2 sit in the two gun eyes of the hull, 1.86 m left and right, facing ahead. The wing-top cannon mounts
  (`Build-HardpointMounts.py`, 10 November 2026) are retired, with their receipts, textures and material.
- Textures `crfraz_d/n/s/e.dds`: 2048 px, BC1 with full offline mips. Collision boxes follow the old ship.
- Source and build scripts are the owner's local files: `ISDF Chronicles/tools/scion_rework` (`ff_build.py cr`, then
  `ff_cr.py <checkout>` writes these files) and `Documents/BZ_ScionRework/hvraz`. ISDF Chronicles uses the same model
  as `hvraz`, with its own part names, material and weapons.

`crfraz` is the independent CR ODF/model name; the `cfr11*` part names prevent collisions with another add-on. The
GEO companions ship beside the mesh: the legacy engine still reads them, including during destruction.

The first version (October 2026) was the owner's standalone Redux port of the cut `hvraz`. It stays under
`References/FuryFighter/original` with its hashes in `provenance.json`, and its texture source beside it. It is
historical and is not shipped.

## Initial balance

| Attribute | Prototype |
| --- | --- |
| Role | Fast ground-hover skirmisher; no SAV takeoff, WASP deployment or human pilot |
| Health | 2400, versus stock SAV/SAT 4000 |
| Forward / strafe speed | 35 / 24 m/s |
| Ammo / scrap dropped | 1400 / 3 |
| Fury Pulse, GC1 | Visible blue projectile, 55 damage each 0.5 s, 180 m range, 5 ammo |
| Fury Arc, GC2 | Blue Bolt Buddy derivative, 80 damage each 0.8 s, 160 m range, 8 ammo |
| Combined ideal sustained damage | 210 DPS; stock Bolt Buddy alone is 250 DPS |

The pulse can be dodged; the arc requires a closer approach. Neither weapon has
splash damage. Both use the existing native cannon/ordnance classes, with custom
weapon/ordnance definitions and Fury-style effects. These are prototype balance
values, not a completed human combat-balance qualification.

The owner also requested distinct Olympian and Fury mines. Stock `boltmine.inf`
explicitly says Fury mines inflict much more damage than the Mars Olympian
version. [Bolt mine variants](BOLT_MINE_VARIANTS.md) documents the new textures,
separate amber/cyan discharges, damage ratio and Mission 05/15/16/17 integration.

## Mission integration

| Mission | Fighter use |
| --- | --- |
| 14 | Two fighters and one SAV per base wave, +1 fighter per extra human. Existing twelve-Fury cap, tank escalation and hidden entry selection remain. The controllable prototype squad keeps its established identity. |
| 15 | Denial pairs and Tartarus response use fighters. Patrols follow light/light/heavy cadence, using the saved hunter counter; existing human scaling and ten-Fury cap remain. Fighters participate in target reacquisition. |
| 16 | Recurring off-boundary attack is a fighter pair. SAT strike roles and SAV facility/Texas counterattacks remain. Fighters block an optional camera when within 150 m of a human. Existing hidden entry and shared-camera spawn safeguards apply. |
| 17 | Two of every three scripted SAV/SAT spawns become fighters. Heavy slots keep their original type, routes and counts. Counter is saved with mission state. |
| 18 | Same two-thirds roster through the faithful offline script. Transport, engines, objectives, trigger order and total craft counts are untouched. Any later mine requests select the explicit Fury variant. |

Missions 17/18 still have their existing offline ports; this change does not
claim to implement or qualify their future co-op conversions. `CR_TEST_FAITHFUL`
bypasses only their roster adapter for archived source behavior tests; the
production adapter is exercised separately by `Test-FuryRoster.lua`.

## Validation and limits

`Test-FuryFighterAssets.py` checks the old port's provenance, the HD model (parts, motion classes, GEO companions, gun
positions and facing, weights, material, texture format), ordnance range/damage and shipping membership.
`Test-FuryRoster.lua` exercises the actual Mission 17/18 adapters and persistence.
Mission 14/15/16 regressions cover the changed composition, guest authority,
caps, watched entries and the new camera-safety classification.

HD model, 24 December 2026, one private windowed GOG client with CR's mod folder and these files:

| Run | Scope | Result |
| --- | --- | --- |
| `ffcr` | DX11: hover, fly, turn, attack a building with both guns | PASS: 36 m/s, 1.5 m hover, both guns drain ammo, target destroyed |
| `ffcr9` | DX9, same orders | PASS: same behaviour, all four textures loaded |
| `ffcrboom`, `ffcrboom2` | DX11: destroyed ten times each, standing, moving and damaged first | PASS: no crash; the second run took as long as the old model's control run `ffcroldboom` |

Not covered: co-op clients, save/load, a full mission 14-18 playthrough, Steam and Proton.

The runs below are from October 2026 and used the old model.

Native tests use private, windowed GOG loopback clients with the qualified
OpenShim/EXU bundle. The original standalone asset survived three lethal damage
cycles and normal shutdown in `hvraz-stock-baseline-3` (22 checks). The reported
VDF crash has **not been reproduced in that configuration**; its original cause
is **UNKNOWN**. No speculative VDF repair or crash-suppression hook is claimed.

The first candidate fixture stopped because its test-only runtime label was not
published to the guest. The second fixture observed eight gradual-damage and
moving-destruction cycles on both peers with normal exits, but failed its two
weapon-damage assertions. Those runs are diagnostic, not passing qualification.
The corrected fixture supplies an attack order before firing, so the native
scout turns toward its target. `FireAt` alone did not align the stopped craft.

| Run | Scope | Result |
| --- | --- | --- |
| `hvraz-stock-baseline-3` | Original Drive model; three destructions; two native clients | PASS, 6 steps / 22 checks; both clients exited normally |
| `hvraz-candidate-6` | Namespaced model/new texture, each gun separately, eight moving gradual-damage destructions observed on both peers | PASS, 13 steps / 35 checks; pulse inflicted 770 damage, arc 695 including an arriving pulse; normal exits |

The damage samples validate native hits, not a DPS benchmark. Both native clients
used DX11 Enhanced with `ChunkMeshes=1`.

`hvraz-legacy-chunks-9` passed 9 steps / 28 checks with `ChunkMeshes=0`: three
destructions of the original Drive model and three of `crfraz`. Both clients
exited normally and their previous INI bytes were restored. Thus the reported
crash is not reproduced here with either native or replacement debris.

Four-client attempts 7/8 stopped at the audio/session/registry preflight,
before fighter tests. They are **not** four-player fighter qualification. The
coordinator reported a missing/lost per-process audio session; subsequent
network checks do not establish a fighter fault because no fighter was spawned.

`fury-art-final-19` rechecked the final RGBA8 atlas with both mine variants on
two native clients: 13 steps / 30 checks, both guns hit (770 pulse / 720 arc damage)
and both clients observed destruction and exited normally. The original geometry
and material links remain; only the DDS encoding changed (RGBA8, then BC1 with
offline mips after the mine art comparison exposed gray BC3 output without mips). [Native fighter frame](images/fury-assets-20261017/fury-fighter.png).

Steam, Proton/Wine, native save/load and full mission combat balance are unverified
for this prototype. No normal game installation or Workshop content is deployed.
