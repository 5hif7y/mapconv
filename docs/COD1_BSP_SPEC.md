# Compiled Call of Duty maps

Package `cod1bsp` reads IBSP 59 (Call of Duty 1.0 to 1.5). Import only. The header stores each
lump as **length, then offset**, the other way round from Quake 3.

| Call of Duty, 2026-12-27 | |
| --- | ---: |
| Maps read | 49 of 49 |
| Lumps refused | 0 |
| Bytes not understood | the packed node visibility of the campaign maps, at the end of lump 31 |

Lump 31 holds the path links, which are read, and then a packed table nobody has decoded: up
to 240 KB of a map. Every other lump is checked against the ones it points at.

## What becomes what

- **Brushes** keep their planes. The first six sides are a box stored as bare coordinates.
- **Textures** come from the drawn triangle that lies on each side. The compiler lists a
  material once per content, so a detail brush and its drawing name different records with the
  same name; they are matched by name. Sides nobody draws are marked and become nodraw.
- **Curves** are in the collision lump, without texture. The points on the curve take it from
  the drawn vertex in the same place (`bsp59.curve-texture`).
- **Drawn triangles on no brush and no curve** (terrain, baked shapes) become meshes, and
  collision meshes stay apart with their own role. Every leaf lists its collision, so each one
  is read once.
- **The sun** is in worldspawn. `sundirection` aims at it, exactly as the light lump says in the
  nine maps compared. It becomes `light_environment`; the brightness is an estimate.

Written as text and read back, 4436170 of 4436172 face comparisons agree. The two others are one
face of `carride`, off by 1.8 texels.

## To Source

`mapconv convert --models <dir>` writes the meshes as static props with collision. When a map
has more solids than Source holds, the small ones become props too, and six sky slabs close the
map again. CSSO's `vbsp` compiles 36 of the 49 maps, 2 of them only with `-notjunc` because they
have too many T-junctions; 13 of the 36 are reported as leaks. The other 13 are wider than
Source's 32768 units (`convert.world-too-large`): see
[issue 1](https://github.com/5hif7y/mapconv/issues/1). A map that fits but lies off center is
moved (`convert.world-moved`). No map has been opened in the game.

Placed `xmodel` props keep their place and a model path, but the models are not converted.
