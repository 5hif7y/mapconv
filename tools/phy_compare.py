#!/usr/bin/env python3
"""Compare the collision of two compiled Source models (.phy).

    python -I tools/phy_compare.py <reference.phy> <candidate.phy>
    python -I tools/phy_compare.py <reference dir> <candidate dir>

A piece (leaf ledge) of the reference counts as covered when its centroid lies
inside a piece of the candidate (within 5 mm), and the other way round; the
report gives both coverages, the solid's volume and its mass centre. studiomdl simplifies small pieces (a 6-point
prism can become a 4-point tetrahedron), so small volume differences on small
pieces are expected; a missing piece is a hole in the collision.
"""
import glob
import math
import os
import re
import struct
import sys


def pieces(path):
    d = open(path, "rb").read()
    cs = 48
    f = struct.unpack_from("<3f 3f f i i 3i", d, cs)
    out = []
    stack = [cs + f[8]]
    while stack:
        n = stack.pop()
        right, ledge = struct.unpack_from("<ii", d, n)
        if right:
            stack += [n + 28, n + right]
            continue
        lg = n + ledge
        pt, _, _, nt, _ = struct.unpack_from("<i i I h h", d, lg)
        w = struct.unpack_from(f"<{nt * 4}I", d, lg + 16)
        tris = [[struct.unpack_from("<3f", d, lg + pt + 16 * (w[t * 4 + 1 + j] & 0xFFFF)) for j in range(3)]
                for t in range(nt)]
        o = tris[0][0]
        vol = 0.0
        cen = [0.0, 0.0, 0.0]
        for a, b, c in tris:
            a, b, c = [tuple(p[i] - o[i] for i in range(3)) for p in (a, b, c)]
            v = (a[0] * (b[1] * c[2] - b[2] * c[1]) - a[1] * (b[0] * c[2] - b[2] * c[0])
                 + a[2] * (b[0] * c[1] - b[1] * c[0])) / 6
            vol += v
            for i in range(3):
                cen[i] += v * (a[i] + b[i] + c[i]) / 4
        if abs(vol) > 1e-15:
            cen = [cen[i] / vol + o[i] for i in range(3)]
        else:
            pts = {p for t in tris for p in t}
            cen = [sum(p[i] for p in pts) / len(pts) for i in range(3)]
        planes = []
        for a, b, c in tris:
            u = [b[i] - a[i] for i in range(3)]
            v = [c[i] - a[i] for i in range(3)]
            nrm = (u[1] * v[2] - u[2] * v[1], u[2] * v[0] - u[0] * v[2], u[0] * v[1] - u[1] * v[0])
            ln = math.sqrt(sum(x * x for x in nrm))
            if ln > 1e-12:
                nrm = tuple(x / ln for x in nrm)
                planes.append((nrm, sum(nrm[i] * a[i] for i in range(3))))
        out.append((tuple(cen), vol, planes))
    ss = struct.unpack_from("<i", d, 16)[0]
    text = d[20 + ss:].decode("latin-1")
    m = re.search(r'"volume" "([0-9.]+)"', text)
    return out, f[0:3], float(m.group(1)) if m else 0.0


def coverage(src, dst):
    """How many pieces of src have their centroid inside some piece of dst."""
    cells = {}
    for j, (c, _, _) in enumerate(dst):
        cells.setdefault(tuple(int(math.floor(x / 0.25)) for x in c), []).append(j)
    covered = 0
    for c, _, _ in src:
        key = tuple(int(math.floor(x / 0.25)) for x in c)
        hit = False
        for dx in (-1, 0, 1):
            for dy in (-1, 0, 1):
                for dz in (-1, 0, 1):
                    for j in cells.get((key[0] + dx, key[1] + dy, key[2] + dz), ()):
                        if all(sum(n[i] * c[i] for i in range(3)) - off <= 0.005 for n, off in dst[j][2]):
                            hit = True
                            break
                    if hit: break
                if hit: break
            if hit: break
        if not hit:
            # Large pieces: fall back to a full scan.
            hit = any(all(sum(n[i] * c[i] for i in range(3)) - off <= 0.005 for n, off in p[2]) for p in dst)
        covered += hit
    return covered


def compare(ref_path, cand_path):
    rp, rmc, rvol = pieces(ref_path)
    cp, cmc, cvol = pieces(cand_path)
    r_in_c = coverage(rp, cp)
    c_in_r = coverage(cp, rp)
    mc = math.dist(rmc, cmc) / 0.0254
    vol_ratio = cvol / rvol if rvol else float("inf")
    ok = r_in_c == len(rp) and c_in_r == len(cp) and 0.95 < vol_ratio < 1.05 and mc < 1.0
    print(f"{'OK  ' if ok else 'DIFF'} {os.path.basename(cand_path)}: pieces ref {len(rp)} cand {len(cp)},"
          f" ref covered {r_in_c}, cand covered {c_in_r}; volume ratio {vol_ratio:.4f};"
          f" mass centre {mc:.3f} in apart")
    return ok


def main():
    args = sys.argv[1:]
    if len(args) == 2 and os.path.isdir(args[0]) and os.path.isdir(args[1]):
        pairs = []
        for cand in sorted(glob.glob(os.path.join(args[1], "*.phy"))):
            ref = os.path.join(args[0], os.path.basename(cand))
            if os.path.exists(ref):
                pairs += [ref, cand]
        args = pairs
    if len(args) < 2 or len(args) % 2:
        print(__doc__)
        sys.exit(2)
    bad = 0
    for i in range(0, len(args), 2):
        if not compare(args[i], args[i + 1]):
            bad += 1
    print(f"{len(args) // 2 - bad}/{len(args) // 2} collisions agree")
    sys.exit(1 if bad else 0)


if __name__ == "__main__":
    main()
