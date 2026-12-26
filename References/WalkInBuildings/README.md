# Walk-in buildings

`shell/*.mesh` are Campaign Reimagined's own meshes of these buildings as they were before the
interiors went in (hard-edged normals, detail pass). The shipped meshes in `Assets/ModelFixes` and
`Assets/Models` are these shells with a doorway cut out plus a furnished room (`wi_*` materials,
textures and `w*.geo` collision). To change an outside, change the shell here and rebuild the
interior onto it; never edit the shipped mesh directly.

The detail pass recipe writes and tests `bbhqcp`, `sbsupp`, `sbhang` and `abhang` here (`outputDirectory`), because
their detail pass changes only the atlas and the shell geometry must stay equal to stock.

`sbhang` (Soviet hangar) also has four shutters that roll up and down on a loop. They are plain SDF
animation: sequence 0, loop 0, which `repairdepot` starts by itself. Every moving part name has to be
exactly 8 characters (`wbh11a00`); the engine looks the bone up by 8 bytes and a shorter name never moves.

`cbhang` (Chinese hangar) has two drive-through bays behind its four star panels, which now lift as doors.
Same animation rules: `wha11a00`/`wha11b00` are the front and back door of one bay, `wha11c00`/`wha11d00` of
the other, and the bays take turns over a 48 second loop. The stock mesh was already hollow, so only its
inner lining is cut at the doorways.

`sbhqcp` (Soviet command tower) is taller than stock, not just cut: everything over 9.5 m is drawn out 1.4
times (the pods under the cab only move up), so a pilot fits all the way up. The way is door, ground floor, stair in the base, two flights in the mast, sloped
gangway through the arm, cab with see-through amber windows (`wi_glass_o`). Because every part moved,
every part ships its own collision (`wcm11bas/arm/com/dsa/dsb/rad/fin.geo`). Collision faces are solid
from one side only: a ramp face wound the wrong way looks fine and drops the pilot through the floor.

`sblpad` (Soviet launch pad) has a control room behind the stairs and doors that open on a loop. Its class
`techbuilding` starts an animation only with the OpenShim build pinned here (sequence 4); with an older one the
doors stay shut. The texture revamp test compares the shell, not the shipped mesh, with its receipt.

`abhang` and `bbhang` (NSDF and Black Dog hangars) have a repair bay, workshop, bunks and a foreman's gallery. The
four stock door leaves run on a 48 second loop: open from second 4 to 40. `bbhang` is the same building
without the pad in front.

`sbmbld`, `cbbarr` and `cbmbld` (Soviet field HQ, Chinese barracks and field HQ) are one room each. The two
Chinese ones had no door at all, so one is cut into the plain front wall.

Collision part names are the stock ones with a `w` in front instead of the faction letter. Two buildings may
only share such a name when the shape is the same (NSDF/Black Dog twins); `abhang`, `bbhang` and `sbmbld` use
`x` because `w` was taken by `sbhang` and `abmbld`.

## Pictures on the walls

Posters, flags and vehicle screens are official Battlezone art, cropped and fitted to the slots:

| Picture | Source |
|---|---|
| NSDF and CCA recruitment posters | 1998 briefing posters (wiki copies; faint ones in `msnbrfus_center` / `msnbrfru_center`). The words under both posters are lettered anew |
| NSDF salute, Soviet with captured flag | Redux debriefing paintings `win`, `svtwin` |
| Titan patrol, helmet close-up | Redux gift paintings `svttitan`, `svtio` |
| Tank crew, landing, sniper | Rebellion's Steam shop backgrounds "Spoils", "Imminent Deployment", "High Alert" |
| Black Dog emblem (poster, flag) | cover of the Black Dog Field Briefing Guide |
| Blueprints of the Bobcat, Razor, Recycler and repair supply vehicle | Pandemic's 1999 website story "Give 'em Hell: Harry Fights Back" (wiki copies); "American Repair Supply Unit" concept sheet (wiki) |
| US and Soviet flags | game menu flags `aflagclk`, `rflagclk`; the Chinese flag is redrawn from `rflagon_2` |
| Vehicle screens, Chinese vehicle charts | Redux and Red Odyssey loading screens |
| Cafeteria TV, launch pad TV | frames of `intro.ogv` (the 1980 arcade game) and `outro.ogv` |

Maps, radar, consoles, signs and lockers are drawn by script. The art belongs to its owners.
