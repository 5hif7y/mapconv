#!/usr/bin/env python3
"""Compare the geometry two compiled Source models render.

    python -I tools/model_compare.py <reference.mdl> <candidate.mdl> [...more pairs]
    python -I tools/model_compare.py <reference dir> <candidate dir>

With two directories, every .mdl in the candidate directory is compared with
the file of the same name in the reference directory.

Both models are read through their .mdl, .vvd and .dx90.vtx. Each triangle
becomes three corners (position, normal, UV, tangent) in winding order, keyed
by its material name; the comparison ignores vertex order, vertex welding and
triangle order, which differ between studiomdl and mapconv's writer, and
reports anything that would render differently: a missing or extra triangle,
a flipped winding, or a corner whose normal, UV or tangent disagrees.
"""
import collections
import glob
import os
import struct
import sys


def canonical(corners):
    """Rotate the corners so the smallest position comes first; winding is kept."""
    keys = [tuple(round(x, 2) for x in c[0][:3]) for c in corners]
    s = keys.index(min(keys))
    return corners[s:] + corners[:s]


def corner_key(c):
    (px, py, pz, nx, ny, nz, u, v), (tx, ty, tz, tw) = c
    return (round(px, 2), round(py, 2), round(pz, 2))


def load_full(path):
    # Same walk as load(), keeping the attributes for the comparison of matches.
    mdl = open(path, "rb").read()
    base = path[:-4]
    vvd = open(base + ".vvd", "rb").read()
    vtx = open(base + ".dx90.vtx", "rb").read()
    tex_n, tex_i = struct.unpack_from("<2i", mdl, 204)
    textures = []
    for i in range(tex_n):
        t = tex_i + i * 64
        (name_i,) = struct.unpack_from("<i", mdl, t)
        end = mdl.index(b"\0", t + name_i)
        textures.append(mdl[t + name_i:end].decode("latin-1").lower())
    nverts = struct.unpack_from("<i", vvd, 16)[0]
    vstart, tstart = struct.unpack_from("<2i", vvd, 56)
    verts = [struct.unpack_from("<3f 3f 2f", vvd, vstart + i * 48 + 16) for i in range(nverts)]
    tans = [struct.unpack_from("<4f", vvd, tstart + i * 16) for i in range(nverts)]
    _, bp_i = struct.unpack_from("<2i", mdl, 232)
    _, _, _, model_i = struct.unpack_from("<4i", mdl, bp_i)
    mo = bp_i + model_i
    nmesh, mesh_i = struct.unpack_from("<2i", mdl, mo + 72)
    meshes = []
    for k in range(nmesh):
        me = mo + mesh_i + k * 116
        material, _, nv, first = struct.unpack_from("<4i", mdl, me)
        meshes.append((textures[material], first))
    out = collections.defaultdict(list)
    o = 36 + struct.unpack_from("<2i", vtx, 36)[1]
    o += struct.unpack_from("<2i", vtx, o)[1]
    nm, mo2, _ = struct.unpack_from("<2if", vtx, o)
    mo2 += o
    for k in range(nm):
        me = mo2 + k * 9
        nsg, sgo, _ = struct.unpack_from("<2iB", vtx, me)
        for g in range(nsg):
            sg = me + sgo + g * 25
            nv, vo, ni, io, ns, so, _ = struct.unpack_from("<6iB", vtx, sg)
            ids = [struct.unpack_from("<H", vtx, sg + vo + q * 9 + 4)[0] for q in range(nv)]
            idx = struct.unpack_from(f"<{ni}H", vtx, sg + io)
            material, first = meshes[k]
            for t in range(0, ni, 3):
                corners = [(verts[first + ids[q]], tans[first + ids[q]]) for q in idx[t:t + 3]]
                corners = canonical(corners)
                key = (material, tuple(corner_key(c) for c in corners))
                out[key].append(corners)
    return out


def dot3(a, b):
    return a[0] * b[0] + a[1] * b[1] + a[2] * b[2]


def tri_list(path):
    """[(material, [corner, corner, corner])], corners as (vertex, tangent)."""
    return [(mat, c) for (mat, _), group in load_full(path).items() for c in group]


TOL = 0.01


def same_points(a, b):
    """True when corner positions agree in this order (winding kept)."""
    return all(abs(a[k][0][x] - b[k][0][x]) <= TOL for k in range(3) for x in range(3))


def find(index, mat, corners, used):
    cx = [sum(c[0][x] for c in corners) / 3 for x in range(3)]
    cell = tuple(int(v // 1) for v in cx)
    for dx in (-1, 0, 1):
        for dy in (-1, 0, 1):
            for dz in (-1, 0, 1):
                for j in index.get((mat, cell[0] + dx, cell[1] + dy, cell[2] + dz), ()):
                    if j in used:
                        continue
                    other = index.cand[j][1]
                    for r in range(3):
                        rot = other[r:] + other[:r]
                        if same_points(corners, rot):
                            return j, rot
    return None, None


class Index(dict):
    pass


def build_index(tris):
    index = Index()
    index.cand = tris
    for j, (mat, corners) in enumerate(tris):
        cx = [sum(c[0][x] for c in corners) / 3 for x in range(3)]
        index.setdefault((mat,) + tuple(int(v // 1) for v in cx), []).append(j)
    return index


def compare(ref_path, cand_path):
    ref = tri_list(ref_path)
    cand = tri_list(cand_path)
    index = build_index(cand)
    used = set()
    stats = collections.Counter()
    worst_n = worst_t = 1.0
    worst_uv = 0.0
    unmatched = []
    for mat, corners in ref:
        j, rot = find(index, mat, corners, used)
        if j is None:
            unmatched.append((mat, corners))
            continue
        used.add(j)
        for (rv, rt), (cv, ct) in zip(corners, rot):
            worst_n = min(worst_n, dot3(rv[3:6], cv[3:6]))
            worst_uv = max(worst_uv, abs(rv[6] - cv[6]), abs(rv[7] - cv[7]))
            worst_t = min(worst_t, dot3(rt[:3], ct[:3]))
            stats["corners"] += 1
            if rt[3] != ct[3]:
                stats["tangent w differs"] += 1
    flipped = 0
    for mat, corners in unmatched:
        j, _ = find(index, mat, [corners[0], corners[2], corners[1]], used)
        if j is not None:
            used.add(j)
            flipped += 1
    missing = len(unmatched)
    extra = len(cand) - (len(ref) - missing) - flipped
    ok = missing == 0 and extra == 0 and worst_n > 0.999 and worst_uv < 1e-3
    print(f"{'OK  ' if ok else 'DIFF'} {os.path.basename(cand_path)}")
    print(f"     triangles ref {len(ref)} cand {len(cand)}  missing {missing} extra {extra} (flipped {flipped})")
    print(f"     corners {stats['corners']}: min normal dot {worst_n:.5f}, max uv diff {worst_uv:.5f},"
          f" min tangent dot {worst_t:.3f}, tangent w differs {stats['tangent w differs']}")
    return ok


def main():
    args = sys.argv[1:]
    if len(args) == 2 and os.path.isdir(args[0]) and os.path.isdir(args[1]):
        pairs = []
        for cand in sorted(glob.glob(os.path.join(args[1], "*.mdl"))):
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
    print(f"{len(args) // 2 - bad}/{len(args) // 2} models render the same")
    sys.exit(1 if bad else 0)


if __name__ == "__main__":
    main()
