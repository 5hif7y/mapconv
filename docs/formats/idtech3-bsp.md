# Compiled id Tech 3 maps

Package `q3bsp` reads IBSP 46 (Quake 3), IBSP 47 (RTCW, Enemy Territory), RBSP 1 (Jedi
Academy) and FAKK 12 (F.A.K.K. 2). Import only. `audit` checks every lump against the others.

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

Checked against `mp_base.map`, the only source at hand: same 287 patches and 6453 control
points, 4011 of 4080 brushes matched by bounds, and one texture size per texture in the 8106
faces that allow measuring it.

`mapconv verify` writes each of the 176 maps as classic or brush primitive, Valve 220 and id
Tech 4 text and reads it back: 13513638 of 13513638 face comparisons agree (2026-12-27).

For Source, patches become displacements. Curves that close to a point are spread until
every triangle has an area, because vbsp refuses the map otherwise.
