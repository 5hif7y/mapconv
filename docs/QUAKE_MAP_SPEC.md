# Editor maps of the Quake family (`.map`)

The editor source of the Quake family. Package `quake` reads and writes four spellings
of the same thing; `.map` is their common extension, and the first face decides which
one a file uses (`quake.detect`).

| Spelling | IR format | CLI name | Used by |
| --- | --- | --- | --- |
| classic | `Quake3_MAP` | `map` | Quake 3, RTCW, ET, Jedi Academy, FAKK2, Call of Duty collision maps |
| brush primitives (`brushDef`) | `Quake3_MAP` | `map` | id Tech 3 editors, optional |
| Valve 220 | `Valve_220` | `map220` | GoldSrc; q3map2 reads it too |
| id Tech 4 (`brushDef3`) | `Doom3_MAP` | `doom3` | Doom 3, Quake 4, Prey |

## Grammar

```text
file      = [ "Version" number ] entity*
entity    = "{" ( "key" "value" | primitive )* "}"
primitive = "{" ( face* | brushDef | brushDef3 | patchDef2 | patchDef3 | other ) "}"
```

`//` starts a comment, except inside quotes. Quotes have no escapes. A texture name ends
at a blank and may contain anything else: GoldSrc uses names that start with `{`.

```text
classic    ( x y z ) ( x y z ) ( x y z ) texture shift_x shift_y rotate scale_x scale_y [contents surface value [0]]
Valve 220  ( x y z ) ( x y z ) ( x y z ) texture [ ux uy uz shift ] [ vx vy vz shift ] rotate scale_x scale_y
brushDef   ( x y z ) ( x y z ) ( x y z ) ( ( a b c ) ( d e f ) ) texture contents surface value
brushDef3  ( nx ny nz d ) ( ( a b c ) ( d e f ) ) "texture" contents surface value
```

- Plane from points: `normal = (p0 - p1) x (p2 - p1)`, out of the brush, the same rule as VMF.
- Plane in `brushDef3`: `n . p + d = 0`, so the IR distance is `-d`.
- `contents` bit `0x8000000` on any face makes the brush detail (`Brush.detail`).
- Call of Duty writes a fourth number, always 0.

## Texture mapping

**Classic** projects along the axis closest to the normal; the first of floor, ceiling,
+X, -X, +Y, -Y wins a tie. Floors use `s = +X, t = -Y`; walls facing X use `s = +Y, t = -Z`;
walls facing Y use `s = +X, t = -Z`. The axes turn by `rotate` degrees, are divided by the scale
(0 counts as 1), and the shift is added, in texels:

```text
u = (cos r . s - sin r . t) / scale_x + shift_x
v = (sin r . s + cos r . t) / scale_y + shift_y
```

**Valve 220** stores both axes and has no implied projection.

GoldSrc's compiler tells the format by worldspawn's `"mapversion" "220"` and not by the faces. It also wants
texture names of 15 letters at most, one content per solid, no two sides on a plane, and no solid
thinner than about 0.2 units. mapconv adapts the map to all of it when it writes Valve 220.

**Brush primitives** store whole textures, not texels: `s = a X + b Y + c`, `t = d X + e Y + f`, with
X and Y the point along two face axes. For a normal n they are `X = (-sin z, cos z, 0)` and
`Y = (n.z cos z, n.z sin z, -|n.xy|)`, z being the yaw of the normal and 0 for floors and ceilings.
The IR marks these projections `normalized`.

Any affine mapping of a face can be written as a brush primitive or with Valve axes. The
classic form can hold it only when the two axes stay perpendicular after projecting them
on the axis plane. So the exporter for `map` picks:

1. brush primitives, when a face is normalised and its texture's size is unknown;
2. classic, when every face fits;
3. Valve 220 axes otherwise, reported as `map.valve-axes`.

Changing between texels and whole textures needs the texture's size. When nobody
measured it, 128 x 128 is assumed and `map.texture-size-unknown` says for how many textures.

## Curves

```text
patchDef2 { texture ( width height contents surface value ) ( width lists of height points ( x y z s t ) ) }
patchDef3 { texture ( width height subdiv_x subdiv_y contents surface value ) ( ... ) }
```

Both sizes are odd, 3 or more. Every 3 x 3 points starting at an even row and column form a
biquadratic Bezier piece. The IR keeps the control points (`ir.Patch`), by rows.
Valve 220 has no curves: `map.patches-lost`.

## Axes, scale and entities

+X east, +Y north, +Z up, right-handed; one unit is one Source unit (measured in GoldSrc only, see
[coordinates.md](coordinates.md)). The first entity is `worldspawn`. In Doom 3 the planes of an entity's
brushes are relative to its origin and its curves are not ([IDTECH4_SPEC.md](IDTECH4_SPEC.md)).

## What is lost when writing

| Loss | Where | Code |
| --- | --- | --- |
| Curves | Valve 220 | `map.patches-lost` |
| Meshes | all, without `--models` | `convert.meshes-not-written` |
| Meshes | Valve 220, also with `--models` | `convert.meshes-not-written` |

With `--models` a Quake 3 or Doom 3 map gets its meshes as `.ase` models next to it. `q3map2` reads them:
27 of 30 S.T.A.L.K.E.R. levels build this way. `dmap` has not been tried.

## Not read

`terrainDef`, `mesh` and `curve` blocks are kept as text and reported
(`map.unknown-primitive`); a file with one does not count as read in `audit`.

## Measured

`mapconv audit --corpus` reads every byte or none of a file; `mapconv verify` writes the map in
the three formats, reads it back and compares each face at its corners: the plane to
0.01 units, the texture to 0.1 texels.

| Data, 2026-12-27 | Files | Read | Round trip |
| --- | ---: | ---: | --- |
| Call of Duty 1 collision maps | 473 | 473 | every face, in the three formats |
| RTCW `mp_base.map` (4080 brushes, 287 patches, 832 entities) | 1 | 1 | 73221 of 73221 faces |

`tools/unpack_maps.py` takes maps out of `.pk3` archives for these runs.

## Texture sizes

Compiled maps and brush primitives store repeats of a texture, not texels. Formats that want
texels need its size: `tools/texture_sizes.py <game> <list>` writes one line per material, and
`convert --sizes <list>` reads it. Without the list a texture counts as 128 x 128 and
`convert.texture-size-unknown` says how many were guessed.

## References and provenance

**Used.** Facts of the format were taken from these; no code was copied or translated from them.

- The maintainer's unpublished format notes, which name the map compiler of OpenMOHAA (GPL-2.0) for what no
  file at hand shows, `terrainDef` among it.
- ericw-tools (GPL-2.0-or-later), consulted for the order of the three points of a plane.

**Measured by mapconv.**

- The grammar, on 473 Call of Duty collision maps, one RTCW map and 60 Doom 3 BFG maps.
- The face axes of brush primitives, against the drawing of three Doom 3 BFG maps.

**Further reading.** Not used to write the code.

- *MAP (file format)*, Valve Developer Community, <https://developer.valvesoftware.com/wiki/MAP_(file_format)>.
- *MAP (file format)*, idTech4 ModWiki, <https://modwiki.dhewm3.org/MAP_(file_format)>.

Works cited by several pages are in [REFERENCES.md](REFERENCES.md).
