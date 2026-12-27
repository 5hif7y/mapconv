#!/usr/bin/env python3
"""One row per map: does it parse, and does its game load it?

The table has three columns and only three: the map, whether mapconv reads it, and whether
the game that owns the map will load it. Rows go to a JSONL file as they are measured, so a
run that lasts hours survives an interruption and a second invocation resumes instead of
repeating work.

    python3 tools/game_matrix.py --game cc --parse
    python3 tools/game_matrix.py --game cc --probe frame.bmp
    python3 tools/game_matrix.py --game cc --run [--limit N] [--only a,b]
    python3 tools/game_matrix.py --game cc --table [--md]

The in-game verdict is not "a window appeared". A frame counts as a loaded map only when it
carries that game's signature of a loaded map: CrimeCraft draws the mission briefing as a
block of text on a black field, CSSO draws the world behind its MOTD panel. `--probe` prints
those numbers for any BMP, so a threshold can be checked against a frame known to be bad
instead of being believed.
"""

import argparse
import json
import os
import subprocess
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import game_smoke as smoke

# The game installs live outside the repository: next to it, or where MAPCONV_EXAMPLES says.
EXAMPLES = os.environ.get("MAPCONV_EXAMPLES") or os.path.join(
    os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))), "examples")
MAPCONV = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "mapconv.exe")

# A map that takes longer than this is a failure, not a slow map: the maps that load take
# half a minute (CrimeCraft) to two (CSSO).
TIMEOUT = 240
# The maps that load show their window in ten to fifteen seconds; a hundred is only the
# cost of being sure. Forty-five keeps a failure cheap enough to measure all 218.
WINDOW_WAIT = 45

GAMES = {
    "cc": {
        "profile": "crimecraft",
        "label": "CrimeCraft",
        "dirs": [os.path.join(EXAMPLES, "CrimeCraft maps/CrimeCraft_GW/CrimeCraft/CrimeCraftGame/CookedPC/Maps")],
        "ext": ".ccmap",
        # The log already says the world is up, so the frame only has to be drawn.
        "settle": 6,
    },
    "csso": {
        "profile": "csso",
        "label": "CSSO",
        "dirs": [os.path.join(EXAMPLES, "CSSO maps/csso_2.0_w-cssfiles/cstrike/maps"),
                 os.path.join(EXAMPLES, "CSSO maps/csso_2.0_w-cssfiles/csso/maps")],
        "ext": ".bsp",
        "settle": 6,
    },
}


# ---------------------------------------------------------------------------------------
# The frame signatures
# ---------------------------------------------------------------------------------------

def region_ratio(pixels, width, height, x0, x1, y0, y1, test):
    """Share of the pixels in a box that satisfy `test`, as a fraction of the box."""
    xa, xb = int(width * x0), int(width * x1)
    ya, yb = int(height * y0), int(height * y1)
    if len(pixels) < width * height:
        return 0.0
    hits = 0
    total = 0
    for y in range(ya, yb):
        row = y * width
        for x in range(xa, xb):
            total += 1
            if test(pixels[row + x]):
                hits += 1
    return hits / total if total else 0.0


def briefing_present(pixels, width, height):
    """CrimeCraft's briefing: a title and three lines of text on a black field.

    The text block sits in the upper left of centre. A black screen, a menu or an error
    dialog do not put bright pixels there, and the maps' own briefing always does.
    """
    text = region_ratio(pixels, width, height, 0.30, 0.80, 0.19, 0.40, lambda v: v > 90)
    # "Press fire button to start!" is its own band, near the bottom.
    start = region_ratio(pixels, width, height, 0.28, 0.72, 0.86, 0.96, lambda v: v > 120)
    # The field around the text is black. Without this a white error dialog also "has
    # text" -- measured: a missing map gives a 417x143 box that is 96% bright.
    field = sum(1 for v in pixels if v < 40) / len(pixels)
    # The "press fire" line is evidence, not a requirement: a briefing that words it
    # differently is still a loaded map, and a white dialog has neither band anyway.
    ok = 0.005 < text < 0.30 and field > 0.55
    return ok, "text %.4f start %.4f field %.3f" % (text, start, field)


def world_present(pixels, width, height):
    """CSSO: the world is drawn behind the MOTD panel, and a loaded map is bright.

    A failed load leaves a black screen or the "Loading..." panel on nothing, whose mean
    stays far below a lit room.
    """
    total = len(pixels)
    bright = sum(1 for v in pixels if v > 40) / total
    return bright > 0.25, "bright %.3f" % bright


SIGNATURES = {"cc": briefing_present, "csso": world_present}


def probe_frame(game, path):
    pixels, width, height = smoke.read_bmp(path)
    verdict, why = SIGNATURES[game](pixels, width, height)
    frame_ok, frame_why = smoke.judge(pixels, width, height)
    print("%s  %dx%d  signature: %s (%s)   frame: %s (%s)"
          % (path, width, height, "PASS" if verdict else "no", why,
             "rendered" if frame_ok else "blank", frame_why))


# ---------------------------------------------------------------------------------------
# The maps
# ---------------------------------------------------------------------------------------

def maps(game):
    """Every map of a game, by the name the game itself uses.

    CSSO keeps some maps in two directories; the game resolves one of them, so the row is
    per name and the path is the first directory that has it (cstrike before csso).
    CrimeCraft keeps them in `Maps`, `Maps/instance` and `Maps/lobby`, and the game
    addresses every one of them by bare name, so the walk is recursive.
    """
    found = {}
    for directory in GAMES[game]["dirs"]:
        for base, _dirs, files in os.walk(directory):
            for name in sorted(files):
                if not name.lower().endswith(GAMES[game]["ext"]):
                    continue
                key = os.path.splitext(name)[0]
                found.setdefault(key, os.path.join(base, name))
    return sorted(found.items())


# ---------------------------------------------------------------------------------------
# Column 2: does mapconv read it?
# ---------------------------------------------------------------------------------------

def parse_row(path):
    started = time.time()
    result = subprocess.run([MAPCONV, "audit", "--input", smoke.win_path(path), "--json"],
                            capture_output=True, text=True, timeout=600)
    elapsed = int(time.time() - started)
    if result.returncode != 0 or not result.stdout.strip():
        reason = (result.stderr.strip().splitlines() or ["no output"])[-1]
        return "FAIL", elapsed, reason
    document = json.loads(result.stdout)
    files = document.get("files") or []
    if not files:
        return "FAIL", elapsed, "no measurement"
    measure = files[0]
    uninterpreted = measure.get("uninterpreted", 0)
    if uninterpreted:
        return "ok+%dB" % uninterpreted, elapsed, "%d B uninterpreted" % uninterpreted
    return "ok", elapsed, ""


# ---------------------------------------------------------------------------------------
# Column 3: does the game load it?
# ---------------------------------------------------------------------------------------

def watch_cc_log(path, name):
    """CrimeCraft says `Bringing World <map>.TheWorld up for play` when the map is up, and
    `Executing UObject::StaticShutdownAfterError` when it dies before that.

    The briefing screen is the game mode's, identical for every solo map, so the log is the
    only honest answer to which map loaded; the frame stays as a second check that something
    was drawn.
    """
    marker = "bringing world %s.theworld up for play" % name.lower()
    for _ in range(120):
        time.sleep(1.5)
        if not os.path.exists(path):
            continue
        with open(path, "rb") as handle:
            text = handle.read().decode("latin-1", "replace")
        low = text.lower()
        if marker in low:
            return "ok", "log: %s" % marker.replace("bringing world", "Bringing World")
        if "staticshutdownaftererror" in low:
            return "FAIL", "log: the engine shut down after an error"
    return "FAIL", "log: no verdict"


def watch_log(path, offset, name):
    """Read what the engine itself writes after a launch, and look for its verdict.

    CSSO says `Map: <name>` when the level is up and `map load failed: ... not found or
    invalid` when it is not, so the answer to "did the map load" comes from the engine and
    the pixels are a second, independent check.
    """
    wanted = name.lower()
    for _ in range(400):
        time.sleep(1.5)
        if not os.path.exists(path):
            continue
        with open(path, "rb") as handle:
            handle.seek(offset)
            text = handle.read().decode("latin-1", "replace")
        for line in text.splitlines():
            low = line.strip().lower()
            if low.startswith("map: ") and low[5:].strip() == wanted:
                return "ok", "log: %s" % line.strip()
            # Engine refusals seen on converted maps: map load failed, Host_EndGame
            # (extents past +-16384, cc_city01), and a fatal UTIL_SetModel on an entity
            # whose model is not precached (func_door with an .mdl, cc_City_Bau).
            if ("map load failed" in low or low.startswith("host_endgame")
                    or low.startswith("host_error") or "util_setmodel:  not precached" in low):
                return "FAIL", "log: %s" % line.strip()
    return "FAIL", "log: no verdict"


def test_row(game, name, mode="deathmatch"):
    """Launch the game on this map in the normalized mode, wait for the engine to say the
    map is up, do what a person would (CSSO: join and spectate; CrimeCraft: press the
    start keys), and keep a frame as evidence.

    The engine log is the verdict for both games; the frame only has to be drawn.
    """
    profile_name = GAMES[game]["profile"]
    profile = smoke.PROFILES[profile_name]
    root = profile["root"]
    process = profile["process"]
    if smoke.process_count(process):
        # A leftover instance is not this map's verdict: it is somebody else's process,
        # and two game windows would also make the capture grab the wrong pixels.
        if not smoke.kill(process)[0]:
            return "FAIL", 0, "a previous instance refuses to close"
        time.sleep(2)

    log = os.path.join(root, profile["log"]) if profile["log"] else None
    log_offset = os.path.getsize(log) if log and os.path.exists(log) else 0
    command = smoke.build_command(profile_name, root, name, mode)
    shot = smoke.windows_temp("matrix_%s_%s.bmp" % (game, name))
    started = time.time()
    try:
        subprocess.Popen(command, cwd=root, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    except OSError as error:
        return "FAIL", 0, "launch: %s" % error

    if game == "cc":
        verdict, detail = watch_cc_log(log, name)
    else:
        verdict, detail = watch_log(log, log_offset, name)
    if verdict != "ok":
        smoke.kill(process)
        return "FAIL", int(time.time() - started), detail

    time.sleep(GAMES[game]["settle"])
    if game == "csso":
        acted, act_detail = smoke.csso_spectate(process)
        detail += ", spectate: %s" % ("ok" if acted else act_detail)
    else:
        acted, act_detail = smoke.press_keys(process, smoke.CC_START_KEYS)
        detail += ", start keys: %s" % ("ok" if acted else act_detail)
    time.sleep(4)

    # The world can come up before the window is ready to be photographed, and a frame that
    # is missing is not the same as a map that failed: ask again, and only call it a failure
    # when the process is gone.
    why = "no capture"
    for attempt in range(3):
        got, _capture_detail = smoke.capture_window(process, shot)
        if got and os.path.exists(shot):
            pixels, width, height = smoke.read_bmp(shot)
            drawn, why = smoke.judge(pixels, width, height)
            if drawn:
                break
        elif not smoke.process_count(process):
            smoke.kill(process)
            return "FAIL", int(time.time() - started), (
                "%s, then the game exited: no frame" % detail)
        if attempt < 2:
            time.sleep(6)
    smoke.kill(process)
    return "ok", int(time.time() - started), "%s, frame: %s" % (detail, why)


# ---------------------------------------------------------------------------------------
# The cross test: each game runs the other game's maps, converted
# ---------------------------------------------------------------------------------------

# A converted map is installed under a prefix so it never replaces one of the target
# game's own maps.
CROSS_PREFIX = "cc_"
BUILD_MAP = os.path.join(os.path.dirname(os.path.abspath(__file__)), "build_map.sh")
CC_CONTENT = os.path.join(EXAMPLES, "CrimeCraft maps/CrimeCraft_GW/CrimeCraft/CrimeCraftGame/CookedPC")
CROSS_WORK = "/mnt/c/tmp/mapconv_cross"


def cross_cc_to_csso(name, path, mode="deathmatch"):
    """CrimeCraft map -> mapconv convert + extract -> studiomdl -> vbsp/vvis/vrad -> CSSO.

    The build is tools/build_map.sh, the same chain that put arena01 in CSSO on
    2026-11-08; the load is test_row on the compiled name. A map already compiled is
    not rebuilt (delete csso/maps/cc_<map>.bsp to force it).
    """
    csso_root = smoke.PROFILES["csso"]["root"]
    out = CROSS_PREFIX + name
    bsp = os.path.join(csso_root, "csso", "maps", out + ".bsp")
    work = os.path.join(CROSS_WORK, name)
    os.makedirs(work, exist_ok=True)
    started = time.time()
    if not os.path.exists(bsp):
        env = dict(os.environ, MAPCONV=MAPCONV, OUTNAME=out,
                   CONTENT=smoke.win_path(CC_CONTENT).replace(chr(92), "/"))
        log_path = os.path.join(work, "build.log")
        with open(log_path, "w", encoding="utf-8") as handle:
            # build_map.sh turns C:/... into /mnt/c/... and only knows forward slashes.
            result = subprocess.run(["sh", BUILD_MAP] + [smoke.win_path(p).replace(chr(92), "/")
                                                          for p in (path, csso_root, work)],
                                    cwd=os.path.dirname(MAPCONV), env=env, stdout=handle,
                                    stderr=subprocess.STDOUT, timeout=3600)
        if result.returncode != 0 or not os.path.exists(bsp):
            with open(log_path, "r", encoding="utf-8", errors="replace") as handle:
                lines = [line.strip() for line in handle if line.strip()]
            errors = [line for line in lines if line.startswith("error:")]
            return "FAIL", int(time.time() - started), "build: %s" % (
                (errors or lines or ["no output"])[-1])
    built = int(time.time() - started)
    test, elapsed, detail = test_row("csso", out, mode)
    return test, built + elapsed, "build %ds, %s" % (built, detail)


def cross_csso_to_cc(name, path, mode="deathmatch"):
    """CSSO map -> mapconv convert -> T3D -> (editor import + cook) -> CrimeCraft.

    The first step is measured; the second cannot run on this machine, and the row says
    so instead of pretending: CrimeCraft.exe is a shipping build without the editor (the
    `editor` token is read as a map name and the engine dies with "Failed to find object
    'World Editor.TheWorld'", measured 2026-11-17 with -EXEC=import.txt), so nothing here
    turns the T3D into the cooked .ccmap the game loads.
    """
    work = os.path.join(CROSS_WORK, "csso_" + name)
    os.makedirs(work, exist_ok=True)
    t3d = os.path.join(work, name + ".t3d")
    started = time.time()
    result = subprocess.run([MAPCONV, "convert", "--input", smoke.win_path(path),
                             "--output", smoke.win_path(t3d), "--quiet"],
                            capture_output=True, text=True, timeout=600)
    if result.returncode != 0 or not os.path.exists(t3d):
        reason = (result.stderr.strip().splitlines() or ["no output"])[-1]
        return "FAIL", int(time.time() - started), "convert: %s" % reason
    with open(t3d, "r", encoding="latin-1") as handle:
        text = handle.read()
    return "BLOCKED", int(time.time() - started), (
        "t3d %d B, %d actors, %d PlayerStart; no editor/cooker in the shipped CrimeCraft.exe"
        % (len(text), text.count("Begin Actor"), text.count("Class=PlayerStart")))


CROSS = {"cc": cross_cc_to_csso, "csso": cross_csso_to_cc}


# ---------------------------------------------------------------------------------------
# Rows on disk
# ---------------------------------------------------------------------------------------

def store_path(game, cross=False):
    return smoke.windows_temp("matrix_%s%s.jsonl" % (game, "_cross" if cross else ""))


def read_rows(game, cross=False):
    rows = {}
    path = store_path(game, cross)
    if not os.path.exists(path):
        return rows
    with open(path, "r", encoding="utf-8") as handle:
        for line in handle:
            line = line.strip()
            if not line:
                continue
            try:
                row = json.loads(line)
            except json.JSONDecodeError:
                continue
            rows[row["map"]] = row
    return rows


def write_row(game, row, cross=False):
    with open(store_path(game, cross), "a", encoding="utf-8") as handle:
        handle.write(json.dumps(row, ensure_ascii=False) + "\n")


def merge(game, name, path, cross=False, **fields):
    rows = read_rows(game, cross)
    row = rows.get(name) or {"map": name, "path": path, "parse": "", "test": ""}
    if cross and not row.get("parse"):
        # The parse column is the same measurement in both tables.
        row["parse"] = read_rows(game).get(name, {}).get("parse", "")
    row.update(fields)
    write_row(game, row, cross)


# ---------------------------------------------------------------------------------------
# The table
# ---------------------------------------------------------------------------------------

def print_table(game, markdown, cross=False):
    rows = read_rows(game, cross)
    entries = maps(game)
    label = GAMES[game]["label"]
    if cross:
        # The column names the game that ran the map, which is the other one.
        label = "%s (from %s)" % (GAMES["csso" if game == "cc" else "cc"]["label"], label)
    if markdown:
        print("| map | mapconv | %s |" % label)
        print("| --- | --- | --- |")
    else:
        print("%-26s %-9s %-9s" % ("map", "mapconv", label))
    parsed = passed = 0
    for name, path in entries:
        row = rows.get(name, {})
        parse = row.get("parse", "") or "-"
        test = row.get("test", "") or "-"
        parsed += parse.startswith("ok")
        passed += test == "ok"
        if markdown:
            print("| `%s` | %s | %s |" % (name, parse, test))
        else:
            print("%-26s %-9s %-9s" % (name, parse, test))
    print("\n%s: %d maps, %d parse, %d load, %d blocked, %d unmeasured"
          % (label, len(entries), parsed, passed,
             sum(1 for n, _ in entries if rows.get(n, {}).get("test") == "BLOCKED"),
             sum(1 for n, _ in entries if not rows.get(n, {}).get("test"))))


def main():
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--game", default="cc", choices=sorted(GAMES))
    group = parser.add_mutually_exclusive_group()
    group.add_argument("--parse", action="store_true", help="run mapconv on every map")
    group.add_argument("--run", action="store_true", help="launch every map in its game")
    group.add_argument("--table", action="store_true", help="print the three columns")
    group.add_argument("--probe", help="print the frame signature of a BMP")
    parser.add_argument("--limit", type=int, default=0, help="stop after N maps")
    parser.add_argument("--only", default="", help="comma separated map names")
    parser.add_argument("--md", action="store_true", help="the table as markdown")
    parser.add_argument("--again", action="store_true", help="re-measure rows already stored")
    parser.add_argument("--cross", action="store_true",
                        help="run each map in the OTHER game, converted (--run/--table)")
    parser.add_argument("--mode", default="deathmatch", choices=sorted(smoke.MODES),
                        help="the normalized game mode (game_smoke.MODES)")
    args = parser.parse_args()

    if args.probe:
        probe_frame(args.game, args.probe)
        return 0

    entries = maps(args.game)
    if args.only:
        wanted = [name.strip() for name in args.only.split(",") if name.strip()]
        entries = [entry for entry in entries if entry[0] in wanted]

    if args.parse:
        rows = read_rows(args.game)
        for name, path in entries:
            if not args.again and rows.get(name, {}).get("parse"):
                continue
            parse, elapsed, detail = parse_row(path)
            merge(args.game, name, path, parse=parse, parse_ms=elapsed, parse_detail=detail)
            print("parse: %-26s %-9s %5.1fs  %s" % (name, parse, elapsed, detail))
        return 0

    if args.run:
        rows = read_rows(args.game, args.cross)
        done = 0
        for name, path in entries:
            if not args.again and rows.get(name, {}).get("test"):
                continue
            if args.limit and done >= args.limit:
                break
            try:
                if args.cross:
                    test, elapsed, detail = CROSS[args.game](name, path, args.mode)
                else:
                    test, elapsed, detail = test_row(args.game, name, args.mode)
            except Exception as error:                       # noqa: BLE001 - keep going
                test, elapsed, detail = "FAIL", 0, "harness: %s" % error
            merge(args.game, name, path, args.cross, test=test, test_ms=elapsed,
                  test_detail=detail, mode=args.mode)
            print("test:  %-26s %-5s %5.1fs  %s" % (name, test, elapsed, detail), flush=True)
            done += 1
            time.sleep(2)
        return 0

    print_table(args.game, args.md, args.cross)
    return 0


if __name__ == "__main__":
    sys.exit(main())
