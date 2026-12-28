# Compiled Source 1 maps (`.bsp`)

The `bsp` package reads compiled Source 1 maps (`VBSP`, version 20, Orange Box
era) and converts them into the canonical IR. There is no exporter: `mapconv` is
not a BSP compiler. To get a playable Source map, convert to VMF and compile it
with VBSP, or convert to T3D and let UnrealEd cook it.

## What the file gives us

| Lump | Used for |
| --- | --- |
| 0 entities | the entity list, parsed with the shared `kv` tree |
| 1 planes | brush side and face planes |
| 2 texdata + 43/44 string table | material names |
| 3 vertexes, 12 edges, 13 surfedges | face polygons |
| 5 nodes, 10 leaves, 16/17 leaf faces/brushes | the BSP tree, brush ownership |
| 6 texinfo | texture projection and material index |
| 7 faces | face planes, texinfo, displacements |
| 14 models | world model and brush-entity models |
| 18 brushes, 19 brush sides | authored brushes of brush entities |
| 26 dispinfo | displacement count, reported |

Record sizes matter and are not all obvious: `dnode_t` and `dleaf_t` occupy 32
bytes on disk (30 bytes of fields plus 2 bytes of padding), which the lump sizes
confirm (`nodes = length / 32`, `leafs = length / 32`). Leaf brush and leaf face
ranges were verified against the `leafbrushes`/`leaffaces` lump lengths of
`de_dust2`.

## Records

Little-endian. The file starts with `VBSP`, `i32` version, 64 entries of `i32` offset, `i32` length and 8
bytes this reader skips, and the `i32` map revision: 1036 bytes.

| Record | Bytes | Fields the converter reads, with their place |
| --- | ---: | --- |
| plane | 20 | 0 vec3 normal, 12 f32 distance |
| texdata | 32 | 12 i32 name (index in lump 44, which gives the offset in lump 43), 16 i32 width, 20 i32 height |
| vertex | 12 | vec3 |
| node | 32 | 0 i32 plane, 4 i32[2] children (negative is leaf `-1 - child`), 12 i16[3] mins, 18 i16[3] maxs, 24 u16 first face, 26 u16 count |
| texinfo | 72 | 0 f32[4] and 16 f32[4] texture axes with offset, in texels per unit; 32 the same for light; 64 i32 flags, 68 i32 texdata |
| face | 56 | 0 u16 plane, 2 u8 side, 4 i32 first edge, 8 i16 count, 10 i16 texinfo, 12 i16 displacement |
| leaf | 32 | 0 i32 contents, 20 u16 first face and count, 24 u16 first brush and count |
| edge, directed edge | 4, 4 | two u16 vertices; i32, negative for the edge walked backwards |
| model | 48 | 0 vec3 mins, 12 vec3 maxs, 24 vec3 origin, 36 i32 root node, 40 i32 first face and count |
| brush | 12 | i32 first side, i32 count, i32 contents |
| brush side | 8 | u16 plane, i16 texinfo, i16 displacement, i16 bevel |

## Axes and scale

+X east, +Y north, +Z up, right-handed, 1 unit = 1 inch.

## World geometry is reconstructed, not authored

A compiled BSP no longer stores the mapper's world brushes: the compiler cut the
world along the BSP tree. The reconstruction here is this project's own
implementation, written from the format description:

1. every non-empty leaf is the region behind all the planes on the path to it,
   bounded by the model's bounds — that region becomes one convex brush;
2. redundant planes are removed (duplicates, and planes that do not bound the
   region);
3. each side takes the material and texture projection of the largest face of its
   node that looks the same way and lies inside the brush;
4. a side no face touches is hidden and takes the material of the most opposite
   side, or the material of the leaf's contents (`TOOLS/TOOLSSKYBOX`,
   `TOOLS/TOOLSWATER`, `TOOLS/TOOLSNODRAW`).

Consequences, also stated in `docs/ir.md`: the brushes are **reconstructed**
(`winding_source = Derived`), not the brushes the mapper used. Several original
brushes may come back as one, and one as several.

Brush entities are different: their brushes are still in the brush lumps, so they
are read as authored (planes, sides, texinfo) and attached to the entity through
its model's leaves.

## Fidelity

| Feature | Behaviour |
| --- | --- |
| world brushes | reconstructed from the tree, reported as one brush per solid leaf |
| brush entity brushes | read from the brush lumps |
| materials | names only (`maps/de_dust2/...`); no VMT/VTF is read |
| texture projection | exact: texinfo stores texels-per-world-unit vectors |
| displacements | base surface exported, displacement geometry reported (`bsp.displacements`) |
| overlays, decals, sprites | entity/asset data preserved as properties where present, not converted |
| clip/origin/nodraw volumes | kept as brushes with their contents material |
| lightmaps, HDR lighting, cubemaps, visibility | not read (they are baked data) |
| embedded pakfile (textures) | not extracted |
| entity brush origins | brush planes are used as stored (world space) |

Measured on the bundled examples (2026-11, this machine, one thread):

| Map | Brushes | Faces | Time | Notes |
| --- | --- | --- | --- | --- |
| `cs_assault.bsp` | 1737 | 10 535 | 0.5 s | 890 entities |
| `de_dust2.bsp` | 1992 | 12 068 | 0.7 s | 69 displacements, 269 sides with mixed textures resolved by largest face |

Both maps are larger in `mapconv` terms than the source leaves suggest because a
few leaves produce fewer than four usable planes; those are counted in
`bsp.leafs-skipped`.

## Pipeline

```text
CS:S .bsp -> mapconv -> .vmf  -> Hammer/VBSP -> playable Source map
                      \-> .t3d -> UnrealEd import -> cook -> CrimeCraft .ccmap
```

Cooking the `.ccmap` belongs to the Unreal tools.

## Not known, not done

Displacements are counted and lose their shape (`bsp.displacements`); the VMF side already reads and
writes them. The page describes what the converter uses; `mapconv audit` interprets the other lumps.

## References and provenance

**Used.** Facts of the format were taken from these; no code was copied or translated from them.

- Record layouts and lump numbers: Valve's Source SDK headers (`public/bspfile.h`, under the Source SDK
  licence, not a free one).
- ericw-tools, `bsputil --decompile` (GPL-2.0-or-later), consulted as a description of the technique.

**Measured by mapconv.**

- Record sizes, against the lump lengths; ranges, in `de_dust2`; every number of "Fidelity".

**Further reading.** Not used to write the code.

- *BSP (Source)*, Valve Developer Community, <https://developer.valvesoftware.com/wiki/BSP_(Source)>, based on
  Rof's *The Source Engine BSP File Format* (2005).
- IANA media type `model/vnd.valve.source.compiled-map`, <https://www.iana.org/assignments/media-types/model/vnd.valve.source.compiled-map>.
  It states that the format has no official documentation.

Works cited by several pages are in [REFERENCES.md](REFERENCES.md).
