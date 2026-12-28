# Compiled id Tech 3 maps (`.bsp`)

Package `q3bsp` reads these maps; nothing here writes them.

| Variant | Signature, version | Games |
| --- | --- | --- |
| IBSP 46 | `IBSP`, 46 | Quake 3 Arena |
| IBSP 47 | `IBSP`, 47 | Return to Castle Wolfenstein, Enemy Territory |
| RBSP 1 | `RBSP`, 1 | Jedi Academy; Jedi Outcast is said to use it too, not checked |
| FAKK 12 | `FAKK`, 12 | Heavy Metal: F.A.K.K. 2 |

Numbers are little-endian. `i32`, `u32`, `f32`, `u16` and `u8` are plain types, `vec3` is three `f32`.
"Not checked" marks a meaning taken from a format description that mapconv does not use and has
not measured. Everything else is read by the code or was measured in the game files.

## File

| At | Type | Field |
| ---: | --- | --- |
| 0 | char[4] | signature |
| 4 | u32 | version |
| 8 | {i32 offset, i32 length}[n] | the lumps: 17 in IBSP, 18 in RBSP |

FAKK puts a `u32` at 8, different in every map and of unknown meaning, and its 20 lumps at 12.
Offsets count from the start of the file. Up to three bytes align the lumps; a map built with
q3map2 also carries a text that begins `I LOVE MY Q3MAP2` right after the header.

| Lump | IBSP, RBSP | FAKK | Record bytes |
| --- | ---: | ---: | --- |
| entities | 0 | 14 | text, ends in a zero |
| shaders | 1 | 0 | 72; FAKK 76 |
| planes | 2 | 1 | 16 |
| nodes | 3 | 9 | 36 |
| leaves | 4 | 8 | 48 |
| surfaces of the leaves | 5 | 7 | 4 (`i32`) |
| brushes of the leaves | 6 | 6 | 4 (`i32`) |
| models | 7 | 13 | 40 |
| brushes | 8 | 11 | 12 |
| brush sides | 9 | 10 | 8; RBSP 12 |
| vertices | 10 | 4 | 44; RBSP 80 |
| indices | 11 | 5 | 4 (`i32`) |
| fogs | 12 | 12 | 72 |
| surfaces | 13 | 3 | 104; RBSP 148, FAKK 108 |
| lightmaps | 14 | 2 | 49152 |
| light grid | 15 | 16 | 8; RBSP 30 |
| visibility | 16 | 15 | see below |
| light grid index | 17, RBSP only | - | 2 (`u16`) |
| entity lights | - | 17 | 56 |
| lights of each leaf | - | 18 | 4 (`i32`) |
| light definitions | - | 19 | 52, one per surface |

## Records

**Shader.** `char[64]` name without extension, `u32` surface flags, `u32` content flags. FAKK adds
an `i32` curve subdivision, 0 for the default.

The surface flag of a sky is `0x4`, but `0x2000` in Jedi Academy (RBSP): there the low five bits number
what the surface is made of. Measured in the shaders of every map: `0x4` marks 27 skies of Quake 3 and 36
of RTCW and nothing else, while in Jedi Academy it is on 118 floors, grates and walls, and `0x2000` is
only on skies. The content flags of clips differ too. Players are stopped by `0x10000` and monsters by
`0x20000`; in Jedi Academy by `0x10` and `0x20`, and `0x80` stops shots.

**Plane.** `vec3` normal, `f32` distance; a point is on it when `normal . p = distance`. Planes come
in pairs: number `n ^ 1` is the opposite of `n`.

**Node.** `i32` plane, `i32[2]` children (front, back), `i32[3]` mins, `i32[3]` maxs. A negative child
is leaf `-1 - child`. Node 0 is the root and only model 0 has a tree.

**Leaf**

| At | Type | Field |
| ---: | --- | --- |
| 0 | i32 | visibility cluster, -1 outside or solid |
| 4 | i32 | area, not checked |
| 8, 20 | i32[3], i32[3] | mins, maxs |
| 32 | i32, i32 | first surface and count, in the leaf surfaces |
| 40 | i32, i32 | first brush and count, in the leaf brushes |

Leaf 0 is filler, all zeros.

**Detail.** The compilers clear the content flag of detail (`0x8000000`), but the leaves still tell it.
Only structural solids close a leaf (cluster -1), so a solid that is listed in a leaf with a cluster was
detail. No solid of the 20 levels measured has the flag, and by the leaves detail is 8,389 to 9,460 of
15,033 to 19,650 solids in three levels of Enemy Territory, two thirds or more in two of Jedi Academy and
few in Quake 3. mapconv reads it this way, for solid contents and not for skies.

**Model.** `vec3` mins, `vec3` maxs, `i32` first surface, `i32` count, `i32` first brush, `i32` count.
Model 0 is the world and `*N` in an entity's `model` names model N. The ranges follow each other
and cover every surface and every brush.

**Brush.** `i32` first side, `i32` count, `i32` shader; the content flags of that shader say what the
brush is. **Side.** `i32` plane, `i32` shader, and in RBSP the `i32` surface drawn on it. A brush is
what lies behind all its planes. The first six sides are the box, in the order -X, +X, -Y, +Y, -Z,
+Z, and any side after them may be a bevel the compiler added, with no visible polygon.

**Vertex**

| IBSP, FAKK | RBSP | Type | Field |
| ---: | ---: | --- | --- |
| 0 | 0 | vec3 | position |
| 12 | 12 | f32[2] | texture, 1 is one whole texture |
| 20 | 20 | f32[2]; RBSP f32[4][2] | lightmap, one per light layer |
| 28 | 52 | vec3 | normal |
| 40 | 64 | u8[4]; RBSP u8[4][4] | RGBA |

**Surface**

| IBSP, FAKK | RBSP | Type | Field |
| ---: | ---: | --- | --- |
| 0 | 0 | i32 | shader |
| 4 | 4 | i32 | fog, -1 for none |
| 8 | 8 | i32 | kind |
| 12, 16 | 12, 16 | i32, i32 | first vertex, count |
| 20, 24 | 20, 24 | i32, i32 | first index, count |
| - | 28, 32 | u8[4], u8[4] | light styles of the lightmaps and of the vertices, not checked |
| 28 | 36 | i32; RBSP i32[4] | lightmap page, negative for none |
| 32, 36 | 52, 68 | i32, i32; RBSP i32[4], i32[4] | corner of its block in the page |
| 40 | 84 | i32[2] | size of the block |
| 48 | 92 | vec3 | lightmap origin |
| 60 | 104 | vec3[3] | lightmap axes and normal |
| 96, 100 | 140, 144 | i32, i32 | curve width, height |
| 104, FAKK only | - | f32 | curve subdivision |

| Kind | Is | Geometry |
| ---: | --- | --- |
| 1 | flat polygon | triangles |
| 2 | curve | width x height control points, stored by rows; no indices |
| 3 | mesh | triangles; collides only through a brush in the same place |
| 4 | flare | a point at the lightmap origin; Quake 3, RTCW and Jedi Academy |
| 5 | foliage | a small mesh and its placements; Enemy Territory only |

Indices are relative to the surface's first vertex, in threes, and triangles are clockwise seen
from the front. Surfaces share out all vertices without overlap, while two may use the same
indices. In foliage the curve height is the vertex count of the small mesh and the curve width the
number of placements, which are extra vertices whose position is the place (not checked).

**Curve.** Sizes are odd, 3 or more. Every 3 x 3 points that start at an even row and column are
one biquadratic Bezier piece, with weights `(1-t)^2`, `2t(1-t)`, `t^2` in each direction.

**Fog.** `char[64]` shader, `i32` brush (-1: the whole map), `i32` visible side of the brush, -1 to 5.

**Lightmap.** 128 x 128 RGB, no padding. Enemy Territory leaves the lump empty and keeps its pages
as images outside the map.

**Light grid.** One point per cell. The cell is worldspawn's `gridsize`, or 64 64 128, and 192 192
320 in FAKK. Per axis the first point is `cell * ceil(mins / cell)` and the count is
`floor(maxs / cell) - ceil(mins / cell) + 1`, from the box of model 0; x varies fastest, then y.
The record is `u8[3]` ambient, `u8[3]` directed, `u8` polar and `u8` azimuth angle (colours and angles
not checked). RBSP keeps distinct points only, with four layers in 30 bytes, and the index lump
says which one each cell uses.

**Visibility.** `i32` clusters, `i32` bytes per row (clusters rounded up to 64, divided by 8), then one
row of bits per cluster, not compressed.

**FAKK lights.** Entity lights are `vec3` origin, `vec3` colour, `f32` intensity, `i32` leaf, `i32`
trace, `i32` spot, `vec3` direction, `f32` spread (meanings not checked). The next lump lists light
numbers leaf by leaf and closes each list with -1.

## Reading order

Header, lumps, entities. For every model, its brushes: planes from the sides, names from the
shaders. Then its surfaces: curves become patches, kinds 3 and 5 meshes, and kind 1 only lends its
texture mapping to the brush side it lies on.

## Axes and scale

+X east, +Y north, +Z up, right-handed, like Source and at the same scale. An `origin` key moves a
brush entity whose brushes are stored around zero (776 of 805 in RTCW).

## To the IR and what is lost

- Brushes keep their planes. Edge bevels (polygons under 0.2 units wide) are dropped.
- A side takes its texture mapping from the drawn polygon on it (normalised). Sides with
  none keep the material and a default mapping: `bsp3.undrawn-sides`.
- Patches keep their control points; the front is column direction x row direction
  (7920 of 7932 cells agree with the stored normals in six maps).
- Baked models become meshes. A text map holds none: `--models` writes them next to it, otherwise
  `convert.meshes-not-written` counts them.
- Lightmaps, light grid, visibility and fog volumes are not converted.

## Oddities seen

- An archive of a patch may replace a map of the same path: Jedi Academy has 61 map files in its
  archives but 57 maps, RTCW 50 and 47. The last archive wins.
- 1 % to 2 % of the mesh triangles of RTCW, Jedi Academy and FAKK2 face away from their own vertex
  normals; in flat surfaces it is less than 1 in 1000.

## Checked

| Game, 2026-12-27 | Maps read | Bytes in no lump |
| --- | ---: | ---: |
| Quake 3 | 36 of 36 | 2 |
| Enemy Territory | 6 of 6 | 1 |
| RTCW | 47 of 47 | 11 |
| Jedi Academy | 57 of 57 | 0 |
| F.A.K.K. 2 | 30 of 30 | 0 |

The 14 leftover bytes are alignment that is not zero.

- Brushes keep their planes. Edge bevels (polygons under 0.2 units wide) are dropped.
- A side takes its texture mapping from the drawn polygon on it (normalised). Sides with
  none keep the material and a default mapping: `bsp3.undrawn-sides`.
- Patches keep their control points; the front is column direction x row direction
  (7920 of 7932 cells agree with the stored normals in six maps).
- Baked models become meshes, which no text format can hold yet: `convert.meshes-not-written`.

Compared with `mp_base.map`, the only source at hand: same 287 patches and 6453 control
points, 4011 of 4080 brushes matched by bounds, and one texture size per texture in the 8106
faces that allow measuring it.

`mapconv verify` writes each of the 176 maps as classic or brush primitive, Valve 220 and id
Tech 4 text and reads it back: 13513638 of 13513638 face comparisons agree (2026-12-27).

For Source, patches become displacements. Curves that close to a point are spread until
every triangle has an area, because vbsp refuses the map otherwise.

| `vbsp` (CSSO), 2026-12-28 | Compiled | Reported as a leak |
| --- | ---: | ---: |
| Quake 3 | 36 of 36 | 3 |
| Enemy Territory | 5 of 6 | 0 |
| RTCW | 47 of 47 | 12 |
| Jedi Academy | 51 of 57 | 3 |
| F.A.K.K. 2 | 30 of 30 | 10 |

Converted with `--models` and `--sizes`. Two Jedi Academy maps need `-notjunc`. The seven that
fail exceed a limit of Source: see [issue 4](https://github.com/5hif7y/mapconv/issues/4). No map
has been opened in the game.

Plane pairs, box sides, leaf 0, the split of the vertices, curve sizes and the winding were
measured on 97 maps of the five games (2026-12-27). No exception but the triangles above.

## Not known

The `u32` in the FAKK header, and version 42 of the same signature, which no file here uses.

## References and provenance

**Used.** Facts of the format were taken from these; no code was copied or translated from them.

- The maintainer's unpublished format notes, read before writing the reader and again for this page. They
  give as the origin of names and meanings: ioquake3 (GPL-2.0-or-later), iortcw and ET: Legacy (GPL-3.0
  with additional terms), the Jedi Academy source as published in `jk3src` (GPL-2.0), and for FAKK2 the
  Ritual SDK (not a free licence) and OpenFAKK2 (GPL-2.0).

**Measured by mapconv.**

- Lump order and record sizes, by reading every map to the last byte, and every rule under "Checked".
- The front of a curve, the pivot of entities and all counts.

**Further reading.** Not used to write the code.

- K. Proudfoot, *Unofficial Quake 3 Map Specs*, 2000, <http://www.mralligator.com/q3/>. Covers IBSP 46.

Works cited by several pages are in [REFERENCES.md](REFERENCES.md).
