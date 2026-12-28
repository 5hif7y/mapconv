# Writing a S.T.A.L.K.E.R. level: plan

mapconv reads X-Ray levels and does not write them. This is what a writer needs. Nothing here
is implemented.

## Two routes

| Route | For | Against |
| --- | --- | --- |
| Write the editor's project and run the game's own compiler (`xrLC`) | The engine's tool computes light, sectors and the drawing tree | The project format is not documented in this repository, the compiler has to come from the SDK of the publisher, and it needs the material library of the game |
| Write the compiled level directly | The four files are already read to the last byte, so each part can be checked by reading it back | Everything the compiler computes is ours to produce |

**Direct writing comes first.** The reader is the test: write, read back, compare by numbers,
as with every other format. The SDK route stays open for final light.

## Target: a small multiplayer level

A multiplayer level needs no navigation graph (`level.ai`) and no entry in the single-player
game graph. In the smallest one of the game, `testers_mp_pool`, the directory holds:

| File | Bytes | Needed | State |
| --- | ---: | --- | --- |
| `level` | 135815 | materials, visuals, portals, lights, sectors | read, not written |
| `level.geom` | 3504428 | vertex and index buffers | read, not written |
| `level.geomx` | 1253814 | a reduced copy for shadows | not read; try without it |
| `level.cform` | 922276 | collision triangles with a material each | read, not written |
| `level.spawn` | 9068 | placed objects | class, name and place are read |
| `level.game` | 1276 | multiplayer spawn points | not read |
| `level.ltx`, `level.env_mod`, `level.snd_env`, `level.snd_static` | under 400 each | weather, limits, sound | not read; text or small |

Light maps are textures next to these files. Without them the level needs a material that does
not ask for one.

## Steps, each with its check

1. **Triangulate** every solid, curve and displacement into meshes with a material and texture
   coordinates. *Check: the area of the drawn sides, before and after.* Useful for other
   targets too: UE3 static meshes and `.ase`.
2. **`level.cform`**. *Check: read back, same triangles.*
3. **`level.geom` and `level`** with one sector, no portals, plain visuals of at most 65535
   vertices and a bounding-volume tree over them. *Check: read back; every triangle, material
   and coordinate equal.*
4. **`level.spawn` and `level.game`**: spawn points and lights only. *Check: the reader, then
   the objects of a shipped level written again and compared byte by byte.*
5. **Materials**: each needs an engine shader and a collision material that exist in the game.
   A table from texture words to the collision materials of the game, with a default.
6. **Open it in the game.** Nothing before this step proves the engine accepts the files.

## Rewriting a shipped level is the first milestone

Reading a level of the game and writing it back must give an equal level. That separates format
mistakes from conversion mistakes, and it needs steps 2 to 4 only.

## Open questions

- Whether the engine starts a level without `level.geomx` and light maps.
- What the engine requires of the drawing tree: depth, size of a leaf, overlap.
- The heading of objects, still unchecked against the game.
- Whether a character of the game fits the doors and corridors of another one at 39.37 units
  per metre. Not measured.
