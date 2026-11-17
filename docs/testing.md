# Testing

Tests are Odin `@(test)` procedures inside each package (`*_test.odin`). They run
from the module root, because fixture paths are module-relative.

```sh
make test            # every package with tests, one line each
make test-verbose    # full `odin test` output per package
odin test convert    # a single package
odin test convert -define:ODIN_TEST_NAMES=convert.test_vmf_to_t3d
```

`ir`, `diag` and `profile` currently have no tests of their own; their behaviour
is covered through the adapter and conversion tests. `odin test` on a package
without tests fails to link (`__$all_tests_array`), which is why `make test` skips
those packages.

The test runner reports allocations as leaks. `mapconv` is a short-lived CLI and
the IR intentionally does not free itself; leak warnings are informational, not
failures.

## What is covered

| Area | Tests |
| --- | --- |
| Plane and winding math | `geom/geom_test.odin` — plane from map points, plane/point round trip, degenerate input, cube face clipping, winding orientation, half-space clipping, matrix inverse, numeric formatting |
| Coordinate systems | `xform/xform_test.odin` — inch/centimetre scale, Y mirror, round-trip identity, outward normals under mirroring, winding orientation, texture-projection invariance |
| Rotation | `xform/xform_test.odin` — known Source/Unreal rotator values, degree/unit round trip, and a check that both engines' rotation matrices agree after the Y mirror |
| VMF | `vmf/vmf_test.odin` — tokenizer escapes/comments, plane parsing, texture axes, fixture import (6 faces, materials, entities), unknown-key namespacing, export/import round trip, malformed input, subtractive-CSG warning |
| T3D | `t3d/t3d_test.odin` — tokenizer quoting, vector/rotation parsing, nesting, fixture import (6 polygons, flags, rotation), export/import round trip, malformed blocks, missing map, polygon-list fragment |
| BSP | `bsp/bsp_test.odin` — a synthetic Source BSP 20 with an entity brush: lump parsing, texture names, brush sides, leaf/brush ownership, model 1, and rejection of a file without the VBSP signature |
| UE3 packages | `ue3/ue3_test.odin` — a synthetic 576/5 package assembled byte by byte: summary fields and offsets, name entries with 64-bit flags, UTF-16 name entries, import/export records, `FPackageIndex` resolution, `FName` number suffix, table-bound checks, and rejection of a bad tag or a truncated file |
| UE3 object payloads | `ue3/object_test.odin` — object prelude with a `BoolProperty` tag and the `"None"` terminator, a `UPolys` with one quad polygon, bounds-limited reads, the size-mismatch and truncation diagnostics, and an end-to-end import of a synthetic cube (six world-space quads, local `Base`) into one IR brush with six faces |
| UE3 models | `ue3/model_test.odin` — a synthetic `UModel` with one quad node, one surface and four verts: bulk headers, the `TTransArray` owner before the surface count, polygon resolution through `Verts`/`Points`, the size-mismatch warning and a rejected bulk element size |
| UE3 levels | `ue3/level_test.odin` — a synthetic `ULevel`: the `Actors` owner and references, URL strings/port/validity, model and component references, and actor class resolution |
| UE3 actors | `ue3/actor_test.odin` — a synthetic `RF_HasStack` actor: the state-frame prelude, `NetIndex` and tagged `Location`/`Rotation`/`DrawScale` read back as an actor transform, the component template-owner prefix, and a light with `Brightness`/`LightColor` |
| UE3 textures | `ue3/texture_test.odin` — a synthetic `Texture2D` with one inline DXT1 4x4 mip: properties, bulk records, DDS header and payload; a streamed mip is reported and produces no DDS |
| Conversion | `convert/convert_test.odin` — format detection, VMF→T3D (units, mapping, transform note), T3D→VMF (brush actors collapse into the world), geometry round trip, subtractive CSG warning, unmapped class/property reporting, light colour and brightness in both directions, rotation in both directions, `targetname`↔`Tag`, unsupported target, validation |

## Fixtures

| Fixture | Contents | Provenance |
| --- | --- | --- |
| `tests/fixtures/source/cube.vmf` | 128-unit cube, `light`, `info_player_start`, one material, `skyname`, `visgroups`, `viewsettings` | authored for this repository from `docs/formats/vmf.md` |
| `tests/fixtures/unreal/cube.t3d` | brush actor with six polygons (±128 units), `PointLight`, one material, `Flags=1` | authored for this repository from the UE3 exporter grammar in `docs/formats/t3d.md` |
| `examples/CSSO maps/**/*.bsp` | 76 real CS:S maps | used manually for BSP smoke tests (`mapconv inspect`/`convert`); not part of the test suite and not redistributed with the repository |
| `examples/CrimeCraft maps/**/*.ccmap` | 218 real UE3 cooked packages | used manually for package smoke tests (`mapconv inspect`/`validate`); all 218 were checked while documenting the layout in `docs/formats/ue3-package.md`; not part of the test suite |

Both are redistributable with the project. Larger, game-specific fixtures should
be added with provenance and redistribution permission recorded here.

## Not covered yet

- byte-for-byte round trips (serializers normalise order, ids and formatting by
  design; tests compare semantics instead),
- real engine-produced maps (only hand-authored fixtures),
- UE3 object payloads, properties and compressed chunks (tables only),
- CSG evaluation and convex decomposition,
- resource/asset resolution,
- CLI end-to-end tests (the CLI is exercised manually; see the examples in
  `README.md`).

## In-engine validation (not yet satisfactory)

Automated runs under WSL start the game and capture the desktop with PowerShell,
but the results so far are **not conclusive**:

- some captures show the loading screen only (large maps take minutes);
- one run reached the map (HUD, warmup) but the window later disappeared before
  the next capture;
- textures/geometry changes could not be judged from those frames, so in-engine
  verification is considered **pending**, not passing.

### What the next harness must do

1. Enter **spectator/noclip** so the camera can be placed deterministically:
   ```
   csso_win64.exe -game csso -novid -windowed -w 1280 -h 720 \
     +sv_cheats 1 +map arena01 +noclip
   ```
   then in the console (or via `+` commands):
   ```
   cl_showpos 1          // prints "pos x y z; ang ..." every frame
   spec_mode 1           // free look once dead/spectating
   setpos -1200 800 320  // chosen viewpoint
   ```
2. Add `-condebug` so `csso/console.log` records the `cl_showpos` lines; parse the
   last `pos` line to know exactly where the camera ended up.
3. Take the screenshot only after the log shows the map's `Level` loaded (search
   for the map name and the absence of `Loading` lines), not on a fixed sleep.
4. Store the chosen `(pos, ang)` pairs per map in a small JSON fixture so a run is
   reproducible and diffs between runs are meaningful.

Until that harness exists, treat in-engine screenshots as exploratory evidence
only; the byte/asset audits in `AUDIT.md` are the authoritative measurements.

## Coverage as a test: the measurement gate

The unit tests fix what the readers *do*; they cannot see what the corpus *is*, because
the corpus is 32 GB and does not enter the repository. `mapconv audit` closes that gap by
turning coverage into a number a command can compare.

```bash
# Measure a tree and keep the document.
mapconv audit --corpus <corpus> --json --output baseline.json

# Fail if anything in it regressed since that measurement.
mapconv audit --corpus <corpus> --json --diff tests/baseline-corpus.json
```

`tests/baseline-corpus.json` is the measurement of the 629 files this toolkit reads
(218 `.ccmap`, 320 `.ccpk`, 9 `.u`, 82 `.bsp`): 17,071,078,138 bytes, 17,071,078,136 of
them attributed, **2 uninterpreted**, 1,165,142 objects, 3,853 lumps, 1,040,883 lightmap
blocks, 126 lighting lumps tiled, 169,493,560 luxels, 4,234 PhysX convex elements and
8,989 material shader maps. The run takes about a minute and a half.

What the diff refuses, and why each rule exists:

| Refused | Because |
| --- | --- |
| fewer interpreted bytes in a file | the reader stopped explaining bytes it used to explain |
| more uninterpreted bytes in a file | the residual grew, which is the only number that must never grow |
| a counter that fell | the same bytes can be consumed while walking fewer of the structures inside them (luxels, lightmap blocks, lumps, PhysX elements, shader maps) |
| a file measured before and absent now | a corpus that stopped being readable must not read as a smaller corpus |

A file whose size changed is **not** compared: that is a different measurement, not a
regression. Files are keyed by name *and* size, because the corpus holds two maps called
`de_nuke.bsp`. A document of an unknown schema is refused rather than compared, since
numbers whose meaning changed are not numbers that can be compared.

## Does the map actually run? The game smoke test

`tools/game_smoke.py` launches a game with a map, waits for the map to load, captures the
window and turns the frame into a verdict, so "the map works" stops being a person looking
at a window.

Each profile carries the command line the game itself ships, so the test runs the map the
way the game runs it:

| Game | Source of the command line | Command |
| --- | --- | --- |
| CrimeCraft | `CC-Offline-Server.bat` (the offline mission) | `Binaries\CrimeCraft.exe arena01_solo_all?game=CrimeCraft.CCSoloGameInfo?MinNetPlayers=1?GoalScore=25?WarmupTime=0?TimeLimit=30?PlayersMustBeReady=true?listen -updateinisauto -skipscriptoutdatedness -nostartupmovies -nosplash` |
| CrimeCraft | `CC-Offline-Server - testing.bat` (the hub, which shows the menu) | `EntryLevel?game=CrimeCraft.CCOfflineGameInfo?...` |
| CrimeCraft | `CC-Launch.bat` (online, needs the server) | `-OVERRIDEYAKAADDRESS -YAKAADDRESS=… -YAKAPORT=5555 -LANG=INT` |
| CrimeCraft | `CC-Editor.bat` | `Binaries\CrimeCraft.exe editor` |
| CSSO | its own launcher | `csso_win64.exe -game csso -novid -windowed -w 1280 -h 720 -condebug +sv_cheats 1 +map <map>` |

```bash
python3 tools/game_smoke.py --game crimecraft --list          # 218 maps
python3 tools/game_smoke.py --game crimecraft --map Arena01_Solo_all --shot cc.bmp --json cc.json
python3 tools/game_smoke.py --game csso --map cs_assault --shot csso.bmp
python3 tools/game_smoke.py --game csso --compile-vmf out.vmf --shot w.bmp   # vmf -> vbsp -> game
```

Measured on this machine: CrimeCraft's offline mission loads in about 30 s and CSSO's
`cs_assault` in about 2 minutes; both capture a rendered frame. Exit code 0 means loaded,
captured and judged; 1 means it failed at one of those; 2 means it was asked for something it
cannot do (a running instance, a map that does not exist, an exe that still asks for
elevation).

### Two things that had to be learned, not guessed

1. **CrimeCraft's manifest demanded administrator rights.** `Binaries\CrimeCraft.exe` and
   `ClientLauncher.exe` embed `<requestedExecutionLevel level="requireAdministrator">`, so
   every start waited in front of a UAC prompt and no harness could launch it unattended.
   `tools/unrequire_admin.py` rewrites the level to `asInvoker` in place, keeping the byte
   length (the manifest lives in a PE resource whose size is declared elsewhere), validates
   that the patched manifest still parses as XML, and keeps a `.require-admin.bak` next to
   the original. `--restore` puts it back:

   ```bash
   python3 tools/unrequire_admin.py --exe "<root>/Binaries/CrimeCraft.exe"   # patch once
   python3 tools/unrequire_admin.py --exe "<root>/Binaries/CrimeCraft.exe" --restore
   ```

   The first attempt padded the attribute with an XML comment, which is not legal inside a
   start tag: Windows answered "side-by-side configuration is incorrect". The whitespace
   padding that replaced it parses, and the game starts without a prompt.

2. **`tasklist` cannot be used as a liveness poll here.** With the game's protection driver
   loaded it can block for minutes; a two second poll loop turned a two minute wait into
   sixteen. The harness asks `Get-Process` once per check (a fraction of a second) and waits
   for the window inside a single PowerShell call.

What the smoke test does **not** prove: CrimeCraft's briefing waits for the fire button, and
a synthetic click does not start the round (the game ignores it), so the frame it judges is
the briefing — map loaded, HUD drawn — and not gameplay. Starting the round automatically
needs the game's own input path, which is still open.

## One row per map: `tools/game_matrix.py`

`game_smoke.py` answers for one map; `game_matrix.py` answers for every map of a game and
keeps the answer on disk, because the two corpora take hours and a run that dies at map 90
must not lose the first 89.

```bash
python3 tools/game_matrix.py --game cc   --parse     # mapconv audit, all 218 maps
python3 tools/game_matrix.py --game cc   --run       # launch each in CrimeCraft (resumable)
python3 tools/game_matrix.py --game csso --run
python3 tools/game_matrix.py --game cc   --table [--md]
python3 tools/game_matrix.py --game cc   --probe frame.bmp   # the signature numbers of a frame
```

Rows go to `matrix_<game>.jsonl` and a row is only written after its column is measured, so
`--run` skips what is already there unless `--again` says otherwise.

Measured on 2026-11-17 (§ `TABLA-MAPAS.md`): **CrimeCraft 218 maps, 218 read, 153 load;
CSSO 64 maps, 64 read, 64 load.**

### What the verdict is, and what it is not

The verdict is the **engine's own log line**, not a window and not a picture:

| Game | Loaded means | Failed means |
| --- | --- | --- |
| CrimeCraft | `Bringing World <map>.TheWorld up for play` | `Executing UObject::StaticShutdownAfterError`, or the process gone before a frame |
| CSSO | `Map: <map>` | `map load failed: ... not found or invalid` |

Three measurements forced that:

1. **CrimeCraft's briefing is the game *mode*'s, not the map's.** Every solo map shows the
   same "Stockpile" text, so a frame proves the game is running but says nothing about which
   map it loaded — identical numbers for maps that are nothing alike. The engine log, in
   `%USERPROFILE%\Documents\My Games\CrimeCraft\CrimeCraftGame\Logs\Launch.log`, names the
   world; the file is rotated to `Launch-backup-<timestamp>.log` at each start, which is also
   how the rows already measured were re-derived from the logs of runs that had finished.
2. **CSSO's MOTD panel draws the map's own preview image over the world**, and three maps
   (`cs_havana`, `ar_lunacy_go`, `cs_agency_go`) have dark previews: they were being called
   failures for being dark while the log said `Map: cs_havana` and the frame plainly showed a
   street. The frame is evidence now, not the verdict.
3. **A frame is not a window.** `CopyFromScreen` photographs the desktop, so anything in
   front of the game wins — a terminal covering the game produced a "game frame" full of shell
   output, which is why every CrimeCraft map looked like it failed. The capture asks the window
   for its own pixels with `PrintWindow(PW_RENDERFULLCONTENT)` now, with the screen grab kept
   as a fallback.

Also fixed while measuring: `read_bmp` was returning rows bottom-up (BMP's usual order, which
the judge did not care about but which put every named region of interest in the wrong place),
and the wait for a game window could outlive the subprocess timeout that wrapped it, so one
hung PowerShell call ended a whole corpus run instead of one map's row.
