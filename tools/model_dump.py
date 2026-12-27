#!/usr/bin/env python3
"""Dump and cross-check a compiled Source 1 model (.mdl, .vvd, .vtx, .phy).

    python -I tools/model_dump.py <path/to/model.mdl> [--json]

The layouts are the ones written down in docs/formats/source-model.md. Every
struct size and offset the script relies on is checked against the file
(offsets in range, counts that must agree between files, sizes implied by
neighbouring offsets), so a wrong assumption in the document shows up here as
a failed check instead of silently wrong numbers.
"""
import argparse
import json
import os
import struct
import sys


class Reader:
    def __init__(self, data, name):
        self.data = data
        self.name = name

    def unpack(self, fmt, off):
        size = struct.calcsize(fmt)
        if off < 0 or off + size > len(self.data):
            raise ValueError(f"{self.name}: read of {size} bytes at {off} past end ({len(self.data)})")
        return struct.unpack_from(fmt, self.data, off)

    def cstr(self, off):
        end = self.data.index(b"\0", off)
        return self.data[off:end].decode("latin-1")


checks = []


def check(ok, what):
    checks.append((bool(ok), what))
    return ok


# ---------------------------------------------------------------- MDL (v48/49)

# Field names in on-disk order; see the document for meanings.
STUDIOHDR_FIELDS = (
    ["id", "version", "checksum", "name", "length"]
    + [f"{v}_{a}" for v in ("eyeposition", "illumposition", "hull_min", "hull_max", "view_bbmin", "view_bbmax") for a in "xyz"]
    + ["flags",
       "numbones", "boneindex", "numbonecontrollers", "bonecontrollerindex",
       "numhitboxsets", "hitboxsetindex", "numlocalanim", "localanimindex",
       "numlocalseq", "localseqindex", "activitylistversion", "eventsindexed",
       "numtextures", "textureindex", "numcdtextures", "cdtextureindex",
       "numskinref", "numskinfamilies", "skinindex",
       "numbodyparts", "bodypartindex", "numlocalattachments", "localattachmentindex",
       "numlocalnodes", "localnodeindex", "localnodenameindex",
       "numflexdesc", "flexdescindex", "numflexcontrollers", "flexcontrollerindex",
       "numflexrules", "flexruleindex", "numikchains", "ikchainindex",
       "nummouths", "mouthsindex", "numlocalposeparameters", "localposeparamindex",
       "surfacepropindex", "keyvalueindex", "keyvaluesize",
       "numlocalikautoplaylocks", "localikautoplaylockindex",
       "mass", "contents", "numincludemodels", "includemodelindex", "virtualModel",
       "szanimblocknameindex", "numanimblocks", "animblockindex", "animblockModel",
       "bonetablebynameindex", "pVertexBase", "pIndexBase",
       "constdirectionallightdot", "rootLOD", "numAllowedRootLODs", "unused0",
       "unused4", "numflexcontrollerui", "flexcontrolleruiindex",
       "flVertAnimFixedPointScale", "unused3", "studiohdr2index", "unused2"]
)
# Every field is a 4-byte int except these.
_HDR_TYPES = {"id": "4s", "name": "64s", "mass": "f", "flVertAnimFixedPointScale": "f",
              "constdirectionallightdot": "B", "rootLOD": "B", "numAllowedRootLODs": "B", "unused0": "B"}
_HDR_TYPES.update({f"{v}_{a}": "f" for v in ("eyeposition", "illumposition", "hull_min", "hull_max",
                                             "view_bbmin", "view_bbmax") for a in "xyz"})
STUDIOHDR_FMT = "<" + " ".join(_HDR_TYPES.get(f, "i") for f in STUDIOHDR_FIELDS)
STUDIOHDR_SIZE = 408

BONE_SIZE = 216
TEXTURE_SIZE = 64
BODYPART_SIZE = 16
MODEL_SIZE = 148
MESH_SIZE = 116


def dump_mdl(path):
    r = Reader(open(path, "rb").read(), os.path.basename(path))
    check(struct.calcsize(STUDIOHDR_FMT) == STUDIOHDR_SIZE, f"studiohdr_t is {STUDIOHDR_SIZE} bytes")
    h = dict(zip(STUDIOHDR_FIELDS, r.unpack(STUDIOHDR_FMT, 0)))
    h["id"] = h["id"].decode("latin-1")
    h["name"] = h["name"].split(b"\0")[0].decode("latin-1")
    check(h["id"] == "IDST", "mdl id is IDST")
    check(h["length"] == len(r.data), f"mdl length field equals file size ({len(r.data)})")
    out = {"header": h}

    # studiohdr2_t follows the header when studiohdr2index is set.
    if h["studiohdr2index"]:
        f2 = r.unpack("<i i i f i i i i", h["studiohdr2index"])
        out["header2"] = dict(zip(["numsrcbonetransform", "srcbonetransformindex", "illumpositionattachmentindex",
                                   "flMaxEyeDeflection", "linearboneindex", "sznameindex",
                                   "m_nBoneFlexDriverCount", "m_nBoneFlexDriverIndex"], f2))
        check(h["studiohdr2index"] == STUDIOHDR_SIZE, "studiohdr2 starts right after studiohdr_t")
        if out["header2"]["sznameindex"]:
            out["header2"]["name"] = r.cstr(h["studiohdr2index"] + out["header2"]["sznameindex"])

    bones = []
    for i in range(h["numbones"]):
        b = h["boneindex"] + i * BONE_SIZE
        f = r.unpack("<i i 6i 3f 4f 3f 3f 3f 12f 4f i i i i i i 8i", b)
        bones.append({"name": r.cstr(b + f[0]), "parent": f[1], "pos": f[8:11], "quat": f[11:15],
                      "rot": f[15:18], "poseToBone": f[24:36], "flags": f[40], "physicsbone": f[43],
                      "surfaceprop": r.cstr(b + f[44]), "contents": f[45]})
    out["bones"] = bones
    check(h["numbones"] >= 1, "at least one bone")

    hitboxsets = []
    for i in range(h["numhitboxsets"]):
        o = h["hitboxsetindex"] + i * 12
        name_i, nbox, box_i = r.unpack("<3i", o)
        hitboxsets.append({"name": r.cstr(o + name_i), "numhitboxes": nbox})
    out["hitboxsets"] = hitboxsets

    tex = []
    for i in range(h["numtextures"]):
        t = h["textureindex"] + i * TEXTURE_SIZE
        f = r.unpack("<i i i i i i 10i", t)
        tex.append({"name": r.cstr(t + f[0]), "flags": f[1]})
    out["textures"] = tex
    cd = []
    for i in range(h["numcdtextures"]):
        (o,) = r.unpack("<i", h["cdtextureindex"] + i * 4)
        cd.append(r.cstr(o))
    out["cdtextures"] = cd
    skins = []
    for fam in range(h["numskinfamilies"]):
        skins.append(list(r.unpack(f"<{h['numskinref']}h", h["skinindex"] + fam * h["numskinref"] * 2)))
    out["skins"] = skins

    parts = []
    total_verts = 0
    for i in range(h["numbodyparts"]):
        p = h["bodypartindex"] + i * BODYPART_SIZE
        name_i, nmodels, base, model_i = r.unpack("<4i", p)
        models = []
        for m in range(nmodels):
            mo = p + model_i + m * MODEL_SIZE
            f = r.unpack("<64s i f i i i i i i i i i 2i 8i", mo)
            mname = f[0].split(b"\0")[0].decode("latin-1")
            meshes = []
            for k in range(f[3]):
                me = mo + f[4] + k * MESH_SIZE
                g = r.unpack("<i i i i i i i i i 3f i 8i 8i", me)
                meshes.append({"material": g[0], "modelindex": g[1], "numvertices": g[2], "vertexoffset": g[3],
                               "meshid": g[8], "center": g[9:12], "numLODVertexes": g[13:21]})
                check(me + g[1] == mo, f"mesh {k}.modelindex points back at its model")
            models.append({"name": mname, "type": f[1], "boundingradius": f[2], "nummeshes": f[3],
                           "numvertices": f[5], "vertexindex": f[6], "tangentsindex": f[7],
                           "meshes": meshes})
            total_verts += f[5]
            check(sum(m_["numvertices"] for m_ in meshes) == f[5], f"model {mname!r}: mesh vertex counts sum to the model's")
            check(f[6] == 0 or f[6] % 48 == 0, "vertexindex is a multiple of sizeof(mstudiovertex_t)=48")
        parts.append({"name": r.cstr(p + name_i), "nummodels": nmodels, "base": base, "models": models})
    out["bodyparts"] = parts
    out["total_vertices"] = total_verts

    seqs = []
    for i in range(h["numlocalseq"]):
        s = h["localseqindex"] + i * 212
        # baseptr, szlabelindex, szactivitynameindex, flags, activity, actweight,
        # numevents, eventindex, bbmin, bbmax, numblends, animindexindex, ...
        f = r.unpack("<8i 3f 3f i i", s)
        check(s + f[0] == 0, "sequence baseptr points back at the file start")
        seqs.append({"label": r.cstr(s + f[1]), "activityname": r.cstr(s + f[2]), "flags": f[3],
                     "activity": f[4], "numevents": f[6], "bbmin": f[8:11], "bbmax": f[11:14], "numblends": f[14]})
    out["sequences"] = seqs
    anims = []
    for i in range(h["numlocalanim"]):
        a = h["localanimindex"] + i * 100
        f = r.unpack("<i i f i i i i i i i", a)
        check(a + f[0] == 0, "animation baseptr points back at the file start")
        anims.append({"name": r.cstr(a + f[1]), "fps": f[2], "flags": f[3], "numframes": f[4]})
    out["animations"] = anims
    out["surfaceprop"] = r.cstr(h["surfacepropindex"]) if h["surfacepropindex"] else ""
    if h["keyvaluesize"]:
        out["keyvalues"] = r.data[h["keyvalueindex"]:h["keyvalueindex"] + h["keyvaluesize"]].decode("latin-1").rstrip("\0")

    # Section map: where each array starts, sorted, to show the file's layout and
    # to confirm the struct sizes from the gaps between consecutive arrays.
    sections = []
    for key, count, size in (("boneindex", "numbones", BONE_SIZE), ("bonecontrollerindex", "numbonecontrollers", 28),
                             ("hitboxsetindex", "numhitboxsets", 12), ("localanimindex", "numlocalanim", 100),
                             ("localseqindex", "numlocalseq", 212), ("textureindex", "numtextures", TEXTURE_SIZE),
                             ("cdtextureindex", "numcdtextures", 4), ("skinindex", None, None),
                             ("bodypartindex", "numbodyparts", BODYPART_SIZE),
                             ("localattachmentindex", "numlocalattachments", 92),
                             ("localposeparamindex", "numlocalposeparameters", 20),
                             ("includemodelindex", "numincludemodels", 8),
                             ("bonetablebynameindex", "numbones", 1), ("keyvalueindex", None, None),
                             ("surfacepropindex", None, None), ("studiohdr2index", None, None)):
        sections.append((h[key], key, h[count] if count else None, size))
    sections.sort()
    out["sections"] = [{"offset": o, "field": k, "count": c, "elem": s} for o, k, c, s in sections]
    return out


# ---------------------------------------------------------------- VVD (v4)

def dump_vvd(path, mdl):
    r = Reader(open(path, "rb").read(), os.path.basename(path))
    f = r.unpack("<4s i i i 8i i i i i", 0)
    h = {"id": f[0].decode("latin-1"), "version": f[1], "checksum": f[2], "numLODs": f[3],
         "numLODVertexes": list(f[4:12]), "numFixups": f[12], "fixupTableStart": f[13],
         "vertexDataStart": f[14], "tangentDataStart": f[15]}
    check(h["id"] == "IDSV", "vvd id is IDSV")
    check(h["checksum"] == mdl["header"]["checksum"], "vvd checksum equals mdl checksum")
    n = h["numLODVertexes"][0]
    check(n == mdl["total_vertices"], f"vvd LOD0 vertex count ({n}) equals the mdl's total ({mdl['total_vertices']})")
    check(h["tangentDataStart"] - h["vertexDataStart"] == n * 48, "vertex records are 48 bytes")
    check(len(r.data) - h["tangentDataStart"] == n * 16, "tangent records are 16 bytes and end the file")
    fix = [dict(zip(("lod", "sourceVertexID", "numVertexes"), r.unpack("<3i", h["fixupTableStart"] + i * 12)))
           for i in range(h["numFixups"])]
    verts = []
    lo = [1e30] * 3
    hi = [-1e30] * 3
    for i in range(n):
        v = r.unpack("<3f 3b B 3f 3f 2f", h["vertexDataStart"] + i * 48)
        pos = v[7:10]
        for a in range(3):
            lo[a] = min(lo[a], pos[a])
            hi[a] = max(hi[a], pos[a])
        if i < 3:
            verts.append({"weights": v[0:3], "bones": v[3:6], "numbones": v[6], "pos": pos,
                          "normal": v[10:13], "uv": v[13:15]})
        nx, ny, nz = v[10:13]
        if i < 64:
            check(abs((nx * nx + ny * ny + nz * nz) ** 0.5 - 1) < 0.01, f"vertex {i} normal is unit length")
    hmin = [mdl["header"][f"hull_min_{a}"] for a in "xyz"]
    hmax = [mdl["header"][f"hull_max_{a}"] for a in "xyz"]
    # studiomdl clamps the hull to the +-16384 world limit and rounds it as float.
    check(all(hmin[a] <= max(lo[a], -16384) + 0.01 and min(hi[a], 16384) - 0.01 <= hmax[a] for a in range(3)),
          "the mdl hull_min/hull_max contain every vvd vertex (clamped to +-16384)")
    t0 = r.unpack("<4f", h["tangentDataStart"]) if n else None
    return {"header": h, "fixups": fix, "first_vertices": verts, "bounds": [lo, hi], "first_tangent": t0}


# ---------------------------------------------------------------- VTX (v7)

def dump_vtx(path, mdl):
    r = Reader(open(path, "rb").read(), os.path.basename(path))
    f = r.unpack("<i i H H i i i i i i", 0)
    h = dict(zip(("version", "vertCacheSize", "maxBonesPerStrip", "maxBonesPerTri", "maxBonesPerVert",
                  "checksum", "numLODs", "materialReplacementListOffset", "numBodyParts", "bodyPartOffset"), f))
    check(h["version"] == 7, "vtx version is 7")
    check(h["checksum"] == mdl["header"]["checksum"], "vtx checksum equals mdl checksum")
    check(h["numBodyParts"] == mdl["header"]["numbodyparts"], "vtx body part count equals the mdl's")
    check(h["bodyPartOffset"] == 36, "vtx FileHeader_t is 36 bytes (packed)")
    out = {"header": h, "bodyparts": []}
    tris = 0
    for bp in range(h["numBodyParts"]):
        bpo = h["bodyPartOffset"] + bp * 8
        nmod, modoff = r.unpack("<2i", bpo)
        mods = []
        for m in range(nmod):
            mo = bpo + modoff + m * 8
            nlod, lodoff = r.unpack("<2i", mo)
            lods = []
            for l in range(nlod):
                lo = mo + lodoff + l * 12
                nmesh, meshoff, switch = r.unpack("<2i f", lo)
                meshes = []
                for k in range(nmesh):
                    me = lo + meshoff + k * 9
                    nsg, sgoff, mflags = r.unpack("<2i B", me)
                    groups = []
                    for g in range(nsg):
                        sg = me + sgoff + g * 25
                        nv, vo, ni, io, ns, so, gflags = r.unpack("<6i B", sg)
                        idx = r.unpack(f"<{ni}H", sg + io) if ni else ()
                        check(all(i_ < nv for i_ in idx), "strip group indices address its own vertex list")
                        vt = [r.unpack("<3B B H 3b", sg + vo + i_ * 9) for i_ in range(nv)]
                        if l == 0:
                            mmesh = mdl["bodyparts"][bp]["models"][m]["meshes"][k]
                            check(all(v[4] < mmesh["numvertices"] for v in vt),
                                  "origMeshVertID is below the mdl mesh's vertex count")
                        strips = []
                        for s in range(ns):
                            st = sg + so + s * 27
                            sf = r.unpack("<i i i i h B i i", st)
                            strips.append(dict(zip(("numIndices", "indexOffset", "numVerts", "vertOffset", "numBones",
                                                    "flags", "numBoneStateChanges", "boneStateChangeOffset"), sf)))
                            if l == 0 and sf[5] & 1:
                                tris += sf[0] // 3
                        groups.append({"numVerts": nv, "numIndices": ni, "numStrips": ns, "flags": gflags,
                                       "strips": strips})
                    meshes.append({"numStripGroups": nsg, "flags": mflags, "stripgroups": groups})
                lods.append({"switchPoint": switch, "meshes": meshes})
            mods.append({"lods": lods})
        out["bodyparts"].append({"models": mods})
    out["lod0_triangles"] = tris
    if h["materialReplacementListOffset"]:
        o = h["materialReplacementListOffset"]
        out["materialReplacementLists"] = [r.unpack("<2i", o + i * 8) for i in range(h["numLODs"])]
    return out


# ---------------------------------------------------------------- PHY

def dump_phy(path, mdl):
    r = Reader(open(path, "rb").read(), os.path.basename(path))
    size, pid, nsolid, csum = r.unpack("<4i", 0)
    check(size == 16, "phyheader_t.size is 16")
    check(csum == mdl["header"]["checksum"], "phy checksum equals mdl checksum")
    out = {"header": {"size": size, "id": pid, "solidCount": nsolid, "checkSum": csum}, "solids": []}
    off = size
    for s in range(nsolid):
        (ssize,) = r.unpack("<i", off)
        base = off + 4
        sid, ver, mtype, surf = r.unpack("<4s h h i", base)
        drag = r.unpack("<3f", base + 12)
        (axis_map,) = r.unpack("<i", base + 24)
        solid = {"size": ssize, "id": sid.decode("latin-1"), "version": ver, "modelType": mtype,
                 "surfaceSize": surf, "dragAxisAreas": drag, "axisMapSize": axis_map}
        check(sid == b"VPHY", f"solid {s} starts with VPHY")
        check(ssize == surf + 28, f"solid {s}: size = surfaceSize + 28 (compactsurfaceheader_t after size)")
        cs = base + 28  # IVP_Compact_Surface
        cf = r.unpack("<3f 3f f i i 3i", cs)
        byte_size = cf[7] >> 8
        solid["compact_surface"] = {"mass_center": cf[0:3], "rotation_inertia": cf[3:6], "upper_limit_radius": cf[6],
                                    "max_deviation": cf[7] & 0xFF, "byte_size": byte_size,
                                    "offset_ledgetree_root": cf[8], "dummy": cf[9:12]}
        check(byte_size == surf, f"solid {s}: IVP byte_size equals surfaceSize")
        check(cf[11] == 0x53505649 or cf[11] == 0, f"solid {s}: IVPS tag in dummy[2] (0x{cf[11]:08x})")
        # Walk the ledge tree: leaves name the convex pieces, inner nodes may name hulls.
        ledges = []
        stack = [cs + cf[8]]
        nodes = 0
        hulls = []
        while stack:
            n = stack.pop()
            nodes += 1
            right, ledge, cx, cy, cz, rad, bx, by, bz, free = r.unpack("<i i 3f f 4B", n)
            if right == 0:
                check(ledge != 0, f"solid {s}: every leaf names a ledge")
                ledges.append(n + ledge)
            else:
                # An inner node may carry the convex hull of its subtree.
                if ledge:
                    hulls.append((n, n + ledge))
                    (client,) = r.unpack("<i", n + ledge + 4)
                    check(n + ledge + client == n, f"solid {s}: hull ledge's client_data points back at its node")
                stack.append(n + 28)
                stack.append(n + right)
        solid["ledgetree_nodes"] = nodes
        check(nodes == 2 * len(ledges) - 1, f"solid {s}: ledge tree is a full binary tree ({nodes} nodes)")
        solid["hull_ledges"] = [{"node": n - cs, "ledge": l - cs} for n, l in hulls]
        ledges += [l for _, l in hulls]
        lsum = []
        pools = set()
        tri_end = 0
        max_pt = 0
        pts_all = set()
        for lg in ledges:
            pt_off, client, bits, ntri, ffu = r.unpack("<i i I h h", lg)
            lsize = (bits >> 8) * 16
            ntri_bytes = 16 + ntri * 16
            pts = lg + pt_off
            # A triangle is one 4-byte word (tri_index:12, pierce_index:12,
            # material_index:7, is_virtual:1) and three 4-byte edges
            # (start_point_index:16, opposite_index:15 signed, is_virtual:1).
            # opposite_index counts 4-byte words from this edge to the edge
            # that runs the other way along the same segment.
            words = r.unpack(f"<{ntri * 4}I", lg + 16) if ntri else ()
            idxs = set()
            tri_ok = opp_ok = True
            for t in range(ntri):
                if words[t * 4] & 0xFFF != t:
                    tri_ok = False
                for j in range(3):
                    w = t * 4 + 1 + j
                    e = words[w]
                    idxs.add(e & 0xFFFF)
                    opp = (e >> 16) & 0x7FFF
                    if opp & 0x4000:
                        opp -= 0x8000
                    o = w + opp
                    nxt = words[t * 4 + 1 + (j + 1) % 3] & 0xFFFF
                    if not (0 <= o < len(words) and o % 4 != 0 and words[o] & 0xFFFF == nxt):
                        opp_ok = False
                    elif ((words[o] >> 16) & 0x7FFF) != ((-opp) & 0x7FFF):
                        opp_ok = False
            check(tri_ok, "ledge triangles carry their own index in tri_index")
            check(opp_ok, "every edge's opposite edge runs back along the same segment and points back")
            npts = max(idxs) + 1 if idxs else 0
            lsum.append({"points_offset": pt_off, "size": lsize, "flags": bits & 0xFF, "n_triangles": ntri,
                         "points": npts})
            pools.add(pts)
            check(lsize == ntri_bytes + len(idxs) * 16,
                  "ledge size = 16 + 16 per triangle + 16 per distinct point it uses")
            tri_end = max(tri_end, lg + ntri_bytes)
            max_pt = max(max_pt, npts)
        solid["ledges"] = lsum
        # Ledges are packed back to back (header + triangles); one point pool
        # follows them and every ledge's points_offset lands on it, so point
        # indices are global to the solid. A ledge's size field counts its
        # triangles plus the distinct points it uses. The ledge tree comes last.
        ledges.sort()
        check(ledges and ledges[0] == cs + 48, f"solid {s}: first ledge follows the 48-byte compact surface")
        check(len(pools) == 1, f"solid {s}: all ledges share one point pool")
        pool = pools.pop() if len(pools) == 1 else 0
        check(pool == tri_end, f"solid {s}: point pool starts right after the last ledge's triangles")
        check(cs + cf[8] == pool + max_pt * 16, f"solid {s}: ledge tree starts right after the point pool")
        check(cf[8] + nodes * 28 == byte_size, f"solid {s}: 28-byte ledge tree nodes end the compact surface")
        for i_ in range(max_pt):
            pts_all.add(r.unpack("<4f", pool + i_ * 16)[:3])
        solid["unique_points"] = len(pts_all)
        if pts_all:
            lo = [min(p[a] for p in pts_all) for a in range(3)]
            hi = [max(p[a] for p in pts_all) for a in range(3)]
            solid["ivp_bounds"] = [lo, hi]
            # Source = (x, z, -y) * 39.3701 when IVP = (x, -z, y) / 39.3701.
            k = 1 / 0.0254
            src_lo = [lo[0] * k, lo[2] * k, -hi[1] * k]
            src_hi = [hi[0] * k, hi[2] * k, -lo[1] * k]
            solid["source_bounds"] = [src_lo, src_hi]
            hmin = [mdl["header"][f"hull_min_{a}"] for a in "xyz"]
            hmax = [mdl["header"][f"hull_max_{a}"] for a in "xyz"]
            check(all(src_lo[a] >= hmin[a] - 1.5 and src_hi[a] <= hmax[a] + 1.5 for a in range(3)),
                  f"solid {s}: IVP points mapped to Source units fall inside the mdl hull (+-1.5)")
        out["solids"].append(solid)
        off += 4 + ssize
    out["keyvalues"] = r.data[off:].decode("latin-1").rstrip("\0")
    check(out["keyvalues"].lstrip().startswith("solid"), "the text section after the solids starts with 'solid'")
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("mdl")
    ap.add_argument("--json", action="store_true", help="print the whole dump as JSON")
    a = ap.parse_args()
    base = a.mdl[:-4]
    result = {"mdl": dump_mdl(a.mdl)}
    if os.path.exists(base + ".vvd"):
        result["vvd"] = dump_vvd(base + ".vvd", result["mdl"])
    for tag in ("dx90", "dx80", "sw"):
        p = f"{base}.{tag}.vtx"
        if os.path.exists(p):
            result[f"vtx_{tag}"] = dump_vtx(p, result["mdl"])
    if os.path.exists(base + ".phy"):
        result["phy"] = dump_phy(base + ".phy", result["mdl"])
    if a.json:
        json.dump(result, sys.stdout, indent=1, default=str)
        print()
    bad = [w for ok, w in checks if not ok]
    for ok, w in checks:
        if not ok:
            print("FAIL", w)
    print(f"{len(checks) - len(bad)}/{len(checks)} checks passed")
    sys.exit(1 if bad else 0)


if __name__ == "__main__":
    main()
