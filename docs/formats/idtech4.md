# Doom 3 BFG maps

The game ships the source of every map: `.map` version 2, read by package `quake` like any text
map. Package `d4proc` reads `.bproc`, the compiled drawing. Both live in `.resources`
containers, which `tools/unpack_maps.py` opens.

## `.map`

- Points are in world coordinates even when the entity has an origin.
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

D3_PLACEHOLDER
