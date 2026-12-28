# Doom 3 BFG maps

The game ships the source of every map: `.map` version 2, read by package `quake` like any text
map. Package `d4proc` reads `.bproc`, the compiled drawing. Both live in `.resources`
containers, which `tools/unpack_maps.py` opens.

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

Triangles by area, portals, and the tree that finds an area. It has no solids, curves, lights
or entities. The shapes of entities are stored around an origin that only the `.map` tells
(`bproc.unplaced-entities`). The game's files call every part `shadowmodel`; the shadow volumes
are the ones named `_prelight_`.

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
