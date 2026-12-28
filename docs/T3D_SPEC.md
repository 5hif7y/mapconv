# Unreal Engine 3 editor text (`.t3d`)

The `t3d` package reads and writes the UnrealEd text interchange format. It is
**not** a package reader: `.upk`, `.udk` and `.u` files are out of scope.

The syntax implemented here follows the engine's own exporters,
`Development/Src/UnrealEd/Src/UnEdExp.cpp` in this workspace:

- `ULevelExporterT3D::ExportText` — `Begin Map` / `Begin Level NAME=` /
  `Begin Actor Class= Name= Archetype=` / `Begin Surface` / `End Map`;
- `UPolysExporterT3D::ExportText` — `Begin PolyList`, `Begin Polygon Item=
  Texture= Flags= Link= ShadowMapScale= LightingChannels=`, `Origin`, `Normal`,
  `TextureU`, `TextureV`, `Vertex`, `End Polygon`;
- `UModelExporterT3D::ExportText` — `Begin Brush Name=` wrapping the poly list;
- `UObjectExporterT3D::ExportText` — `Begin Object ... End Object` for nested
  objects (not mapped);
- `FPoly::CalcNormal` (`UnFPoly.cpp`) — the vertex order convention;
- `ECsgOper` (`EngineClasses.h`) — `CSG_Active 0`, `CSG_Add 1`, `CSG_Subtract 2`,
  `CSG_Intersect 3`, `CSG_Deintersect 4`.

Unreal's `SetFVECTOR` writes vectors as `%+013.6f,%+013.6f,%+013.6f`; the exporter
reproduces that shape (`+0128.000000,...`) so the output matches what UnrealEd
itself would write. `ue_precision` can be switched off for compact output.

## Supported constructs

| Construct | Import | Export |
| --- | --- | --- |
| `Begin Map [Name=]` | map name in metadata | written |
| `Begin MapPackage` | marked as an extension, warning | not written |
| `Begin Level [NAME=]` | level name -> world id | written as `NAME=` or `Level` |
| `Begin Actor Class= Name= Archetype=` | entity, class, id, archetype | written |
| actor properties (`Location=`, `Rotation=`, `CsgOper=`, ...) | typed where recognised, raw preserved | written |
| `Begin Brush Name=` | brush, id | written |
| `Begin PolyList` / `Begin Polygon` | faces | written |
| `Polygon` attributes `Item=`, `Texture=`, `Flags=`, `Link=`, `ShadowMapScale=`, `LightingChannels=` | `t3d.*` face properties + typed `flags`/`lightmap_scale` | written back from those properties |
| `Origin`, `Normal`, `TextureU`, `TextureV`, `Vertex` | plane, winding, texture projection | written |
| `Begin Surface` | noted, not geometry | empty section written |
| nested `Begin Object` | marker + warning | not written |
| `Begin Foliage` | marker + warning | not written |

## Shape of a brush

```text
Begin Actor Class=Brush Name=...
   CsgOper=CSG_Add
   Begin Brush Name=...
      Begin PolyList
         Begin Polygon Texture=<material> Flags=<bits> Link=<n>
            Origin   x,y,z
            Normal   x,y,z
            TextureU x,y,z
            TextureV x,y,z
            Vertex   x,y,z      (three or more)
         End Polygon
      End PolyList
   End Brush
   Location=(X=..,Y=..,Z=..)
End Actor
```

## Axes and scale

+X forward, +Y right, +Z up: left-handed. One unit is 2 cm, measured in CrimeCraft
([coordinates.md](coordinates.md)).

## Geometry rules

- The plane goes through the polygon vertices: `dist = dot(normal, Vertex[0])`.
  `Origin` is `FPoly::Base`, the texture projection origin, and is **not**
  guaranteed to lie on the polygon.
- `TextureU`/`TextureV` are texels per world unit; the IR stores them as the
  projection linear part with `u_offset = -dot(Origin, TextureU)`.
- Vertex order is checked, not assumed: the importer orients every winding
  counter-clockwise around the polygon normal, and the exporter emits the IR
  winding as-is (Unreal's `CalcNormal` uses the same cross-product convention).
- A brush with fewer than four polygons is reported; it is still imported so the
  data is not lost.

## Not supported

| Feature | Behaviour |
| --- | --- |
| native packages (`.upk`, `.udk`, `.u`) | out of scope |
| `Begin MapPackage` contents | preserved as a marker, reported, not converted |
| nested `Begin Object` subobjects/components | reported, dropped on export |
| foliage instances | reported, dropped |
| terrain (`ATerrain` exporter) | reported as an unknown actor block |
| UnrealScript (`.uc`) | not a map format; untouched |
| CSG evaluation | the exporter writes authored brushes; subtractive brushes are a VMF limitation, not evaluated |
| asset/material resolution | material paths kept as text |

## Fixtures

`tests/fixtures/unreal/cube.t3d` is authored for this repository: one brush actor
with a six-polygon cube of ±128 units, one `PointLight` with `Location` and
`Rotation`, one material, `Flags=1` on every polygon. Provenance: written by hand
from the exporter grammar above; redistributable with the project.

## What is lost when writing

Curves (`convert.patches-lost`), displacements and meshes (`convert.meshes-not-written`) have no spelling here.
Numbers have six decimals, so a plane defined by a sliver can move by up to 0.1 units.

## Checked

By reading back only; see [CONVERSION_MATRIX.md](CONVERSION_MATRIX.md). No Unreal editor has opened
the files written from the id Tech, GoldSrc, Call of Duty or X-Ray maps.

## References and provenance

**Used.** Facts of the format were taken from this. The adapter follows the engine's text exporters,
and nobody has reviewed whether some part comes closer to a translation than a list of facts should.

- The text exporters of the Unreal Engine 3 source, the files named above. It is Epic Games' **proprietary
  code**, not under a free licence.

**Measured by mapconv.**

- That text written here is read back equal, and the unit of 2 cm.

Works cited by several pages are in [REFERENCES.md](REFERENCES.md).
