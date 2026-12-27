"""Collision test in CSSO with no window focus: drop physics blocks onto props.

    python -I tools/drop_probe.py --csso <csso root> [--keep]

Builds csso/maps/mapconv_drop.vmf from csso/maps/mapconv_probe.vmf (a room with
models/mapconv/probe/box_studiomdl.mdl at x = -160 and box_mapconv.mdl at x = 160, the
same box from both compilers, lid at z = 39.4). The map does the test by itself, so no
key press and no window in front is needed:

  * a cinderblock (prop_physics) hangs 20 units above each box, above a world brush of
    the same size at the origin (the control that a lid can hold a block at all), and
    above the bare floor at y = 200 (the control that a released block falls);
  * the blocks spawn with motion disabled and are released 8 s into the map. Released at
    spawn, they fall during the server's activation frames, before static props have
    collision, and go through every box, studiomdl's included (measured 2026-11-23);
  * a trigger inside each box, under the lid, echoes `mapconv_drop_fell_<name>` when a
    block reaches it; the map quits itself at 25 s.

A box holds its block when its `fell` line is missing and `fell_floor` is present.
Exit status 0 when both boxes and the brush hold, 1 otherwise, 2 when the test itself
failed (no release line, the floor control did not fall).
"""

import argparse
import os
import subprocess
import time
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
TARGETS = (("studiomdl", -160, 0), ("mapconv", 160, 0), ("brush", 0, 0), ("floor", 0, 200))
RELEASE = 8
QUIT = 25


class Vmf:
    def __init__(self):
        self.next_id = 100000

    def id(self):
        self.next_id += 1
        return self.next_id

    def brush(self, lo, hi, material="TOOLS/TOOLSTRIGGER"):
        (x0, y0, z0), (x1, y1, z1) = lo, hi
        planes = [((x0, y1, z1), (x1, y1, z1), (x1, y0, z1)), ((x0, y0, z0), (x1, y0, z0), (x1, y1, z0)),
                  ((x0, y1, z1), (x0, y0, z1), (x0, y0, z0)), ((x1, y1, z0), (x1, y0, z0), (x1, y0, z1)),
                  ((x1, y1, z1), (x0, y1, z1), (x0, y1, z0)), ((x1, y0, z0), (x0, y0, z0), (x0, y0, z1))]
        out = ['\tsolid\n\t{\n\t\t"id" "%d"\n' % self.id()]
        for plane in planes:
            points = " ".join("(%g %g %g)" % p for p in plane)
            out.append('\t\tside\n\t\t{\n\t\t\t"id" "%d"\n\t\t\t"plane" "%s"\n\t\t\t"material" "%s"\n'
                       '\t\t\t"uaxis" "[1 0 0 0] 0.25"\n\t\t\t"vaxis" "[0 -1 0 0] 0.25"\n\t\t\t"rotation" "0"\n'
                       '\t\t\t"lightmapscale" "16"\n\t\t\t"smoothing_groups" "0"\n\t\t}\n' % (self.id(), points, material))
        out.append('\t}\n')
        return "".join(out)

    def entity(self, keys, solid="", outputs=()):
        text = 'entity\n{\n\t"id" "%d"\n' % self.id() + "".join('\t"%s" "%s"\n' % kv for kv in keys.items())
        if outputs:
            text += "\tconnections\n\t{\n" + "".join('\t\t"%s" "%s"\n' % o for o in outputs) + "\t}\n"
        return text + solid + "}\n"


def echo(message, delay=0):
    return "probe_cmd,Command,echo %s,%g,-1" % (message, delay)


def build_vmf(probe_text):
    vmf = Vmf()
    entities = [vmf.entity({"classname": "point_servercommand", "targetname": "probe_cmd", "origin": "0 0 200"})]
    for name, x, y in TARGETS:
        # spawnflags 8: motion disabled until the release; health 0: it never breaks.
        entities.append(vmf.entity({"classname": "prop_physics", "origin": "%d %d 60" % (x, y),
                                    "model": "models/props_junk/cinderblock01a.mdl",
                                    "spawnflags": "8", "health": "0", "targetname": "block_" + name}))
        # spawnflags 8: the trigger sees physics objects (not players).
        entities.append(vmf.entity({"classname": "trigger_multiple", "spawnflags": "8", "wait": "1"},
                                   vmf.brush((x - 14, y - 14, 2), (x + 14, y + 14, 30)),
                                   [("OnStartTouch", echo("mapconv_drop_fell_" + name))]))
    entities.append(vmf.entity({"classname": "logic_auto", "origin": "0 0 220", "spawnflags": "1"}, "", [
        ("OnMapSpawn", echo("mapconv_drop_start")),
        ("OnMapSpawn", echo("mapconv_drop_release", RELEASE)),
        ("OnMapSpawn", "block_*,EnableMotion,,%g,-1" % RELEASE),
        ("OnMapSpawn", "block_*,Wake,,%g,-1" % (RELEASE + 0.1)),
        ("OnMapSpawn", echo("mapconv_drop_end", QUIT - 5)),
        ("OnMapSpawn", "probe_cmd,Command,quit,%g,-1" % QUIT),
    ]))
    # The control box goes into the world entity, before its closing brace.
    world = probe_text.index("world\n{")
    end = probe_text.index("\n}\n", world)
    control = vmf.brush((-20, -20, 0), (20, 20, 39.4), "DEV/DEV_MEASUREGENERIC01")
    return probe_text[:end + 1] + control + probe_text[end + 1:] + "".join(entities)


def verdict(log_text):
    """(status, per-target result) from the console log of one run."""
    lines = [line.strip() for line in log_text.splitlines()]
    after = lines[lines.index("mapconv_drop_release") + 1:] if "mapconv_drop_release" in lines else None
    if after is None:
        return 2, {"error": "the blocks were never released"}
    fell = {name for name, _, _ in TARGETS if "mapconv_drop_fell_" + name in after}
    if "floor" not in fell:
        return 2, {"error": "the floor control did not fall"}
    result = {name: ("fell through" if name in fell else "held") for name, _, _ in TARGETS if name != "floor"}
    return (0 if all(r == "held" for r in result.values()) else 1), result


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--csso", required=True, help="CSSO root (the folder with csso_win64.exe)")
    parser.add_argument("--keep", action="store_true", help="keep the compiled mapconv_drop map")
    args = parser.parse_args()
    maps = os.path.join(args.csso, "csso", "maps")
    with open(os.path.join(maps, "mapconv_probe.vmf"), encoding="ascii") as handle:
        probe = handle.read()
    with open(os.path.join(maps, "mapconv_drop.vmf"), "w", encoding="ascii", newline="\n") as handle:
        handle.write(build_vmf(probe))
    tools = os.path.join(args.csso, "bin", "x64")
    # -game must be relative: the x64 tools fail on an absolute path with spaces.
    for exe, target in (("vbsp.exe", "mapconv_drop.vmf"), ("vvis.exe", "mapconv_drop.bsp"),
                        ("vrad.exe", "mapconv_drop.bsp")):
        command = [os.path.join(tools, exe)] + (["-fast"] if exe != "vbsp.exe" else []) + ["-game", "..", target]
        if subprocess.run(command, cwd=maps, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode:
            print("%s failed" % exe)
            return 2
    log = os.path.join(args.csso, "csso", "console.log")
    if os.path.exists(log):
        os.remove(log)
    # --play: no spectate keys (they need focus); --no-kill: the map quits by itself.
    subprocess.run([sys.executable, "-I", os.path.join(HERE, "game_smoke.py"), "--game", "csso",
                    "--map", "mapconv_drop", "--play", "--no-kill", "--seconds", "120", "--settle", "2",
                    "--root", args.csso], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                   timeout=QUIT + 180)
    for _ in range(60):
        tasks = subprocess.run(["tasklist", "/FI", "IMAGENAME eq csso_win64.exe"], capture_output=True, text=True)
        if "csso_win64.exe" not in tasks.stdout:
            break
        time.sleep(2)
    with open(log, encoding="utf-8", errors="replace") as handle:
        status, result = verdict(handle.read())
    for name, what in result.items():
        print("%s: %s" % (name, what))
    if not args.keep:
        for ext in (".vmf", ".bsp", ".prt", ".log"):
            path = os.path.join(maps, "mapconv_drop" + ext)
            if os.path.exists(path):
                os.remove(path)
    return status


if __name__ == "__main__":
    sys.exit(main())
