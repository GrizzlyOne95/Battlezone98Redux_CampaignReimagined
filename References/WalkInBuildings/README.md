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
