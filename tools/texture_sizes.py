"""List the size of every texture of a game, for `mapconv convert --sizes`.

    python -I tools/texture_sizes.py <game dir> <out.txt>

One "name width height" line per material, sorted. Reads .pk3 / .iwd archives and loose
files (TGA, JPEG, DDS, PNG, BMP with .shader scripts) and Doom 3 BFG .resources containers
(.bimage with .mtr scripts). A material takes the size of the image its editor shows, or of
the first one it draws. Compiled maps store textures in repeats, so turning them into texels
needs this; the list replaces the game itself for that.
"""
import argparse
import os
import re
import struct
import sys
import zipfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import unpack_maps

IMAGES = (".tga", ".ftx", ".jpg", ".jpeg", ".dds", ".png", ".bmp")
SCRIPTS = (".shader", ".mtr")


def jpeg_size(data):
    at = 2
    while at + 9 < len(data):
        if data[at] != 0xFF:
            at += 1
            continue
        kind = data[at + 1]
        if kind == 0xFF or kind == 0x01 or 0xD0 <= kind <= 0xD9:
            at += 1 if kind == 0xFF else 2
            continue
        if 0xC0 <= kind <= 0xCF and kind not in (0xC4, 0xC8, 0xCC):
            height, width = struct.unpack_from(">HH", data, at + 5)
            return width, height
        at += 2 + struct.unpack_from(">H", data, at + 2)[0]
    return None


def image_size(name, data):
    try:
        if data[:4] == b"DDS ":
            height, width = struct.unpack_from("<II", data, 12)
            return width, height
        if data[:2] == b"\xff\xd8":
            return jpeg_size(data)
        if data[:8] == b"\x89PNG\r\n\x1a\n":
            return struct.unpack_from(">II", data, 16)
        if data[:2] == b"BM":
            width, height = struct.unpack_from("<ii", data, 18)
            return width, abs(height)
        if name.endswith(".bimage"):
            return struct.unpack_from(">II", data, 24) if data[8:12] == b"\x0aMIB" else None
        if name.endswith(".ftx"):
            return struct.unpack_from("<II", data, 0)
        if name.endswith(".tga"):
            return struct.unpack_from("<HH", data, 12)
    except struct.error:
        pass
    return None


def entries(root):
    """(name, reader of the first bytes or of everything) in the order the games mount them."""
    for path in unpack_maps.archives(root):
        if path.lower().endswith(".resources"):
            for name, read in unpack_maps.resource_entries(path):
                yield name, lambda limit, read=read: read()
            continue
        with zipfile.ZipFile(path) as archive:
            for info in archive.infolist():
                def read(limit, info=info):
                    with archive.open(info) as handle:
                        return handle.read(limit)
                yield info.filename, read
    for folder, _, files in os.walk(root):
        for name in files:
            if name.lower().endswith(IMAGES + SCRIPTS):
                path = os.path.join(folder, name)
                relative = os.path.relpath(path, root).replace("\\", "/")
                # The first directory is the game's own: baseq3, Main.
                relative = relative.split("/", 1)[-1] if "/" in relative else relative
                yield relative, lambda limit, path=path: open(path, "rb").read(limit)


def stem(name):
    base, extension = os.path.splitext(name)
    return base if extension in IMAGES else name


def script_images(text):
    """material -> the images it names, the editor's first."""
    text = re.sub(r"//[^\n]*", "", re.sub(r"/\*.*?\*/", "", text, flags=re.S))
    depth, last, name = 0, "", None
    found = {}
    for line in text.splitlines():
        for token in re.findall(r"[{}]|[^{}]+", line):
            token = token.strip()
            if token == "{":
                depth += 1
                if depth == 1:
                    name = re.sub(r"^material\s+", "", last.lower()).strip('" ').replace("\\", "/")
                    found.setdefault(name, [])
            elif token == "}":
                depth -= 1
            elif token:
                if depth == 0:
                    last = token
                    continue
                words = token.replace("(", " ").replace(",", " ").replace(")", " ").split()
                key = words[0].lower()
                if key in ("qer_editorimage", "diffusemap", "map", "clampmap", "animmap", "implicitmap"):
                    images = [w.strip('"').lower().replace("\\", "/") for w in words[1:]]
                    images = [stem(w) for w in images if "/" in w]
                    if key == "qer_editorimage":
                        found[name][:0] = images
                    else:
                        found[name] += images
    return found


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("source")
    parser.add_argument("out")
    args = parser.parse_args()
    images, scripts = {}, {}
    for name, read in entries(args.source):
        lower = name.lower().replace("\\", "/")
        if lower.endswith(SCRIPTS):
            scripts.update(script_images(read(1 << 24).decode("latin-1")))
        elif lower.endswith(".bimage"):
            key = stem(re.sub(r"#__.*$", "", lower.split("generated/images/")[-1]))
            if key not in images:
                size = image_size(lower, read(64))
                if size:
                    images[key] = size
        elif lower.endswith(IMAGES):
            size = image_size(lower, read(64)) if not lower.endswith((".jpg", ".jpeg")) else image_size(lower, read(1 << 18))
            if size:
                images[stem(lower)] = size
    sizes = dict((k, v) for k, v in images.items() if k.startswith("textures/"))
    missing = 0
    for name, wanted in scripts.items():
        for image in wanted:
            if image in images:
                sizes[name] = images[image]
                break
        else:
            missing += 1 if wanted and name not in sizes else 0
    with open(args.out, "w", encoding="utf-8", newline="\n") as handle:
        for name in sorted(sizes):
            if " " not in name and min(sizes[name]) > 0:
                handle.write("%s %d %d\n" % ((name,) + tuple(sizes[name])))
    print("%d materials, %d images, %d scripted materials whose image is not here" % (len(sizes), len(images), missing))


if __name__ == "__main__":
    main()
