# Contributing

## Every family converts to every other

mapconv is bidirectional between all the map families it supports, not a set of converters to
one engine. For every supported family:

- mapconv **reads** its maps and **writes** its maps;
- it converts **from** and **to** every other family, always through the IR
  ([docs/ir.md](docs/ir.md)), never with code for one pair.

[docs/CONVERSION_MATRIX.md](docs/CONVERSION_MATRIX.md) says how far each pair is. A commit that
changes what a cell means changes the cell too.

**A format is done, and its game data can be released, when its row and its column of the matrix
have been tested with real maps.** Where a target engine cannot hold a map, the limit is recorded
in an issue with the exact map names, the exact error and the numbers. Adding a family means adding
both its row and its column.

"Tested" means one of these, and the matrix says which:

1. The target engine's own compiler builds the result.
2. The result is read back and compared by numbers: solids, planes, textures, entities.

The second shows that the file says what was meant, not that the engine accepts it. A family
whose engine has a compiler needs the first.

## A format is also

- **Its specification**, `docs/<FORMAT>_SPEC.md`, added together with the reader or the writer. It has to be
  enough to write a reader with no other source: what the format is and which games and versions use
  it, the layout of the file, tables of fields (place, type, name, meaning), the order to walk it, axes,
  scale and units, odd cases found in real files, what goes to the IR and what is lost, how it was checked
  and with which numbers, and what is not known. A fact nobody checked is marked as such.
  It ends with "References and provenance", which keeps apart the sources used, what was measured here and
  further reading.
- **Every real map read**, or the exact list of those that are not, with the reason.
- **An `audit`** that attributes every byte of the file to a structure, or counts the ones it cannot.
- **Tests** on small synthetic maps written for this repository, broken ones included.
- **An entity table**, and axes and scale that were measured rather than assumed.
- **A diagnostic for every loss.** Nothing disappears silently.

## Sources and data

- mapconv is MIT. Do not copy or translate code, tables or text from engines, tools or documents
  under another licence. Take the facts of a format, say them in your own words, check them
  against real files, and **name the source**, whatever its licence, in
  [docs/REFERENCES.md](docs/REFERENCES.md). Leaked code is not a source.
- No game data here, not even as a fixture: no maps, textures or models.
- No personal paths, names or addresses in files or commit messages.

## Before a commit

`make test` passes, and the documents say what the code does now.
