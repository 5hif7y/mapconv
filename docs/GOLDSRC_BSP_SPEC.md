# Compiled GoldSrc maps (`.bsp`, version 30)

Package `hlbsp` reads the maps of Half-Life and its mods; nothing here writes them. Numbers are
little-endian. "Not checked" marks a meaning taken from a format description that mapconv does not use and has
not measured. Everything else is read by the code or was measured in the game files.

## File

`i32` version (30), then 15 times `i32` offset and `i32` length: 124 bytes. There is no signature, so a
file counts as BSP 30 when its first four bytes say 30 and all its lumps fit inside it.

| Lump | Record bytes | Holds |
| ---: | ---: | --- |
| 0 | - | entities, text that ends in a zero |
| 1 | 20 | planes |
| 2 | - | textures |
| 3 | 12 | vertices, `vec3` |
| 4 | - | visibility, compressed |
| 5 | 24 | nodes |
| 6 | 40 | texture placements |
| 7 | 20 | faces |
| 8 | - | light, RGB |
| 9 | 8 | collision nodes |
| 10 | 28 | leaves |
| 11 | 2 | faces of the leaves, `u16` |
| 12 | 4 | edges, two `u16` vertices |
| 13 | 4 | directed edges, `i32` |
| 14 | 64 | models |

Lumps start at multiples of four, in any order, and the filler between them may hold garbage.
Blue Shift swaps lumps 0 and 1. The reader tells it by where the text with `{` is; only a synthetic
file has tested that.

## Records

**Plane.** `vec3` unit normal, `f32` distance, `i32` kind: 0 to 2 when it is square to X, Y or Z, 3 to 5
for the largest component.

**Textures.** `i32` count and one `i32` offset each, from the start of the lump, -1 when missing. At the
offset: `char[16]` name, `u32` width, `u32` height, `u32[4]` offsets of four image sizes. All four are 0 when
the image is in a WAD file. Otherwise the sizes follow (each half of the one before), then `u16` and
a palette of 768 bytes.

**Node.** `i32` plane, `i16[2]` children (front, back; negative is leaf `-1 - child`), `i16[3]` mins,
`i16[3]` maxs, `u16` first face, `u16` count.

**Texture placement.** `vec3` + `f32` for s and the same for t, `i32` texture, `i32` flags (1: no light).
`s = p . vec + offset`, in texels.

**Face**

| At | Type | Field |
| ---: | --- | --- |
| 0 | u16 | plane |
| 2 | u16 | 1 when the face looks against its plane |
| 4 | i32 | first directed edge |
| 8 | u16 | count |
| 10 | u16 | texture placement |
| 12 | u8[4] | light styles, 255 for none, filled from the front |
| 16 | i32 | light, byte offset in lump 8, -1 for none |

A directed edge `e >= 0` starts at the first vertex of edge `e`; a negative one at the second vertex of
edge `-e`. Edge 0 is never used.

**Light.** One RGB sample every 16 texels, one image per style. Its width is
`ceil(max s / 16) - floor(min s / 16) + 1`, the height the same with t. `s` and `t` must be rounded to
`f32` first, or some faces come out a column wider than they are.

**Leaf.** `i32` content, `i32` visibility (offset in lump 4, -1 for all visible), `i16[3]` mins, `i16[3]` maxs,
`u16` first face, `u16` count, `u8[4]` ambient sound (not checked). Leaf 0 is the solid one, the only one.

| Content | |
| ---: | --- |
| -1, -2, -3, -6 | empty, solid, water, sky: the only ones in the leaves of the game |
| -4, -5 | slime, lava, not checked |
| -9 to -14 | water with a current, not checked |
| -15, -16 | translucent, ladder, not checked |

**Visibility.** One bit per leaf of model 0, starting at leaf 1. A byte that is not zero is literal; a
zero is followed by how many zero bytes it stands for. The last run may go past the row.

**Collision node.** `i32` plane, `i16[2]` children; a negative child is a content, not a leaf.

**Model**

| At | Type | Field |
| ---: | --- | --- |
| 0, 12 | vec3, vec3 | mins, maxs |
| 24 | vec3 | origin, always 0; the entity has the real one |
| 36 | i32 | root node |
| 40 | i32[3] | roots in the collision nodes: standing, large, crouching |
| 52 | i32 | leaves, not counting leaf 0 |
| 56, 60 | i32, i32 | first face, count |

A collision tree already has the player's box added to every plane, so the game moves a point
through it. A root of -1 or equal to the number of nodes means there is no tree.

## Axes and scale

+Z up, right-handed; one unit is one Source unit (see "Measured").

## Solids

The format keeps no brushes, only a tree of planes, the drawn polygons and three collision
trees. `solid.odin` rebuilds them:

1. Every leaf of the drawing tree that is not air is a convex region. The solid ground around
   the map is cut 16 units outside its box.
2. A region whose side shows two textures is divided along the edge between them.
3. Two regions that meet at a side are joined when the result is convex, has one content and
   does not mix textures.
4. Hidden sides that change the shape by less than 0.1 units are dropped, or 0.5 when another
   side is almost parallel.
5. A model that nothing draws (monster clips) comes from the collision tree of a standing
   player, with the 32 x 32 x 72 box taken off each plane.

They are solids with the same shape and textures, not the author's brushes.

`mapconv verify` compares them with the tree: in the 125 maps, 118 of 991912
places differ in content and 693 of 398556 drawn faces do not find their texture on a solid.

What is lost, and the diagnostic that says so:

| Loss | Code |
| --- | --- |
| Author's brushes | `bsp30.solids-rebuilt` |
| Texture of sides nobody sees (they get `null`, or the liquid's own texture) | `bsp30.hidden-sides` |
| World clip brushes, which exist only in the enlarged trees | `bsp30.clip-brushes` |
| Baked light | `bsp30.lighting` |
| Texture images inside the map (names and sizes are read) | `bsp30.embedded-textures` |

## Measured

- **Player box.** For 1591 of the 2071 one-solid models looked at, taking 16, 16 and 36 units
  off the collision tree gives the drawn solid exactly. The player is 72 units tall, as in
  Source, so the scale between both is 1.
- **Spawns** sit 36 units or more above the floor and the game drops the player.
- **Models with an origin** are stored around it. The importer moves them back. The same holds
  for id Tech 3 (776 of 805 RTCW entities) and Source (3184 of 3513); the rest have boxes that
  hold neither point.
- **Lights.** `_light` has 1, 3, 4 or 5 numbers. `_cone` is the inner cone and `_cone2` the
  outer one; Source calls them `_inner_cone` and `_cone`.

## To Source

CSSO's `vbsp` compiles 124 of the 125 maps, all sealed. Six slabs around the rebuilt solids
close the maps where air reaches the edge of the box or vbsp loses a solid. `rocket_frenzy` was
over every limit: 3788 of its solids belong to entities, which cannot become
models. No map has been opened in the game.

Ladders and monster clips become compiler textures in the world. Written as Valve 220, Quake 3
or id Tech 4 text and read back, every face keeps its plane and texture.

## Checked

| Half-Life, 2026-12-27 | |
| --- | ---: |
| Maps read | 125 of 125 |
| Lumps refused | 0 of 1875 |
| Bytes explained | 99.99 % |

The other 30332 bytes are light and visibility that nothing in the map points at.


The rows about leaf 0, styles, contents, edge 0 and model origins were measured on the same 125 maps.

## Not known

Whether maps with more than 32767 planes or nodes exist: the reader takes the plane of a face
as unsigned, but node children as signed.

## References and provenance

**Used.** Facts of the format were taken from these; no code was copied or translated from them.

- The maintainer's unpublished format notes, which name ReHLDS (MIT, some files GPL-2.0-or-later) and
  Xash3D FWGS (GPL-3.0) as the origin of the meanings. The size of the player's box comes from ReHLDS.

**Measured by mapconv.**

- Record sizes, contents in use, light sizes, padding and visibility runs, on 125 maps.
- The scale, from the collision trees. The method that rebuilds the solids is this project's own, on
  the BSP theory listed in [REFERENCES.md](REFERENCES.md).

**Further reading.** Not used to write the code.

- *BSP (GoldSrc)*, Valve Developer Community, <https://developer.valvesoftware.com/wiki/BSP_(GoldSrc)>.
  Marked there as a stub.

Works cited by several pages are in [REFERENCES.md](REFERENCES.md).
