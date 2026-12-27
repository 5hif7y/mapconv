"""Take the maps out of a game's .pk3 / .iwd archives, into a scratch directory.

    python -I tools/unpack_maps.py <game dir or archive> <out dir> [--ext .bsp,.map] [--match TEXT]

Reads only; the game directory is never written to. An archive that sorts later wins when
two hold the same name, as in the games. Names keep their directory with / turned into __,
so every map of a game lands in one flat directory that `mapconv audit --corpus` can walk.
"""
import argparse
import os
import zipfile


def archives(root):
    if os.path.isfile(root):
        return [root]
    found = []
    for folder, _, files in os.walk(root):
        found += [os.path.join(folder, f) for f in files if f.lower().endswith((".pk3", ".iwd"))]
    return sorted(found, key=str.lower)


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("source")
    parser.add_argument("out")
    parser.add_argument("--ext", default=".bsp,.map")
    parser.add_argument("--match", default="")
    args = parser.parse_args()
    extensions = tuple(args.ext.lower().split(","))
    os.makedirs(args.out, exist_ok=True)
    count = total = 0
    for path in archives(args.source):
        with zipfile.ZipFile(path) as archive:
            for info in archive.infolist():
                name = info.filename.lower()
                if not name.endswith(extensions) or args.match.lower() not in name:
                    continue
                target = os.path.join(args.out, info.filename.replace("\\", "/").replace("/", "__"))
                if not os.path.exists(target) or os.path.getsize(target) != info.file_size:
                    with open(target, "wb") as handle:
                        handle.write(archive.read(info))
                count += 1
                total += info.file_size
    print("%d maps, %.1f MB in %s" % (count, total / 1e6, args.out))


if __name__ == "__main__":
    main()
