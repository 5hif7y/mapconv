# Compiled GoldSrc maps

Package `hlbsp` reads BSP 30 (Half-Life). Import only. The Blue Shift variant, with the first
two lumps swapped, is recognised but only a synthetic file has tested it.

There is no signature: a file is BSP 30 when its first four bytes say 30 and its fifteen lumps
fit inside it.

| Half-Life, 2026-12-27 | |
| --- | ---: |
| Maps read | 125 of 125 |
| Lumps refused | 0 of 1875 |
| Bytes explained | 99.99 % |

The other 30332 bytes are light and visibility that nothing in the map points at.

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
over every limit: thousands of its solids are sky or belong to entities, which cannot become
models. No map has been opened in the game.

Ladders and monster clips become compiler textures in the world. Written as Valve 220, Quake 3
or id Tech 4 text and read back, every face keeps its plane and texture.
