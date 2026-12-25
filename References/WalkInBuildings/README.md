# Walk-in buildings

`shell/*.mesh` are Campaign Reimagined's own meshes of these buildings as they were before the
interiors went in (hard-edged normals, detail pass). The shipped meshes in `Assets/ModelFixes` and
`Assets/Models` are these shells with a doorway cut out plus a furnished room (`wi_*` materials,
textures and `w*.geo` collision). To change an outside, change the shell here and rebuild the
interior onto it; never edit the shipped mesh directly.

The detail pass recipe writes and tests `bbhqcp` and `sbsupp` here (`outputDirectory`), because
their detail pass changes only the atlas and the shell geometry must stay equal to stock.
