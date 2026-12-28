# Conversion matrix

Every family is meant to convert to every other ([CONTRIBUTING.md](../CONTRIBUTING.md)). This page says how
far each pair is. It changes in the same commit as the code that changes a cell.

## How to read a cell

| Mark | Means |
| --- | --- |
| **built** n/m | the target engine's own compiler built n of m maps |
| read back n/m | n of m maps were written, read again and found equal: every solid, plane and texture |
| sample n | n maps were tried and all passed; "n of m" when some did not |
| so far | the run has not finished |
| entities only | the level went out without its geometry, which is all meshes |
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
| Source 1 (CSSO) | read back 83/83 | read back 83/83 | read back 83/83 | read back 83/83 | read back 83/83 | untested | - | - |
| GoldSrc (Half-Life) | **built** 124/125, read back 125/125 | **built** 124/125, read back 125/125 | **built** 125/125, read back 125/125 | read back 125/125 | read back 125/125 | untested | - | - |
| Quake 3 | **built** 36/36, read back 36/36 | **built** 36/36, read back 36/36 | **built** 36/36, read back 36/36 | read back 36/36 | read back 36/36 | untested | - | - |
| RTCW | **built** 47/47, read back 47/47 | **built** 41/47, read back 47/47 | **built** 47/47, read back 47/47 | read back 47/47 | read back 47/47 | untested | - | - |
| F.A.K.K. 2 | **built** 30/30, read back 30/30 | **built** 27/30, read back 30/30 | **built** 30/30, read back 30/30 | read back 30/30 | read back 30/30 | untested | - | - |
| Enemy Territory | **built** 5/6, read back 6/6 | **built** 0/6, read back 6/6 | **built** 5/6, read back 6/6 | read back 6/6 | read back 6/6 | untested | - | - |
| Jedi Academy | **built** 51/57, read back 57/57 | **built** 24/57, read back 54/57 | **built** 54/57, read back 56/57 | read back 57/57 | read back 57/57 | untested | - | - |
| Doom 3 BFG | **built** 59/60, read back 60/60 | **built** 34/60, read back 60/60 | **built** 60/60, read back 59/60 | read back 58/60 | read back 59/60 | untested | - | - |
| Call of Duty | **built** 36/49, read back 49/49 | **built** 10/49, read back 49/49 | **built** 49/49, read back 49/49 | read back 49/49 | read back 48/49 | untested | - | - |
| Unreal 3 (CrimeCraft) | read back 211/218 | **built** 190/218, read back 211/218 | **built** 208/218, read back 211/218 | read back 211/218 | read back 199/218 | untested | - | - |
| CoD 4, Black Ops | - | - | - | - | - | - | - | - |
| S.T.A.L.K.E.R. | **built** 15/30 | entities only 30 | **built** 27/30, with models | entities only 30 | entities only 30 | untested | - | - |

- **Built** maps come from `vbsp` of CSSO for Source, `sdHLCSG` and `sdHLBSP` of SDHLT 1.3.1 for GoldSrc, and
  `q3map2 -bsp` of NetRadiant-custom 20260114, with the shaders of Quake 3, for the Quake 3 family. Visibility
  and light were not computed for the last two. `dmap` has not been run.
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
| S.T.A.L.K.E.R. | Quake 3 family | `l01_escape`, `l10_radar`, `l12_stancia_2` | the conversion or `q3map2` had not finished after 170 seconds |
| Jedi Academy, Enemy Territory, Doom 3 | Source 1 | 8 | limits of `vbsp`: [issue 4](https://github.com/5hif7y/mapconv/issues/4) |
| Unreal 3 | all | 7 | sound and lobby sublevels with neither solids nor placed actors |
| Unreal 3 | Quake 3 family | `Maxym_Alley`, `villyard`, `bank_geom` | `q3map2` had not finished after 170 seconds; in `bank_geom`, a concave solid of 1270 sides |
| Unreal 3 | Unreal 3 | 12 | sides moved by up to 0.09 units, 2 units in `city05` |
| Unreal 3 | all but Unreal 3 | 71 solids in 26 levels | concave brushes that do not close a volume keep their planes and lose their shape (`convert.concave-open`); 252 others are divided |
| Enemy Territory, Jedi Academy | Quake 3 family | `oasis`, `duel8`, `ffa2`, `yavin1b` | `q3map2` had not finished after 170 seconds |
| Jedi Academy | GoldSrc | `duel4`, `ffa2`, `ffa4` | up to 21 faces off by 0.1 to 1.4 texels |
| Jedi Academy | Quake 3 family | `siege_hoth` | 2 faces off by 5.4 texels |
| Call of Duty | Unreal 3 | `dam` | 2 sides moved by 0.02 units |
| Doom 3 BFG | Doom 3 | `comm1`, `d3ctf3` | 13 faces whose texture the author repeats thousands of times. `comm1` also fails for the Quake 3 family |
| all but Quake 3 and Unreal 3 | GoldSrc | 114 | limits of the format and of its compiler: [issue 6](https://github.com/5hif7y/mapconv/issues/6) |
| Unreal 3 | GoldSrc | 21, and the 7 empty ones | concave brushes that do not close, and solids larger than the world of GoldSrc |
| Doom 3 BFG | Unreal 3 | `d3xpdm3` | one face with a stretched texture |

## What each target cannot hold

| Target | Curves | Meshes | Displacements |
| --- | --- | --- | --- |
| Source 1 | displacements | static props, with `--models` | yes |
| GoldSrc | lost, reported | lost, reported | lost, reported |
| Quake 3 family, Doom 3 | yes | `.ase` models with `--models`; `q3map2` puts them in the map, `dmap` has not been tried | curves |
| Unreal 3 | lost, reported | lost, reported | lost, reported |

S.T.A.L.K.E.R. levels are nothing but meshes, so what arrives in GoldSrc or Unreal 3 today is their
objects and lights. The terrain of Call of Duty is lost there for the same reason.
