"""Strip metadata from images for the public tree (scripts/public_tree.py build). Pure Python, no installs.

PNG keeps only the chunks needed to draw the picture (an allow-list), so text, EXIF, timestamps and C2PA
content credentials (`caBX`) all go. JPEG drops every APP1-APP15 segment (EXIF, XMP, ICC, Photoshop) and
comments. An `.icns` file is a list of icons; each PNG icon inside is stripped the same way and any EXIF or
XMP-carrying entry is left out. Other formats are reported, not changed.
"""
import struct

PNG_SIGNATURE = b"\x89PNG\r\n\x1a\n"
# Drawing chunks only. Everything else (tEXt, iTXt, zTXt, eXIf, tIME, caBX, iCCP, private chunks) is dropped.
PNG_KEEP = {b"IHDR", b"PLTE", b"IDAT", b"IEND", b"tRNS", b"gAMA", b"cHRM", b"sRGB", b"sBIT", b"pHYs",
            b"bKGD", b"acTL", b"fcTL", b"fdAT"}
JPEG_DROP = set(range(0xE1, 0xF0)) | {0xFE}  # APP1-APP15 and COM; APP0 (JFIF) stays


def png_chunks(data):
    if not data.startswith(PNG_SIGNATURE):
        raise ValueError("not a PNG")
    offset = len(PNG_SIGNATURE)
    while offset + 8 <= len(data):
        length, = struct.unpack(">I", data[offset:offset + 4])
        kind = data[offset + 4:offset + 8]
        yield kind, data[offset:offset + 12 + length]
        offset += 12 + length
        if kind == b"IEND":
            break


def strip_png(data):
    return PNG_SIGNATURE + b"".join(raw for kind, raw in png_chunks(data) if kind in PNG_KEEP)


def strip_jpeg(data):
    if not data.startswith(b"\xff\xd8"):
        raise ValueError("not a JPEG")
    out, offset = [b"\xff\xd8"], 2
    while offset + 4 <= len(data):
        if data[offset] != 0xFF:
            raise ValueError("bad JPEG marker")
        marker = data[offset + 1]
        if marker == 0xDA:  # start of scan: the rest is image data
            out.append(data[offset:])
            break
        length, = struct.unpack(">H", data[offset + 2:offset + 4])
        segment = data[offset:offset + 2 + length]
        if marker not in JPEG_DROP:
            out.append(segment)
        offset += 2 + length
    return b"".join(out)


def strip_icns(data):
    if data[:4] != b"icns":
        raise ValueError("not an icns file")
    entries, offset = [], 8
    while offset + 8 <= len(data):
        kind = data[offset:offset + 4]
        length, = struct.unpack(">I", data[offset + 4:offset + 8])
        body = data[offset + 8:offset + length]
        offset += length
        if kind == b"TOC ":  # optional index of entry sizes; stale once the icons change, so leave it out
            continue
        if body.startswith(PNG_SIGNATURE):
            body = strip_png(body)
        elif b"Exif" in body[:64] or b"<x:xmpmeta" in body:
            continue
        entries.append(kind + struct.pack(">I", len(body) + 8) + body)
    payload = b"".join(entries)
    return b"icns" + struct.pack(">I", len(payload) + 8) + payload


STRIPPERS = {".png": strip_png, ".jpg": strip_jpeg, ".jpeg": strip_jpeg, ".icns": strip_icns}


def strip_file(path):
    """Rewrites the file without metadata. Returns True if it changed, None if the format is not handled."""
    stripper = STRIPPERS.get(path.suffix.lower())
    if stripper is None:
        return None
    data = path.read_bytes()
    try:
        new = stripper(data)
    except (ValueError, struct.error):
        return None  # left as it is; check() reports it as not a valid image
    if new != data:
        path.write_bytes(new)
        return True
    return False


def metadata_left(path):
    """Names of metadata kinds still in the file; empty when clean or not a handled format."""
    try:
        return _metadata_left(path)
    except (ValueError, struct.error):
        return ["not a valid %s file" % path.suffix.lower()]


def _metadata_left(path):
    suffix = path.suffix.lower()
    data = path.read_bytes()
    if suffix == ".png":
        return sorted({kind.decode("latin-1") for kind, _ in png_chunks(data) if kind not in PNG_KEEP})
    if suffix in (".jpg", ".jpeg"):
        return ["jpeg app/comment segment"] if strip_jpeg(data) != data else []
    if suffix == ".icns":
        return ["icns metadata"] if strip_icns(data) != data else []
    return []
