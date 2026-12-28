# Conversion matrix

Every family is meant to convert to every other ([CONTRIBUTING.md](../CONTRIBUTING.md)). This page says how
far each pair is. It changes in the same commit as the code that changes a cell.

## How to read a cell

| Mark | Means |
| --- | --- |
| **built** n/m | the target engine's own compiler built n of m maps |
| read back n/m | n of m maps were written, read again and found equal: every solid, plane and texture |
| sample n | the same as read back, for n maps only |
| untested | mapconv writes it and nobody has measured the result |
| - | not written yet |

Read back means that the file says what was meant. It does not mean that the target engine accepts
it. No map converted between two families has been opened in a game yet.

The tolerances are 0.01 units for a plane and 0.1 texels for a texture. A map with one face over them
does not count as equal; the section below lists those.

## Sources and targets

| From \ to | Source 1 | GoldSrc | Quake 3 family | Doom 3 | Unreal 3 | Call of Duty | CoD 4, Black Ops | S.T.A.L.K.E.R. |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| *written as* | `.vmf` | `.map` Valve 220 | `.map` | `.map` version 2 | `.t3d` | `.map` | - | - |
| Source 1 (CSSO) | sample 3 | sample 3 | sample 3 | sample 3 | sample 3 of 4 | untested | - | - |
| GoldSrc (Half-Life) | **built** 124/125, read back 125/125 | read back 125/125 | read back 125/125 | read back 125/125 | read back 125/125 | untested | - | - |
| Quake 3 | **built** 36/36, read back 34/36 | read back 36/36 | read back 36/36 | read back 36/36 | read back 34/36 | untested | - | - |
| RTCW | **built** 47/47, read back 44/47 | read back 47/47 | read back 47/47 | read back 47/47 | read back 44/47 | untested | - | - |
| F.A.K.K. 2 | **built** 30/30, read back 30/30 | read back 30/30 | read back 30/30 | read back 30/30 | read back 30/30 | untested | - | - |
| Enemy Territory | **built** 5/6, read back 2/6 | read back 6/6 | read back 6/6 | read back 6/6 | read back 2/6 | untested | - | - |
| Jedi Academy | **built** 51/57 | untested | untested | untested | untested | untested | - | - |
| Doom 3 BFG | **built** 59/60, read back 60/60 | read back 47/60 | read back 47/60 | read back 58/60 | read back 56/60 | untested | - | - |
| Call of Duty | **built** 36/49 | sample 1 | sample 1 | sample 1 | sample 5 of 6 | untested | - | - |
| Unreal 3 (CrimeCraft) | sample 34 | untested | sample 160 | untested | sample 154 | untested | - | - |
| CoD 4, Black Ops | - | - | - | - | - | - | - | - |
| S.T.A.L.K.E.R. | **built** 15/30 | untested | sample 1 | sample 1 | untested | untested | - | - |

- **Built** maps come from `vbsp` of CSSO. The compilers of the other engines have not been run yet:
  q3map2, the Half-Life tools and `dmap` are next.
- **Call of Duty** maps are a Quake 3 `.map` with one more number at the end of each face, which mapconv
  reads and does not write. Its compiler has not been tried.
- **Quake 3 family** as a target is one dialect for Quake 3, RTCW, Enemy Territory, Jedi Academy and
  F.A.K.K. 2. The entity names of each game are not told apart.

## Why some maps are missing from a cell

| Source | Target | Maps | Why |
| --- | --- | --- | --- |
| Call of Duty | Source 1 | 13 | wider than Source allows: [issue 1](https://github.com/5hif7y/mapconv/issues/1) |
| GoldSrc | Source 1 | `rocket_frenzy` | over the solid limits: [issue 1](https://github.com/5hif7y/mapconv/issues/1) |
| S.T.A.L.K.E.R. | Source 1 | 9 | wider than Source allows: [issue 3](https://github.com/5hif7y/mapconv/issues/3). Six more fit and were not compiled |
| Jedi Academy, Enemy Territory, Doom 3 | Source 1 | 8 | limits of `vbsp`: [issue 4](https://github.com/5hif7y/mapconv/issues/4) |
| Unreal 3 | all | 7 | sound and lobby sublevels with neither solids nor placed actors |
| Unreal 3 | Unreal 3 | `Maxym_Alley`, `slum03`, `midtown_sub01`, `Arena01_Solo_all` | sides moved by up to 0.08 units |
| Unreal 3 | all but Unreal 3 | 59 solids in 24 levels | concave brushes that do not close a volume keep their planes and lose their shape (`convert.concave-open`); 201 others are divided |
| Quake 3, RTCW, Enemy Territory | Source 1, Unreal 3 | 9: `pro-q3dm13`, `pro-q3tourney2`, `mp_dam`, `mp_rocket`, `mp_tram`, `battery`, `fueldump`, `goldrush`, `oasis` | up to 41 sides each with the right place and another texture name. In `pro-q3dm13` a repeated side was compared with the wrong copy, which is corrected; the others have not been run again |
| Doom 3 BFG | Doom 3 | `comm1`, `d3ctf3` | 13 faces whose texture the author repeats thousands of times |
| Doom 3 BFG | GoldSrc, Quake 3 family | 13 | up to 22 faces each, most of them off by 0.1 to 1.5 texels |
| Doom 3 BFG | Unreal 3 | `d3xpdm1`, `d3xpdm3`, `erebus3`, `erebus4` | a solid too thin to have polygons, or a stretched texture |

## What each target cannot hold

| Target | Curves | Meshes | Displacements |
| --- | --- | --- | --- |
| Source 1 | displacements | static props, with `--models` | yes |
| GoldSrc | lost, reported | lost, reported | lost, reported |
| Quake 3 family, Doom 3 | yes | `.ase` models with `--models`; no compiler has read them | curves |
| Unreal 3 | lost, reported | lost, reported | lost, reported |

S.T.A.L.K.E.R. levels are nothing but meshes, so what arrives in GoldSrc or Unreal 3 today is their
objects and lights. The terrain of Call of Duty is lost there for the same reason.
