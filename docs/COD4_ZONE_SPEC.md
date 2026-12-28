# Call of Duty 4 levels inside a zone (`.ff`, version 5)

Package `codzone` reads the level of a compiled zone of Call of Duty 4: solids, collision triangles,
entities, and the triangles it draws with the names of their textures. Nothing here writes a zone. The
pixels of the textures and the placed models are not read.

## The file

| Offset | Type | Meaning |
| ---: | --- | --- |
| 0 | `char[8]` | `IWffu100` |
| 8 | `u32` | 5 |
| 12 | zlib stream | the zone |

Inflated, a zone starts with eleven `u32` (its size, then sizes of memory) and goes on with the
records of the game's memory, 32 bits wide, one behind the other and without padding between them.
Everything is little-endian. Nothing says how long a record is: the game walks all of them in order.

A pointer is 0; `0xFFFFFFFF` or `0xFFFFFFFE` when its target comes next in the file; or a place in
memory, plus one, for something that came before.

## Finding the level

The reader does not walk the zone. The record of the collision world has thirteen inline pointers
at fixed offsets, each behind the count of its table. That pattern appears once in each level, and
not at all in the three large zones without a level that were tried. The reader accepts it only when all of this holds:

1. The tables fit in the file, in the order below.
2. The sides that the brushes ask for fill the table of sides exactly.
3. The entity text comes right behind the last table and starts with `{`.
4. Somewhere there are exactly as many unit vectors in a row as the record has planes, and at
   least 99 in 100 sides, taken with those planes, pass through the box of their brush.

## The collision world, 284 bytes

| Offset | Meaning | Offset | Meaning |
| ---: | --- | ---: | --- |
| 8, 12 | planes: count, pointer | 88, 92 | vertices |
| 16, 20 | placed models | 96, 100, 104 | triangles, their indices, a bit for each edge |
| 24, 28 | materials | 108, 112 | borders |
| 32, 36 | brush sides | 116, 120 | partitions |
| 40, 44 | brush edges | 124, 128 | trees of triangles |
| 48, 52 | nodes | 132, 136 | models |
| 56, 60 | leafs | 140, 144 | brushes; the count is `u16` |
| 64, 68 | leaf brush nodes | 148, 152, 156 | clusters, bytes of each, visibility |
| 72, 76 | leaf brushes | 164 | entities |
| 80, 84 | leaf surfaces, always 0 | | |

The tables follow in this order, with these sizes: placed models 80, materials 72, sides 12, edges 1,
nodes 8, leafs 44, leaf brushes 2, leaf brush nodes 20, the lists that some of those nodes bring
themselves, leaf surfaces 4, vertices 12, triangles 6, edge bits (rounded up to 4 bytes), borders 28,
partitions 12, trees 32, models 72, brushes 80, visibility 1. Then the entity record, 12 bytes, and its
text. The planes, 20 bytes each, were written earlier in the file by another record.

**Plane.** `vec3` normal, `f32` distance, `u8` axis, `u8` signs, two bytes of 0.

**Material.** `char[64]` name, `u32` surface flags, `u32` contents. Names have no directory. The flags
are those of [Call of Duty 1](COD1_BSP_SPEC.md): `0x4` is a sky, `0x80` a side that is not drawn, which
in practice means a tool of the editor. mapconv writes those as `common/<name>`.

**Side.** `u32` plane, as a place in memory; `u32` material; `i16` and `u8` about its edges.

**Brush.** `vec3` mins, `u32` contents, `vec3` maxs, `u32` number of further sides, `u32` first of them as
a place in memory, `i16[6]` materials of the box (lower x, y, z; upper x, y, z). The rest concerns edges.
The box is part of the solid even when other sides cut all of it off.

**Leaf brush node.** `u8` axis, `i16` at 2 count, and at 8 either the pointer to that many `u16` brush
numbers, or, when the count is 0, two floats and two `u16`: how many nodes further on each child is.

**Model.** `vec3` mins and maxs, `f32` radius, then a leaf: `u16` first tree, `u16` trees, 32 bytes, `i32`
leaf brush node. Model 0 is the world. The entity with `"model" "*n"` has model n, around its origin.
The world's own leaf is not used: every brush and tree that no other model claims is the world's.

**Tree.** `vec3` centre, `vec3` half size, `u16` material, `u16` children, `i32` first child, or the
partition when there are no children. **Partition.** `u8` triangles, `u8` borders, `i32` at 4 first triangle.
Several trees can lead to the same triangles, so each triangle is taken once.

## The drawn world, 732 bytes

| Offset | Meaning | Offset | Meaning |
| ---: | --- | ---: | --- |
| 0, 4 | names of the level | 336, 340 | models: count, pointer |
| 8 | planes, count | 344, 356 | `vec3` mins and maxs |
| 16, 20 | corners of the triangles, `u16`: count, pointer | 372, 376 | materials: count, pointer |
| 24, 660 | surfaces: count, pointer | 60 | bytes of the texture layers |
| 48, 52 | vertices: count, pointer | | |

It is found like the collision world, by the inline pointers at 4, 20, 52, 340, 376 and 660. What hangs
from it has pictures and trees among it, whose length this reader does not work out. So it looks for
each table by what its records are like, and checks it against the counts:

- **Corners:** right behind the record and the names that are inline.
- **Materials:** a list of `u32` pointer and `u32` size for each, nearly all inline, with the first
  material right behind it. A material is 80 bytes, its name inline at 0, the number of textures in the
  `u8` at 58, and the pointer at 64 not null; then comes its name, `wc/<texture>`. The next one is
  somewhere behind. One of another zone is an empty record whose name starts with a comma. A pointer that
  is not inline is a material that something else loaded before: its name is not known
  (`zone.materials-without-name`), and the surfaces that have it name that first place.
- **Models:** they end where the list of materials starts. 56 bytes each, `u16` at 48 how many surfaces,
  `u16` at 50 the first. They are the models of the collision world, in the same order.
- **Vertices:** 44 bytes each: `vec3` position, `f32` 1 or -1, `u8[4]` colour (blue, green, red, alpha),
  `f32[2]` texture coordinate, 0 to 1 for one repeat, `f32[2]` in the baked light, `u8[4]` normal, each
  axis `(byte - 127) / 127`, `u8[4]` tangent. The table is as many of them in a row, all inside the level.
- **Surfaces:** 48 bytes each: `i32` at 4 first vertex, `u16` vertices, `u16` triangles, `i32` first corner,
  `u32` at 16 material. Corners count from the first vertex. The material is a place in memory, that of
  its slot in the list of materials: the lowest that any surface has is slot 0, and each slot is 8 bytes.

Triangles are clockwise seen from the front.

**Sides.** A side of a solid takes the texture coordinates of the drawn triangle that lies on it and has
its material. The list of materials of the collision world has a name once for each content; all of them
are the same one here. Drawn triangles that lie on no side are terrain, curves and trim, and become
meshes.

## To the IR and what is lost

| Loss | Code |
| --- | --- |
| the drawn world, when it is not found: textures get a default mapping, the terrain is the collision mesh | `zone.drawing-not-read` |
| texture coordinates that bend over a flat triangle | `zone.texture-not-affine` |
| the upper layers of a surface that paints several textures | `zone.layered-textures` |
| baked light | not reported |
| placed models | `zone.models-left-out` |
| solids of a model without an entity | `zone.unplaced-models` |
| triangles in no tree | `zone.triangles-left-out` |
| brushes thinner than a sliver | `zone.open-brush` |

## Measured

All 43 levels of the game, campaign and multiplayer, 2026-12-28: every one has one collision world,
and all of them were read and converted to `.vmf`. The drawn world was found in every one. `ac130` has 72,379 collision triangles and `airlift`
32,739 solids. In `mp_shipment` each of the 2,689 sides touches the box of its brush.

## Not known

- Which modes and scripts use the solids of the models without an entity.
- Whether zones of other releases (consoles, other versions) have the same record. They are refused.

## References and provenance

**Used.** Facts of the format were taken from these; no code was copied or translated from them.

- The maintainer's unpublished format notes. Their tables of fields come from the descriptions of
  OpenAssetTools (GPL-3.0-or-later). mapconv took from them the offsets and sizes above and nothing else.

**Checked with the game's files.** The offsets, the order of the tables, the lists inside the leaf brush
nodes, the way to find the record and the planes without walking the zone, and the shared triangles.
