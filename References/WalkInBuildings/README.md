# Walk-in buildings

`shell/*.mesh` are Campaign Reimagined's own meshes of these buildings as they were before the
interiors went in (hard-edged normals, detail pass). The shipped meshes in `Assets/ModelFixes` and
`Assets/Models` are these shells with a doorway cut out plus a furnished room (`wi_*` materials,
textures and `w*.geo` collision). To change an outside, change the shell here and rebuild the
interior onto it; never edit the shipped mesh directly.

The detail pass recipe writes and tests `bbhqcp`, `sbsupp` and `sbhang` here (`outputDirectory`), because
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
