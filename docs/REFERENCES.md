# References

Where the facts in this repository come from. Each `_SPEC.md` ends with its own section; this page
holds what they share and the academic background.

Three things are kept apart everywhere:

- **Used**: a source whose facts are in the code or in the pages, whatever its licence.
- **Measured by mapconv**: what was found or confirmed in real files. The numbers are on each page.
- **Further reading**: good documents on the subject that were not used to write the code.

## Authorship

The code and the text are this project's own, written with the help of an AI assistant (Claude, by
Anthropic), as the commit messages say. The rule is to copy or translate no code from the
sources below, GPL or not, and to take only facts: where a field is, how long it is, what it means. One
part has not been reviewed against that rule: the Unreal Engine 3 readers, which follow the engine's own
code field by field.

## Sources used

| Source | Licence | Used for |
| --- | --- | --- |
| The maintainer's format notes | unpublished | id Tech 3, GoldSrc, Call of Duty, Doom 3 BFG, X-Ray. The rows marked * reached mapconv through them |
| ioquake3 * | GPL-2.0-or-later | names in IBSP 46 |
| iortcw, ET: Legacy * | GPL-3.0 with additional terms | names in IBSP 47 |
| `jk3src` * | GPL-2.0 | names in RBSP 1 |
| Ritual's FAKK2 SDK * | not free | names in FAKK 12 |
| OpenFAKK2 *, OpenMOHAA * | GPL-2.0 | FAKK 12; text maps |
| ReHLDS * | MIT, parts GPL-2.0-or-later | meanings in BSP 30 |
| Xash3D FWGS * | GPL-3.0 | meanings in BSP 30 |
| LibBSP * | CC0 | Call of Duty lumps |
| map-viewer-cod * | MIT | Call of Duty maps |
| OpenIW2 * | GPL-2.0 | related Call of Duty 2 formats |
| `cod2engine` * | AGPL-3.0 as declared; decompiled code | names of Call of Duty 2 lumps |
| OpenAssetTools * | GPL-3.0-or-later | offsets in Call of Duty 4 zones |
| DOOM-3-BFG * | GPL-3.0 with additional terms | `.bproc` |
| X-Ray 1.0 engine source (`ixray-1.0-stsoc`) * | GSC Game World, not free | X-Ray levels |
| Valve's Source SDK headers | Source SDK licence, not free | Source maps and models |
| ericw-tools | GPL-2.0-or-later | the technique of rebuilding brushes; the order of plane points |
| Unreal Engine 3 source | Epic Games, proprietary | `.t3d` and cooked packages |

For some early parts the origin was not recorded, and the page says so where it is known to be missing.

## Academic background

mapconv works on BSP trees and on solids described by planes. These works set out the theory. The
code was written from general knowledge of these methods, not from the texts, which were
looked up afterwards.

- H. Fuchs, Z. M. Kedem, B. F. Naylor. *On visible surface generation by a priori tree structures*. SIGGRAPH
  1980, pp. 124-133. <https://doi.org/10.1145/800250.807481>. The BSP tree itself.
- W. C. Thibault, B. F. Naylor. *Set operations on polyhedra using binary space partitioning trees*. SIGGRAPH
  1987, pp. 153-162. <https://doi.org/10.1145/37401.37421>. Solids as BSP trees: the basis of dividing a concave
  brush (`convert/concave.odin`) and of rebuilding solids from a compiled map.
- B. Naylor, J. Amanatides, W. Thibault. *Merging BSP trees yields polyhedral set operations*. SIGGRAPH 1990, pp.
  115-124. <https://doi.org/10.1145/97879.97892>.
- J. W. Murray. *Conversion of Thin Surface Solids to BSP Solid Sets*. Master's thesis, University of Nevada,
  Reno, 2008. <https://www.cse.unr.edu/~fredh/papers/thesis/040-murray/thesis.pdf>. Turning a surface into convex
  solids for a game engine.

## Further reading on formats

Community documents, not academic and not official.

- K. Proudfoot. *Unofficial Quake 3 Map Specs*, 2000. <http://www.mralligator.com/q3/>
- Valve Developer Community: [BSP (Source)](https://developer.valvesoftware.com/wiki/BSP_(Source)),
  [BSP (GoldSrc)](https://developer.valvesoftware.com/wiki/BSP_(GoldSrc)),
  [MAP (file format)](https://developer.valvesoftware.com/wiki/MAP_(file_format)).
- IANA, [`model/vnd.valve.source.compiled-map`](https://www.iana.org/assignments/media-types/model/vnd.valve.source.compiled-map).
- idTech4 ModWiki, [MAP (file format)](https://modwiki.dhewm3.org/MAP_(file_format)).
- COD Engine Research, Collision Map Asset for
  [Call of Duty 4](https://codresearch.dev/index.php/Collision_Map_Asset_(CoD4)) and
  [Black Ops](https://codresearch.dev/index.php/Collision_Map_Asset_(BO1)). mapconv does not read Black Ops yet.
- *Anomaly Modding Book*, [file formats](https://anomaly-modding-book.netlify.app/docs/references/file-formats). About a
  later S.T.A.L.K.E.R. engine than the one mapconv reads.

The web pages were opened on 2026-12-28.
