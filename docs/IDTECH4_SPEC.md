# Doom 3 BFG maps (`.map`, `.bproc`)

The game ships the source of every map: `.map` version 2, read and written by package `quake`
like any text map ([QUAKE_MAP_SPEC.md](QUAKE_MAP_SPEC.md) has the grammar). Package `d4proc` reads
`.bproc`, the compiled drawing. Both live in `.resources` containers, which
`tools/unpack_maps.py` opens. The original Doom 3 has not been tested. "Not checked" marks a meaning taken from a format description that mapconv does not use and has
not measured.

## `.map`

- The planes of an entity's brushes (`brushDef3`) are relative to its origin; the points of its
  curves are in world coordinates. In the 60 maps, all 7070 entities measured keep their brushes
  around themselves, and 17397 of 17398 keep their curves in the world. The writer does the same.
- `rotation` turns an entity around its origin when the game starts. The file keeps the shape
  unturned, so the converter turns it (`convert.turned-solids`).
- `func_static` is both brush decoration and a placed model; the second becomes `prop_static`.
- `light_origin` and `light_rotation` win over the entity's own.
- A brush with nothing but `nodraw` or `shadow` does not collide, so in Source it becomes a
  volume without collision.

The texture projection was measured against the drawing: in three maps, 58365 of the 58731
triangles that lie on a brush face have the same coordinates there.

## `.bproc`

**Numbers are big-endian**, but the length of a text and the position of a vertex are
little-endian. A text is a `u32` length and its bytes, without a final zero. A truth value is one byte.

| Part | Type |
| --- | --- |
| signature | `50 52 4F 01` |
| parts | i32 |
| map name | text |
| date of the source file | 8 bytes |
| each part | text with its kind, then its content |

| Kind | Content |
| --- | --- |
| `model`, `shadowmodel` | a model, below |
| `interAreaPortals` | i32 areas, i32 portals; each portal is i32 points, i32 and i32 areas it joins, and its points, three f32 each |
| `nodes` | i32 count; each node is f32[4] plane and i32[2] children |

A node child above 0 is a node. Any other is area `-1 - child`, so 0 is solid.

**Model.** Text name, `u32` `42 52 4D 6C`, 8 bytes of date, `i32` surfaces, the surfaces, 36 bytes (a box and
three numbers, not checked), the name again, and nine truth values.

**Surface**, in this order:

| Type | Field |
| --- | --- |
| i32 | number |
| text | material |
| bool | there is geometry; when 0 the surface ends here |
| 24 + 4 bytes | box and a number, not checked |
| bool[4] | flags, not checked |
| i32, i32 | vertices, and vertices stored: the same number or 0 |
| 32 bytes each | the vertices |
| i32, 16 bytes each | shadow vertices |
| i32, u16 each | indices, in threes, clockwise from the front |
| i32, u16 each | silhouette indices: 0 or as many as the indices |
| i32, 4 bytes each | not checked |
| i32, 8 bytes each | not checked, twice |
| bool, 16 bytes per vertex | present when 1, not checked |
| 12 bytes | not checked |

**Vertex.** `f32[3]` position (little-endian), two 16-bit floats with the texture coordinate (big-endian),
`u8[4]` normal, `u8[4]` tangent (not checked), `u8[4]` colour, `u8[4]` second colour (not checked). A normal
component is `byte * 2 / 255 - 1`.

Models named `_area0`, `_area1` and so on are the world, one per area. The game's files call every
part `shadowmodel`; the shadow volumes are the ones named `_prelight_`. Any other model is the shape
of an entity, stored around an origin that only the `.map` tells (`bproc.unplaced-entities`).

## Axes and scale

+Z up, right-handed, one unit taken as one Source unit. Not measured.

## To the IR and what is lost

The `.map` gives brushes, curves and entities; the `.bproc` only drawn meshes, for a map whose source is
missing. Portals, the area tree and shadow volumes are not converted. A placed model keeps its
path; its file is not read.

## Measured

| Doom 3 BFG, 2026-12-28 | |
| --- | ---: |
| Maps read | 60 of 60 |
| `.bproc` read, bytes not read | 60 of 60, 0 |
| Faces that survive a round trip through text | 5185937 of 5185950 |
| Compiled by `vbsp` | 59 of 60 |
| of those, reported as a leak | 8 |

12 of the 13 lost faces are in `d3ctf3`, where the author repeats a texture 2255 times per unit.
`delta2a` makes `vbsp` crash; see [issue 4](https://github.com/5hif7y/mapconv/issues/4). Its maps
hold more solids than Source does, so with `--models` the small ones become static props and six
sky slabs close the map again. No map has been opened in the game.

## Not known

The fields marked above. They are skipped by size, and every file ends exactly where the last part does.

## References and provenance

**Used.** Facts of the format were taken from these; no code was copied or translated from them.

- The maintainer's unpublished format notes, which name DOOM-3-BFG by id Software (GPL-3.0 with additional
  terms) as the origin of the `.bproc` fields.

**Measured by mapconv.**

- That entity planes are relative and curves are not, the texture projection against the compiled drawing,
  and that every `.bproc` ends where its last part does.

**Further reading.** Not used to write the code.

- *MAP (file format)*, idTech4 ModWiki, <https://modwiki.dhewm3.org/MAP_(file_format)>.

Works cited by several pages are in [REFERENCES.md](REFERENCES.md).
