"""Take the maps out of a game's .pk3 / .iwd / .resources archives, into a scratch directory.

    python -I tools/unpack_maps.py <game dir or archive> <out dir> [--ext .bsp,.map]
                                   [--match TEXT] [--part 1/3]

Reads only; the game directory is never written to. An archive that sorts later wins when
two hold the same name, as in the games. Names keep their directory with / turned into __,
so every map of a game lands in one flat directory that `mapconv audit --corpus` can walk.
--part takes every third map, for games that do not fit in the disk space at hand.
"""
import argparse
import os
import struct
import zipfile


def archives(root):
    if os.path.isfile(root):
        return [root]
    found = []
    for folder, _, files in os.walk(root):
        found += [os.path.join(folder, f) for f in files if f.lower().endswith((".pk3", ".iwd", ".resources"))]
    return sorted(found, key=str.lower)


def zip_entries(path):
    with zipfile.ZipFile(path) as archive:
        for info in archive.infolist():
            yield info.filename, lambda info=info: zipfile.ZipFile(path).read(info)


def resource_entries(path):
    """Doom 3 BFG: big-endian signature, table position and size; names are little-endian texts."""
    with open(path, "rb") as handle:
        signature, table, size = struct.unpack(">3I", handle.read(12))
        if signature != 0xD000000D:
            raise ValueError("%s is not a resource container" % path)
        handle.seek(table)
        index = handle.read(size)
    (count,) = struct.unpack_from(">I", index, 0)
    at = 4
    for _ in range(count):
        (length,) = struct.unpack_from("<I", index, at)
        name = index[at + 4 : at + 4 + length].decode("latin-1")
        offset, size = struct.unpack_from(">2I", index, at + 4 + length)
        at += 12 + length

        def read(offset=offset, size=size):
            with open(path, "rb") as handle:
                handle.seek(offset)
                return handle.read(size)

        yield name, read


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("source")
    parser.add_argument("out")
    parser.add_argument("--ext", default=".bsp,.map")
    parser.add_argument("--match", default="")
    parser.add_argument("--part", default="1/1")
    args = parser.parse_args()
    extensions = tuple(args.ext.lower().split(","))
    part, parts = map(int, args.part.split("/"))
    os.makedirs(args.out, exist_ok=True)
    found = {}
    for path in archives(args.source):
        entries = resource_entries if path.lower().endswith(".resources") else zip_entries
        for name, read in entries(path):
            if name.lower().endswith(extensions) and args.match.lower() in name.lower():
                found[name.replace("\\", "/").lower()] = (name.replace("\\", "/"), read)
    total = 0
    chosen = [found[key] for i, key in enumerate(sorted(found)) if i % parts == part - 1]
    for name, read in chosen:
        data = read()
        total += len(data)
        with open(os.path.join(args.out, name.replace("/", "__")), "wb") as handle:
            handle.write(data)
    print("%d of %d maps, %.1f MB in %s" % (len(chosen), len(found), total / 1e6, args.out))


if __name__ == "__main__":
    main()
