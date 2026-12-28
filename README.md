# mapconv

A multi-format, bidirectional map conversion toolkit for game engines and modding
workflows, built around a shared, engine-independent intermediate representation.

**Status: early development.** Conversion is *not* lossless; every approximation is reported. The CLI
is not yet a stable contract.

Every family is meant to convert to every other, in both directions, through the IR:

```text
 reads                                                     writes
 Source 1 .vmf, .bsp                                       Source 1 .vmf
 Quake 3, RTCW, ET, Jedi Academy, FAKK2 .map, .bsp         Quake 3 family .map
 GoldSrc .map, .bsp                               -> IR -> GoldSrc .map (Valve 220)
 Doom 3 BFG .map, .bproc                                   Doom 3 .map
 Unreal Engine 3 .t3d, cooked .ccmap                       Unreal Engine 3 .t3d
 Call of Duty .bsp, .map; CoD 4, Black Ops .ff              Call of Duty .map
 S.T.A.L.K.E.R. level
```

[CONVERSION_MATRIX.md](docs/CONVERSION_MATRIX.md) says, pair by pair, what has been tested and how.
[CONTRIBUTING.md](CONTRIBUTING.md) has the rule behind it.

## Quick start

Requires [Odin](https://odin-lang.org). No third-party dependencies.

```sh
make build                       # or: odin build . -out:mapconv.exe
./mapconv convert --input level.vmf --output level.t3d \
    --profile source1-to-unreal3
./mapconv inspect --input level.t3d
./mapconv validate --input level.t3d
make test
```

## CLI

```text
mapconv convert  --input <file> --output <file> [--content <dir>] [options]
mapconv inspect  --input <file> [--from <format>]
mapconv validate --input <file> [--from <format>]
mapconv extract  --input <file.ccmap|ccpk|bsp|vtf> --output <dir> [--content <dir>]   # DDS/OBJ/SMD/QC, BSP pakfile, or VTF
mapconv audit    --input <file>   # byte coverage: interprets vs skips, by class
mapconv audit    --corpus <dir> [--json] [--output <baseline.json>] [--diff <baseline.json>]
mapconv verify   --input <file.vpk|file.bsp>   # every CRC32 the file claims, checked
mapconv verify   --corpus <dir>               # every archive and pakfile in a tree
mapconv inventory --input <dir>   what a tree is made of, group by group, with a digest
mapconv model    --input <file.qc> --output <models dir>   # .mdl/.vvd/.vtx/.phy of an extracted prop, no studiomdl
mapconv --version
```

| Option | Meaning |
| --- | --- |
| `--from vmf|bsp|t3d|ccmap|map|map220|doom3` | override the input format (otherwise detected by extension, then by content) |
| `--to vmf|t3d|map|map220|doom3` | override the output format (otherwise detected from the output path) |
| `--profile <name>` | entity mapping profile: `default`, `source1-to-unreal3`, `unreal3-to-source1` |
| `--models <dir>` | write baked meshes as models: static props for Source, `.ase` for `map` and `doom3` |
| `--sizes <list>` | texture sizes of the source game, from `tools/texture_sizes.py` |
| `--report <file>` | write the diagnostic report to a file as well as stderr |
| `--content <dir>` | cooked install root (`CookedPC`), or the Source game root / `_dir.vpk`. Resolves mesh imports to their `.ccpk` packages, and turns a map's materials into DDS next to the output (`convert`, `extract`) |
| `--quiet` | print only errors |
| `--no-materials` | skip the per-material notes |

Exit codes: `0` success (warnings allowed), `1` the conversion produced errors and
no output was written, `2` usage or I/O error.

`inspect` prints the IR summary: format and variant, coordinate system, brush and
face counts, authored vs derived windings, entity classes, materials, bounds and
preserved extensions. `validate` imports the map and runs the structural checks
(degenerate planes, brushes with too few faces, non-finite data, non-convex
brushes, missing materials) without writing anything.

## Supported formats

| Format | Import | Export | Notes |
| --- | --- | --- | --- |
| Source 1 VMF (`.vmf`, format 100) | yes | yes | solids, sides, planes, texture axes, entity key/values, editor and unknown blocks preserved |
| Source 1 BSP (`.bsp`, version 20) | yes | no | world brushes reconstructed from the BSP tree, brush entities read from the brush lumps; displacements and baked data reported |
| Unreal Engine 3 T3D (`.t3d`) | yes | yes | actors, brushes, polygons, surface flags, materials, unknown properties preserved |
| CrimeCraft cooked packages (`.ccmap`/`.ccpk`) | brush volumes + BSP solids + actors | no | summary and tables, `UPolys` brush polygons, convex BSP solids, actors as entities (`StaticMeshActor` -> `prop_static`, lights -> `light` with `_light`). `extract` writes inline texture mips as DDS and static mesh LODs as OBJ; with `--content` it also resolves mesh imports to their `.ccpk` and writes SMD + QC. Materials are not converted |
| Quake family `.map` (Quake 3 and relatives, GoldSrc Valve 220, Doom 3) | yes | yes | brushes, curves, entities; see [QUAKE_MAP_SPEC.md](docs/QUAKE_MAP_SPEC.md) |
| id Tech 3 BSP (Quake 3, RTCW, ET, Jedi Academy, FAKK2) | yes | no | [IDTECH3_BSP_SPEC.md](docs/IDTECH3_BSP_SPEC.md) |
| GoldSrc BSP 30 (Half-Life) | yes | no | solids rebuilt from the tree; [GOLDSRC_BSP_SPEC.md](docs/GOLDSRC_BSP_SPEC.md) |
| Call of Duty BSP (IBSP 59) | yes | no | [COD1_BSP_SPEC.md](docs/COD1_BSP_SPEC.md) |
| Call of Duty 4 zone (`.ff`, the level without its drawing) | yes | no | [COD4_ZONE_SPEC.md](docs/COD4_ZONE_SPEC.md) |
| Black Ops zone (the same) | yes | no | [T5_ZONE_SPEC.md](docs/T5_ZONE_SPEC.md) |
| S.T.A.L.K.E.R. level (Shadow of Chernobyl) | yes | no | meshes, trees, collision, objects; [XRAY_LEVEL_SPEC.md](docs/XRAY_LEVEL_SPEC.md) |
| Doom 3 BFG `.bproc` | yes | no | drawn triangles; [IDTECH4_SPEC.md](docs/IDTECH4_SPEC.md) |
| Source 2, other engines | no | no | separate research |

## Format specifications

Each one is meant to be enough to write a reader without another source.

| Specification | Covers |
| --- | --- |
| [SOURCE_BSP_SPEC.md](docs/SOURCE_BSP_SPEC.md) | compiled Source 1 maps |
| [VMF_SPEC.md](docs/VMF_SPEC.md) | Source 1 editor maps |
| [SOURCE_MODEL_SPEC.md](docs/SOURCE_MODEL_SPEC.md) | `.mdl`, `.vvd`, `.vtx`, `.phy` of a static prop |
| [IDTECH3_BSP_SPEC.md](docs/IDTECH3_BSP_SPEC.md) | compiled maps of Quake 3, RTCW, ET, Jedi Academy, FAKK2 |
| [GOLDSRC_BSP_SPEC.md](docs/GOLDSRC_BSP_SPEC.md) | compiled Half-Life maps |
| [COD1_BSP_SPEC.md](docs/COD1_BSP_SPEC.md) | compiled Call of Duty maps |
| [COD4_ZONE_SPEC.md](docs/COD4_ZONE_SPEC.md) | Call of Duty 4 levels |
| [T5_ZONE_SPEC.md](docs/T5_ZONE_SPEC.md) | Black Ops levels |
| [QUAKE_MAP_SPEC.md](docs/QUAKE_MAP_SPEC.md) | the `.map` dialects of the Quake family |
| [IDTECH4_SPEC.md](docs/IDTECH4_SPEC.md) | Doom 3 BFG `.map` and `.bproc` |
| [T3D_SPEC.md](docs/T3D_SPEC.md) | Unreal Engine 3 editor text |
| [UE3_PACKAGE_SPEC.md](docs/UE3_PACKAGE_SPEC.md) | cooked Unreal Engine 3 packages |
| [XRAY_LEVEL_SPEC.md](docs/XRAY_LEVEL_SPEC.md) | S.T.A.L.K.E.R. levels |

Call of Duty 4 and Black Ops zones get theirs together with their readers.

## What is implemented

- `geom`: vectors, matrices, planes, windings, half-space clipping, brush face
  evaluation, tolerances, deterministic numeric formatting.
- `ir`: canonical document, brushes, faces with authored/derived windings,
  texture projections, entities, materials, opaque extensions, typed properties.
- `xform`: declared coordinate systems (Source 1, Unreal Engine 3), unit scales,
  plane/winding/entity/texture-projection transforms with mirroring handled
  explicitly.
- `diag`: three severities, stable namespaced codes, deterministic reports.
- `profile`: entity class mapping tables, data-driven and replaceable.
- `kv`: the shared Valve key/value block tree (VMF and the BSP entity lump).
- `ue3` also reads `Texture2D` objects and `UStaticMesh` geometry; `mapconv
  extract` writes inline texture mips as DDS files (streamed mips are reported)
  and one OBJ per LOD. With `--content <game root>`, every material a converted
  Source map names is resolved (VMT -> `$basetexture` -> VTF) and written as
  `textures/<material>.dds` next to the output, so no polygon is left named but
  blank: measured over the 82 maps of the corpus, 19,194 of 19,374 materials
  (99.07 %) and 5,200,879 of 5,233,701 faces (99.37 %) end up textured.
  With `--content <CookedPC>` for a UE3 package, mesh imports are resolved to
  their content package, UV set 0 is read from the legacy vertex buffer, and an
  SMD + QC are written for the first LOD. `convert` writes matching
  `models/mapconv/<package>/<mesh>.mdl` references, with embedded meshes named
  after the map package.
- `vmf` / `t3d` / `bsp` / `ue3`: format adapters. `bsp` imports compiled Source
  maps by reconstructing brushes from the BSP tree (method of ericw-tools'
  `bsputil --decompile`, see `docs/SOURCE_BSP_SPEC.md`). `ue3` reads the
  header and tables of cooked UE3 packages (`.ccmap`), see
  `docs/UE3_PACKAGE_SPEC.md`.
- `convert`: orchestration, entity mapping, validation, fidelity reporting,
  `inspect` summaries.

## Fidelity

Bidirectional does not mean lossless. Current, documented behaviour:

| Situation | Behaviour |
| --- | --- |
| Source units -> Unreal units | exact `1 in = 2.54 cm` scaling plus a Y mirror; reported as `convert.transform` |
| Entity classes | mapped through a profile; unmapped classes are kept and warned about |
| Entity properties | converted by rule tables (light colour/brightness, rotation, names); anything without a rule is reported and dropped |
| Entity rotation | derived from both engines' rotation matrices (pitch/yaw negated, roll preserved), reported as `convert.rotation-mapped` |
| Source VMF faces | have no vertices; T3D export derives polygon vertices by clipping the brush planes |
| Unreal subtractive brushes | VMF cannot express them; export warns and writes additive geometry |
| Materials | kept by name; no asset or material graph is converted |
| Lightmap scale, smoothing groups (VMF) | no T3D field; reported as dropped (`convert.surface-settings-dropped`) |
| Surface flags (T3D) | no VMF field; reported as dropped (`convert.surface-flags-dropped`) |
| Displacements, overlays, instances | detected and preserved opaquely or reported; never silently dropped |
| BSP world geometry | reconstructed from the compiled tree: the mapper's brushes are not in the file |
| BSP baked data (lightmaps, visibility, cubemaps, pakfile textures) | not read |
| T3D nested objects, foliage, MapPackage | reported; not converted |
| Unknown properties | preserved verbatim with their original text |

## Pipelines

```text
CS:S / CSSO .bsp  -> mapconv -> .vmf  -> Hammer + VBSP -> playable Source map
                             \-> .t3d -> UnrealEd import -> cook -> CrimeCraft .ccmap

CrimeCraft .ccmap -> UPolys brush volumes (implemented) -> IR -> .vmf
                    -> level model + actors + static meshes (next)
```

For engines that have a compiler or an editor, `mapconv` writes the editor's text: `.vmf`, `.t3d` and
the `.map` dialects of Quake 3, GoldSrc and Doom 3. It contains no BSP compiler and no Unreal cooker;
the engine's own tools finish the job.

## Architecture

```text
A.vmf  -> vmf importer -> canonical IR -> t3d exporter -> A.t3d
B.t3d  -> t3d importer -> canonical IR -> xform + profile -> vmf exporter -> B.vmf
```

See `docs/architecture.md` for the package boundaries and invariants,
`docs/ir.md` for the data model, `docs/coordinates.md` for the frames and units,
`docs/entity-mapping.md` for what happens to classes and properties,
`docs/diagnostics.md` for the diagnostic contract and the specifications below for
each format. `docs/testing.md` lists what the tests cover and the provenance
of the fixtures.

## Roadmap

Implemented:

- [x] Project conventions, build (`make`) and test infrastructure.
- [x] Adapter interfaces and conversion diagnostics.
- [x] First version of the canonical Map IR.
- [x] Coordinate-system and unit-conversion primitives.
- [x] VMF and T3D parsing and serialization with unknown-data preservation.
- [x] Brush, plane, winding and texture-projection conversion.
- [x] Initial entity mapping through profiles.
- [x] Typed entity property conversion for Source <-> Unreal: light colour and
      brightness, rotation (derived from both engines' matrices), names.
- [x] Bidirectional fixtures, validation and conversion reports.
- [x] Source 1 BSP importer: brush entities from the brush lumps, world geometry
      reconstructed from the BSP tree.
- [x] UE3 cooked package tables (`.ccmap`): summary, names, imports and exports,
      verified against all 218 CrimeCraft map packages.
- [x] UE3 object prelude (net index, tagged properties) and `UPolys` brush
      polygons, verified against real brush volumes.
- [x] CrimeCraft `.ccmap` -> VMF: one world brush per `UPolys`, with planes and
      texture projections; `villyard` yields 361 brushes / 3 199 faces.
- [x] UE3 `UModel` reader: bounds, vectors, points, BSP nodes, surfaces, verts,
      zones and bulk arrays, verified against real level models; polygons are
      resolved through the vertex pool.
- [x] Convex solid reconstruction from the level BSP tree (`UModel::PointCheck`
      semantics), with VMF faces, materials and texture vectors.
- [x] `ULevel` actor list: the `Actors` TTransArray, URL, model and component
      references, with class histograms in `inspect`.
- [x] Actor payloads: the `RF_HasStack` state-frame prelude, then `NetIndex` and
      tagged properties; Location, Rotation, DrawScale and the component's mesh
      reference become `prop_static` entities (`villyard`: 3 915).
- [x] Texture extraction: `Texture2D` mips to DDS (DXT1/3/5, BGRA8, G8, A8),
      with streamed mips reported (EntryLevel: 29 inline of 90).
- [x] Light actors: Brightness and LightColor from the light component become
      Source `light`/`light_spot`/`light_environment` entities with `_light`
      (villyard: 169 lights, EntryLevel: 16).
- [x] Static mesh geometry: the 576 legacy render-data path (kDOP tree, legacy
      interleaved vertex buffer, shadow extrusion, 16-bit indices, UV set 0);
      `extract` writes one OBJ per LOD (EngineMeshes: 3 meshes; city01: 2 meshes,
      3 LODs).
- [x] Source BSP pakfile: read the embedded ZIP (store and deflate) and write
      every entry (VTF/VMT/sounds); `cs_assault`: 214 entries, 3.9 MB.
- [x] VTF -> DDS: header (7.2/7.5), DXT1/3/5, BGRA8, BGR888, A8, largest mip;
      the 60 VTFs of `cs_assault` convert in one pass.
- [x] Byte-coverage audit: `mapconv audit` reports the bytes interpreted per
      class (all 218 maps: 49.66 % of 5.33 GB; see `AUDIT.md`).
- [x] Content resolution: a `CookedPC` index maps package names to `.ccpk` files;
      `extract --content` follows actor mesh imports, writes OBJ/SMD and a QC
      (`EntryLevel`: 22 embedded meshes, 1 referenced package).

Next, in rough order:

- [ ] Texture file cache support (`.tfc`) for streamed mips and UE3 material
      graphs to Source materials; run the generated QC through studiomdl.
- [ ] Unreal CSG evaluation/reconstruction for subtractive brushes when targeting
      brush-based formats.
- [ ] Class-scoped property rules and game-specific entity tables.
- [ ] Entity I/O (Source `target`/`outputs`, Unreal `Event`/`Tag` graphs).
- [ ] Material profile tables and resource reference resolution.
- [x] Game smoke test: `tools/game_smoke.py` launches CrimeCraft (offline mission, the
      command line from `CC-Offline-Server.bat`) or CSSO with a map, waits for it to load,
      captures the window and judges the frame. `tools/unrequire_admin.py` removes
      CrimeCraft's administrator requirement from its manifest, with a backup.
- [x] Checksum verification: `mapconv verify` reads every entry of a VPK or of a
      map's pakfile and compares the CRC32 the file claims with the bytes it has.
      The whole corpus (186 files, 303,718 entries) verifies in three minutes.
- [x] Machine-readable audit: `mapconv audit --json` writes the numbers a
      comparison needs, `--corpus` measures a whole tree, and `--diff` fails
      when coverage fell. `tests/baseline-corpus.json` is the measurement of
      the 629-file corpus (17,071,078,138 B, 2 uninterpreted): pointing
      `--diff` at it turns any regression into a non-zero exit.
- [ ] Review whether the mature IR should become a versioned interchange format.

## Non-goals for now

- Treating Valve 220 as the universal internal model.
- A dedicated converter per format pair.
- Flattening maps into static meshes or triangles during import.
- Native Unreal package parsing (`.upk`/`.udk`) as part of T3D support.
- Claiming behavioural equivalence between similarly named entity classes.

## License

MIT. See `LICENSE`.

The code is this project's own. [docs/REFERENCES.md](docs/REFERENCES.md) names every source its format facts
come from, with their licences, and the academic work behind the methods.
