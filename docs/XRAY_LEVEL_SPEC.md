# S.T.A.L.K.E.R. levels (`level`, `level.geom`, `level.cform`, `level.spawn`)

Package `xray` reads the compiled levels of Shadow of Chernobyl (version 14); nothing here writes
them yet ([PLAN-XRAY-WRITER.md](PLAN-XRAY-WRITER.md)). A level is a directory; give `mapconv` its
`level` file and it reads the other three next to it. They come inside `.db` archives, which this tool
does not open. Clear Sky and Call of Pripyat have not been tested. Numbers are little-endian.
"Not checked" marks a meaning taken from a format description that mapconv does not use and has
not measured.

All files but `level.cform` are a stream of chunks: `u32` number, `u32` size, content. Bit 31 of the number
marks a compressed chunk (not checked: no level uses it, and the reader does not unpack one).

## `level`

| Chunk | Holds |
| ---: | --- |
| 1 | `u16` version 14, `u16` quality (not checked) |
| 2 | materials: `u32` count and zero-ended texts, `shader/texture,lightmap,...`. The first is empty |
| 3 | visuals, one chunk each, numbered from 0 |
| 4 | portals, 80 bytes each |
| 6 | lights, 108 bytes each |
| 7 | glows, 18 bytes each |
| 8 | sectors, one chunk each |

Texture paths use `\`; the reader turns them into `/`.

**Visual.** Another stream of chunks:

| Chunk | Bytes | Holds |
| ---: | ---: | --- |
| 1 | 44 | `u8` version 4, `u8` kind, `u16` material, box and sphere |
| 6 | 20 + 8n | detail levels: 16 bytes, `u32` count, and per level `u32` first index, `u16` triangles, `u16` vertices |
| 10 | 4 + 4n | `u32` count and the numbers of the child visuals |
| 11 | 896 | flat picture for far away |
| 12 | 104 | placement: a 4 x 4 `f32` matrix by rows (x, y, z, origin), then ten `f32` of light (not checked) |
| 20 | 4 | number of a list of detail levels in `level.geom` |
| 21 | 24 | `u32` vertex buffer, first vertex, vertices, index buffer, first index, indices |
| 22 | - | a reduced copy for shadows, skipped |

| Kind | Is |
| ---: | --- |
| 0, 2 | geometry; 2 has detail levels |
| 1 | a group of visuals |
| 6 | a group with a far picture |
| 7, 11 | placed geometry (trees); 11 has detail levels |

Detail level 0 is the complete one. Its indices are relative to the visual's first index, and the
indices themselves to its first vertex.

**Light.** `u32` controller, `u32` kind (1 point, 2 spot, 3 sun), `f32[4]` colour, 32 bytes of other colours,
`vec3` position at 56, `vec3` direction at 68, `f32` range at 80, then falloff and cone (not checked).

## `level.geom`

| Chunk | Holds |
| ---: | --- |
| 1 | the version, as in `level` |
| 9 | `u32` count of vertex buffers. Each: its layout, `u32` vertices, the vertices |
| 10 | `u32` count of index buffers. Each: `u32` indices, `u16` each |
| 11 | `u32` count of detail lists. Each: as visual chunk 6 |

A layout is a list of eight-byte elements: `u16` stream, `u16` offset, `u8` type, `u8` method, `u8` use, `u8` number.
Type 17 ends it. Types 0 to 7 take 4, 8, 12, 16, 4, 4, 4 and 8 bytes. Use 0 is the position, 3 the normal (a colour,
so in the order z, y, x) and 5 a texture coordinate; number 0 is the drawn texture, as two shorts.

## `level.cform`

| At | Type | Field |
| ---: | --- | --- |
| 0 | u32 | version 4 |
| 4, 8 | u32, u32 | vertices, triangles |
| 12 | f32[6] | box |
| 36 | f32[3] each | vertices |
| then | u32[4] each | three vertices, and a number with the collision material (not checked) |

## `level.spawn`

One chunk per object: `u16` 1, zero-ended class, zero-ended name, two `u8` (not checked), `vec3` position,
`vec3` angles, 10 bytes of ids and flags (not checked), and the state of its class, which is not read.

## Axes and scale

1 unit is 1 metre, +Y is up and the axes are left-handed: this comes from the format
description, not from a measurement of ours.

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

| Shadow of Chernobyl, 2026-12-27 | |
| --- | ---: |
| Levels read | 30 of 30 |
| `level`, `level.geom`, `level.cform` | every byte |
| `level.spawn` not read | 1490336 bytes of class-specific state |

The 14 levels under 45 MB and `testers_mp_railroad` were converted with `--models`, and CSSO's `vbsp` compiles all of them. 9 levels are wider than its 32768 units; the
list with sizes is in [issue 3](https://github.com/5hif7y/mapconv/issues/3). Six more fit and
were read but not compiled. A 57 MB level already takes 300 MB of models. No level has been
opened in the game.

## References and provenance

**Used.** Facts of the format were taken from these; no code was copied or translated from them.

- The maintainer's unpublished format notes. Their authority is the source of the X-Ray 1.0 engine and its
  level compiler, as packaged in the public repository `ixray-team/ixray-1.0-stsoc`. That code belongs to GSC
  Game World and is **not under a free licence**. Axes, units and the names of the chunks come from there.

**Measured by mapconv.**

- That the chunks of `level`, `level.geom` and `level.cform` account for every byte of 30 levels, which
  way triangles face, and the steps of the texture coordinates.
- The separator between shader and texture, `/`, read in the files; the notes had it wrong.

**Further reading.** Not used to write the code.

- *Anomaly Modding Book*, <https://anomaly-modding-book.netlify.app/docs/references/file-formats>. About a later
  engine than this one.

Works cited by several pages are in [REFERENCES.md](REFERENCES.md).
