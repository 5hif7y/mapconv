# Plan: more engine families

mapconv started with Source 1 and Unreal 3. This is the plan for id Tech 3 and its
relatives, GoldSrc, Call of Duty, Doom 3 and X-Ray (Stalker). It says what each format
holds, what the IR can carry, what had to be added, and in which order the readers land.
The state of each row is kept up to date here.

## What each format holds

"Brushes" means convex solids stored as planes. "Surfaces" is what the game draws.

| Format | Brushes | Surfaces | Curves | Placed models | Entities | State |
| --- | --- | --- | --- | --- | --- | --- |
| `.map` classic (Quake 3, RTCW, ET, FAKK2, CoD1 collision maps) | authored | from the brushes | `patchDef2` | entity `model` key | text | **reads and writes** |
| `.map` Valve 220 (GoldSrc) | authored | from the brushes | none | entity `model` key | text | **reads and writes** |
| `.map` brush primitives (`brushDef`) | authored | from the brushes | `patchDef2`, `patchDef3` | entity `model` key | text | **reads and writes** |
| IBSP 46 (Q3), 47 (RTCW, ET) | compiled, complete | polygons, meshes | control points kept | baked into meshes | text | **reads** |
| RBSP 1 (Jedi Academy) | as IBSP | as IBSP, 4 light layers | as IBSP | baked | text | **reads** |
| FAKK 12 (FAKK2) | as IBSP | as IBSP | as IBSP | baked, `.tik` by entity | text | **reads** |
| BSP 30 (GoldSrc) | **none**: rebuilt from the BSP tree | polygons | none | entity `model` key | text | **reads** |
| IBSP 59 (CoD1) | compiled, complete | triangle soups | control points kept, without texture | xmodel by entity | text | **reads** |
| Doom 3 `.map` | authored (`brushDef3`) | from the brushes | `patchDef2`, `patchDef3` | entity `model` key | text | **reads and writes** |
| Doom 3 BFG `.bproc` | none | triangles per area | tessellated | entity `model` key | none | **reads** |
| X-Ray `level`, `level.geom` | **none** | triangle meshes, instanced trees | none | visuals, spawn objects | none | **reads** |
| X-Ray `level.cform` | **none** | collision triangles | none | none | none | **reads** |
| X-Ray `level.spawn` | shapes | none | none | visual names | binary packets | **reads** class, name and place |
| CoD4 / Black Ops zones (`.ff`) | hull vertices or planes | triangle surfaces | tessellated | static model list | text | planned |

## What the IR carries

A brush stays what it was: a convex solid with authored planes. Four things in the table
are not that, and turning them into triangles, or triangles into brushes, would destroy
what the source says. They get their own records, all owned by the world or by an entity
the same way brushes are.

| Addition | Holds | Why not reuse a brush |
| --- | --- | --- |
| `Patch` | grid of quadratic Bezier control points, each with position, texture coordinate, normal and colour | the control points are the authored curve; a tessellation cannot be edited back |
| `Mesh` | indexed triangles in sections by material, with a role: drawn, collision or both | X-Ray and `.proc` have no solids; a mesh can be open, so it has no inside |
| `Height_Grid` | rows of points over a quad | Source displacements and Unreal terrain are regular grids; both can be written back |
| normalised texture projection | a projection whose unit is one whole texture | compiled id Tech maps store `st`, not pixels, and the texture size lives in another file |

Placed models remain entities. The `model` key names the asset, and position, angles and
scale place it; a mesh stored in the map itself is referenced by index, so a hundred equal
trees are one mesh and a hundred entities.

## What an exporter does with them

Never in silence: each fallback has a diagnostic code and a count.

| Target | Patch | Mesh | Height grid |
| --- | --- | --- | --- |
| Quake 3 `.map` | `patchDef2`, exact | left out, reported; exported as a model by `extract` | patch grid |
| Valve 220 | left out, reported | left out, reported | left out, reported |
| VMF | displacement on a carrier brush | model (`prop_static`) with `--models` | displacement |
| T3D | left out, reported | static mesh reference | left out, reported |

## Class names between engines

Mapping every engine to every other would need a table per pair. Source 1 already has
the richest set of classes here, so its names are the common language: each family has one
table to and from Source classes, light keys and tool textures, and any other conversion
goes through them. A class without a counterpart is reported and kept.

## Axes and scale

Each family declares a `CoordinateSystem`. Scale is measured, not assumed: player hull,
step height, and door or crate sizes in the real maps. The measurement goes in the
format's page under `docs/formats/`.

## Order

1. **Text `.map`** first: it is the only brush format shared by five of the families, it is
   the target that lets the others be checked by round trip, and there is real data to
   measure it on (473 collision maps in Call of Duty, one map with curves in RTCW).
2. **IBSP 46/47, RBSP, FAKK**: one reader, four layouts.
3. **BSP 30**: solids must be rebuilt from the tree, which the Source decompiler does not do.
4. **IBSP 59**: brushes like id Tech 3 in different records.
5. **Doom 3** `.map` and `.proc`.
6. **X-Ray**: the first family that is all meshes.
7. **CoD4 and Black Ops zones**: next. The published structure tables come from GPL descriptions,
   so mapconv locates the map assets in the unpacked zone and checks them by measurement.
8. **Source 1 and UE3 gaps**: displacements, overlays, 3D skybox, terrain, sky domes.

## When a format is done

- Every real map reads, or the exact list of those that do not, with the reason.
- `audit` attributes every byte of the file to a structure.
- Tests on small synthetic maps written for this repository, including broken ones.
- An entity table, measured axes and scale, and a page in `docs/formats/`.
- One full conversion into another engine, checked by that engine's tools or by reading
  the result back and comparing.
- Everything lost in a conversion appears as a diagnostic.

No game data is stored here, not even as a fixture. Layouts come from public
documentation and from measuring files; no engine source is copied or translated.
