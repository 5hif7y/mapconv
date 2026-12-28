# S.T.A.L.K.E.R. levels

Package `xray` reads the compiled levels of Shadow of Chernobyl (version 14). Import only. A
level is a directory; give `mapconv` its `level` file and it reads the other three next to it.

| File | Holds |
| --- | --- |
| `level` | materials, visuals, lights, portals, sectors |
| `level.geom` | vertex and index buffers every visual points into |
| `level.cform` | collision triangles |
| `level.spawn` | placed objects |

The levels come inside `.db` archives, which this tool does not open.

## What becomes what

- **There are no solids.** Every drawn visual is a mesh, and so is the collision, in blocks of
  16384 triangles. Written to a text map they are left out, and the diagnostic counts them.
- **Trees** are visuals with a placement. One shape is stored once and placed many times: the
  first level has 4510 copies of 176 shapes. In Source each size, rounded to a sixteenth, is a
  model.
- **Detail levels**: the first, complete one is taken. The flat pictures of far objects are not.
- **Lights** become `light` with their range, and the sun `light_environment`. Brightness is an
  estimate.
- **Objects** keep class, name and place. The rest of their packet depends on the class and is
  not read (`xray.spawn-state`). Few classes have a counterpart; the others keep their name.
  Their heading comes from the format description and has not been checked against the game.
- **Collision materials**, portals and baked light are not converted, and it is said.

## Measured

- Triangles follow their stored normal: 992695 of 992696 in the first level.
- Texture coordinates are shorts. Level geometry uses 1024 steps per texture and trees 2048:
  most trees stop at exactly 2048, one whole texture.

1 unit is 1 metre, +Y is up and the axes are left-handed: this comes from the format
description, not from a measurement of ours.

| Shadow of Chernobyl, 2026-12-27 | |
| --- | ---: |
| Levels read | 30 of 30 |
| `level`, `level.geom`, `level.cform` | every byte |
| `level.spawn` not read | 1490336 bytes of class-specific state |

The 14 levels under 45 MB and `testers_mp_railroad` were converted with `--models`, and CSSO's `vbsp` compiles all of them. 9 levels are wider than its 32768 units; the
list with sizes is in [issue 3](https://github.com/5hif7y/mapconv/issues/3). Six more fit and
were read but not compiled. A 57 MB level already takes 300 MB of models. No level has been
opened in the game.
