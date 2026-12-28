# Compiled Call of Duty maps (`.bsp`, IBSP 59)

Package `cod1bsp` reads the maps of Call of Duty 1.0 to 1.5; nothing here writes them. The records
descend from id Tech 3 ([IDTECH3_BSP_SPEC.md](IDTECH3_BSP_SPEC.md)). Numbers are little-endian.
"Not checked" marks a meaning taken from a format description that mapconv does not use and has
not measured. Everything else is read by the code or was measured in the game files.

## File

`IBSP`, `u32` 59, then 33 lumps of `i32` **length** and `i32` **offset**, the other way round from Quake 3.
The lumps follow each other in order, aligned to four bytes with zeros.

| Lump | Bytes | Holds | Lump | Bytes | Holds |
| ---: | ---: | --- | ---: | ---: | --- |
| 0 | 72 | materials | 17 | 52 | cells |
| 1 | 786432 | lightmaps, 512 x 512 RGB | 18 | 16 | portals |
| 2 | 16 | planes | 19 | 2 | light numbers, `u16` |
| 3 | 8 | brush sides | 20 | 36 | nodes |
| 4 | 4 | brushes | 21 | 36 | leaves |
| 5 | - | always empty | 22 | 4 | brushes of the leaves |
| 6 | 16 | surfaces | 23 | 4 | collision of the leaves |
| 7 | 44 | vertices | 24 | 16 | collision surfaces |
| 8 | 2 | indices, `u16` | 25 | 12 | collision vertices, `vec3` |
| 9 | 32 | surface groups | 26 | 2 | collision indices, `u16` |
| 10 | 4 | groups of the cells | 27 | 48 | models |
| 11 | 12 | portal and occluder vertices | 28 | - | visibility |
| 12 | 20 | occluders | 29 | - | entities, text |
| 13 | 4 | planes of the occluders | 30 | 72 | lights |
| 14 | 4 | edges of the occluders | 31 | - | path links |
| 15 | 2 | occluders of the cells | 32 | 12 | light grid |
| 16 | 12 | surface trees | | | |

Materials, planes, nodes, vertices, visibility and entities are the IBSP 46 records.

## Records

**Brush.** `i16` sides (6 or more), `i16` material. The first side is not stored: it is the sum of the
counts before it.

**Side.** Four bytes and an `i32` material. In the first six sides the four bytes are an `f32`, the bare
coordinate of the box in the order min x, max x, min y, max y, min z, max z. From the seventh on they
are an `i32` plane. The box planes are not in lump 2.

**Surface.** `i16` material, `i16` lightmap page (-1 for none), `i32` first vertex, `u16` vertices, `u16`
indices, `i32` first index. Always triangles, clockwise from the front, with indices relative to the
first vertex.

**Collision surface**

| At | Type | Curve (kind 0) | Mesh (kind 1) |
| ---: | --- | --- | --- |
| 0 | i16 | material | material |
| 2 | i16 | 0 | 1 |
| 4, 6 | u16, u16 | width, height, both odd | vertices, indices |
| 8 | i32 | 1 to 61, mostly 4 or 8; unknown | first vertex |
| 12 | i32 | first vertex | first index |

Curve points go by rows. All collision surfaces share out lumps 25 and 26 in order, without gaps.

**Model.** `vec3` mins, `vec3` maxs, then three pairs of `i32` first and count: surfaces (lump 6), collision
(lump **23**, not 24) and brushes (lump 4).

**Leaf.** `i32` cluster, `i32` area, `i32` first and count in lump 23, `i32` first and count in lump 22, `i32` cell,
`i32` first and count in lump 19. A light number of 0xffff is allowed there and names none.

**Surface tree.** `i32` first surface, `i32` count, `i32` children. Where the children are is not stored:
each block of children follows the root, then the blocks of each child in order (not checked).

**Cell.** `vec3` mins, `vec3` maxs, `i32` tree root, then `i32` first and count of portals, groups and occluders.
**Portal.** `i32` plane, `i32` cell, `i32` first vertex, `i32` count. **Group.** `vec3` mins, `vec3` maxs, `i32` first
surface, `i32` count.

**Occluder.** `i32` first plane, `u16` planes (6), `u16` edges (12), `i32` first edge, `i32` first vertex, `u16`
vertices (8), `u16` zero. An edge is four `u8`: two planes and two vertices (the vertices not checked).

**Light.** `i32` kind (1 is the sun), `vec3` colour times intensity, `vec3` origin, `vec3` direction, then
values not checked up to byte 56 and 16 zero bytes. Kinds seen: 1, 2, 4, 5 and 7.

**Path links.** `u32` 7, `u16` nodes, and per node a `u16` count of links, each a `u16` target and an `f32`
distance. A packed table follows.

**Light grid.** 262144 records or none: 8192 slots of 32. `u32` key, `u8` kind (0 to 2), then values not
checked.

## Reading order

Materials, planes and sides give the brushes of each model. Its collision range gives curves and
meshes. Surfaces lend their texture to brush sides and curves, and what is left becomes meshes.

## Axes and scale

As in Quake 3: +Z up, right-handed, one unit is one Source unit. Not measured on the player's box.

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

## Checked

| Call of Duty, 2026-12-27 | |
| --- | ---: |
| Maps read | 49 of 49 |
| Lumps refused | 0 |
| Bytes not understood | the packed node visibility of the campaign maps, at the end of lump 31 |

Lump 31 holds the path links, which are read, and then a packed table nobody has decoded: up
to 240 KB of a map. Every other lump is checked against the ones it points at.


Winding was measured on 17 maps: 723250 of 723250 triangles. `mp_tigertown` is the one map with
lights there whose list does not begin with exactly one sun.

## Not known

The packed table of lump 31, the third number of a curve and most fields of lights and grid.

## References and provenance

**Used.** Facts of the format were taken from these; no code was copied or translated from them.

- The maintainer's unpublished format notes. They name as sources LibBSP (CC0), map-viewer-cod (MIT),
  OpenIW2 (GPL-2.0) for the related formats of Call of Duty 2, and, for lump names, `cod2engine`, which
  declares AGPL-3.0 and is **decompiled code** of Call of Duty 2.

**Measured by mapconv.**

- Lump order, record sizes and ranges on 49 maps, winding, the sum of the sides, the box sides, the
  share of the collision vertices, and that the sun aims as worldspawn says.

Works cited by several pages are in [REFERENCES.md](REFERENCES.md).
