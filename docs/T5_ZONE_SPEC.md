# Black Ops levels inside a zone (`.ff`, version 473)

Package `codzone` reads them with the same code as [Call of Duty 4](COD4_ZONE_SPEC.md). This page only
says what is different. Nothing here writes a zone, and the drawn world is not read.

The file starts with `IWffu100`, `u32` 473 and a zlib stream. The inflated zone opens with nine `u32`
instead of eleven. Pointers and the way to find the level are the same.

## The collision world, 332 bytes

| Offset | Meaning | Offset | Meaning |
| ---: | --- | ---: | --- |
| 8, 12 | planes: count, pointer | 96, 100 | corner indices, `u16`, new |
| 16, 20 | placed models | 104, 108, 112 | triangles, their indices, a bit for each edge |
| 24, 28 | materials | 116, 120 | borders |
| 32, 36 | brush sides | 124, 128 | partitions |
| 40, 44 | nodes | 132, 136 | trees of triangles |
| 48, 52 | leafs | 140, 144 | models |
| 56, 60 | leaf brush nodes | 148, 152 | brushes; the count is `u16` |
| 64, 68 | leaf brushes | 156, 160, 164 | clusters, bytes of each, visibility |
| 72, 76 | leaf surfaces, always 0 | 172 | entities |
| 80, 84 | vertices | | |
| 88, 92 | vertices of the brushes, new | | |

There is no table of brush edges. The tables follow in the order of Call of Duty 4, with the vertices of
the brushes and the corner indices between the vertices and the triangles. A table with a count of 0 has
a null pointer: `outro` has neither triangles nor placed models.

**Side.** `u32` plane, as a place in memory; `u32` contents; `u32` surface flags. **It does not say its
material.**

**Brush, 96 bytes.** `vec3` mins, `u32` contents, `vec3` maxs, `u32` number of further sides, `u32` first of
them, `u32[6]` contents and `u32[6]` surface flags of the box (lower x, y, z; upper x, y, z), `u32` count of
its vertices, `u32` pointer to them.

**Tree.** `vec3` centre, `u16` material, `u16` children, `vec3` half size, `i32` first child or partition.

**Partition, 20 bytes.** As in Call of Duty 4 up to offset 8, and then `i32` corner indices, `i32` first of
them, `u32` borders.

## To the IR and what is lost

What is lost for Call of Duty 4 is lost here too. Besides, each side of a solid gets the first material
of the level with the same surface flags and contents: it stops the same things and sounds the same, and
may look different (`zone.sides-without-name`). The drawn world has the real names.

## Measured

The game's 56 zones with a level, campaign, multiplayer and zombies, 2026-12-28: all were found, read and
converted to `.vmf`, and every side found a material with its flags. The other 30 zones that were tried
have no level and are refused with that reason.

## References and provenance

**Used.** Facts of the format were taken from these; no code was copied or translated from them.

- The maintainer's unpublished format notes on Black Ops, with their own measurements. Where they name an
  outside source for these records it is OpenAssetTools (GPL-3.0-or-later). mapconv took the offsets and
  sizes above and nothing else.

**Checked with the game's files.** The offsets of every table that is read, their order, and the flags of
the sides.
