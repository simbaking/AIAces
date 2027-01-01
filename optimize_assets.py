#!/usr/bin/env python3
"""Optimize Ace's static card PNGs, remove unused assets, build cards-pack.bin, and pre-gzip."""

import gzip
import json
import os
import shutil
import struct
import subprocess
import tempfile
import zlib
from collections import Counter
from pathlib import Path

BASE_DIR = Path(__file__).resolve().parent
PUBLIC_DIR = BASE_DIR / "public"
CARDS_DIR = PUBLIC_DIR / "images" / "cards"
PACK_PATH = PUBLIC_DIR / "images" / "cards-pack.bin"

USED_SUITS = ("clubs", "diamonds", "hearts", "spades")
USED_RANKS = (
    "ace", "2", "3", "4", "5", "6", "7", "8", "9", "10", "jack", "queen", "king"
)
USED_CARD_FILES = {f"{r}_of_{s}.png" for s in USED_SUITS for r in USED_RANKS} | {
    "red_joker.png"
}

COMPRESSIBLE_FILES = [
    PUBLIC_DIR / "index.html",
    PUBLIC_DIR / "css" / "style.css",
    PUBLIC_DIR / "js" / "app2.js",
    CARDS_DIR / "card-back.svg",
    PACK_PATH,
]


def read_png_rgba(path: Path):
    data = path.read_bytes()
    if data[:8] != b"\x89PNG\r\n\x1a\n":
        raise ValueError(f"Not a PNG file: {path}")
    pos = 8
    idat = bytearray()
    w = h = bit_depth = color_type = 0
    while pos < len(data):
        length, ctype = struct.unpack(">I4s", data[pos : pos + 8])
        chunk = data[pos + 8 : pos + 8 + length]
        pos += 12 + length
        if ctype == b"IHDR":
            w, h, bit_depth, color_type, comp, flt, interlace = struct.unpack(
                ">IIBBBBB", chunk
            )
            if interlace != 0:
                raise ValueError(f"Interlaced PNG unsupported: {path}")
        elif ctype == b"IDAT":
            idat.extend(chunk)
        elif ctype == b"IEND":
            break

    if bit_depth != 8 or color_type not in (2, 3, 6):
        return None  # Already specialized or indexed format we leave alone

    if color_type == 3:
        return None  # Already palette-indexed

    raw = zlib.decompress(bytes(idat))
    bpp = 4 if color_type == 6 else 3
    stride = w * bpp
    prev = bytearray(stride)
    rgba = []
    p = 0
    for _ in range(h):
        flt_type = raw[p]
        p += 1
        row = bytearray(raw[p : p + stride])
        p += stride
        if flt_type == 1:
            for i in range(bpp, stride):
                row[i] = (row[i] + row[i - bpp]) & 0xFF
        elif flt_type == 2:
            for i in range(stride):
                row[i] = (row[i] + prev[i]) & 0xFF
        elif flt_type == 3:
            for i in range(stride):
                a = row[i - bpp] if i >= bpp else 0
                row[i] = (row[i] + ((a + prev[i]) >> 1)) & 0xFF
        elif flt_type == 4:
            for i in range(stride):
                a = row[i - bpp] if i >= bpp else 0
                b = prev[i]
                c = prev[i - bpp] if i >= bpp else 0
                pa = abs(b - c)
                pb = abs(a - c)
                pc = abs(a + b - 2 * c)
                pr = a if (pa <= pb and pa <= pc) else (b if pb <= pc else c)
                row[i] = (row[i] + pr) & 0xFF
        prev = row
        if color_type == 6:
            for i in range(0, stride, 4):
                al = row[i + 3]
                if al == 0:
                    rgba.append((255, 255, 255, 0))
                else:
                    rgba.append(
                        (
                            row[i] & 0xFE,
                            row[i + 1] & 0xFE,
                            row[i + 2] & 0xFE,
                            255 if al >= 252 else ((al & 0xF8) | 7),
                        )
                    )
        else:
            for i in range(0, stride, 3):
                rgba.append((row[i] & 0xFE, row[i + 1] & 0xFE, row[i + 2] & 0xFE, 255))
    return w, h, rgba


def png_chunk(ctype: bytes, data: bytes) -> bytes:
    return (
        struct.pack(">I", len(data))
        + ctype
        + data
        + struct.pack(">I", zlib.crc32(ctype + data) & 0xFFFFFFFF)
    )


def encode_indexed_png(w: int, h: int, rgba: list) -> bytes:
    counts = Counter(rgba)
    if len(counts) <= 256:
        palette = sorted(counts.keys(), key=lambda c: (c[3] == 255, c))
    else:
        buckets = {}
        for col, cnt in counts.most_common():
            key = (col[0] >> 2, col[1] >> 2, col[2] >> 2, col[3] >> 4)
            entry = buckets.get(key)
            if entry is None:
                buckets[key] = [col, cnt]
            else:
                entry[1] += cnt
        top = [v[0] for v in sorted(buckets.values(), key=lambda x: -x[1])[:256]]
        palette = sorted(top, key=lambda c: (c[3] == 255, c))

    cache = {}
    for col in counts:
        if col in palette:
            continue
        r, g, b, a = col
        best_i = 0
        best_d = 10**9
        for idx, pcol in enumerate(palette):
            dr = r - pcol[0]
            dg = g - pcol[1]
            db = b - pcol[2]
            da = (a - pcol[3]) * 2
            d = dr * dr + dg * dg + db * db + da * da
            if d < best_d:
                best_d = d
                best_i = idx
                if d == 0:
                    break
        cache[col] = best_i
    for idx, pcol in enumerate(palette):
        cache[pcol] = idx

    plte = b"".join(struct.pack("BBB", c[0], c[1], c[2]) for c in palette)
    trns_vals = [c[3] for c in palette]
    while trns_vals and trns_vals[-1] == 255:
        trns_vals.pop()
    trns = bytes(trns_vals)

    scan = bytearray()
    for y in range(h):
        scan.append(0)
        base = y * w
        for x in range(w):
            scan.append(cache[rgba[base + x]])

    out = bytearray(b"\x89PNG\r\n\x1a\n")
    out += png_chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 3, 0, 0, 0))
    out += png_chunk(b"PLTE", plte)
    if trns:
        out += png_chunk(b"tRNS", trns)
    out += png_chunk(b"IDAT", zlib.compress(bytes(scan), 9))
    out += png_chunk(b"IEND", b"")
    return bytes(out)


def get_png_height(path: Path) -> int:
    with path.open("rb") as f:
        header = f.read(24)
    if header[:8] != b"\x89PNG\r\n\x1a\n":
        raise ValueError(f"Invalid PNG header: {path}")
    return struct.unpack(">I", header[20:24])[0]


def remove_unused_cards():
    removed = []
    for entry in sorted(CARDS_DIR.iterdir()):
        if not entry.is_file():
            continue
        if entry.suffix == ".png" and entry.name not in USED_CARD_FILES:
            size = entry.stat().st_size
            entry.unlink()
            removed.append((entry.name, size))
    if removed:
        total = sum(s for _, s in removed)
        print(f"Removed {len(removed)} unused PNG files ({total / 1024:.1f} KB):")
        for name, size in removed:
            print(f"  - {name} ({size / 1024:.1f} KB)")
    else:
        print("No unused PNG files found.")


def optimize_cards():
    has_sips = shutil.which("sips") is not None
    before_total = 0
    after_total = 0
    with tempfile.TemporaryDirectory(prefix="aces_cards_") as tmpdir:
        tmp = Path(tmpdir)
        for name in sorted(USED_CARD_FILES):
            src = CARDS_DIR / name
            if not src.exists():
                raise FileNotFoundError(f"Missing required card PNG: {src}")
            orig_size = src.stat().st_size
            before_total += orig_size

            work = tmp / name
            shutil.copy2(src, work)

            if has_sips and get_png_height(work) > 320:
                subprocess.run(
                    ["sips", "-Z", "320", str(work)],
                    check=True,
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL,
                )

            decoded = read_png_rgba(work)
            if decoded is not None:
                w, h, rgba = decoded
                indexed_bytes = encode_indexed_png(w, h, rgba)
                candidate = indexed_bytes if len(indexed_bytes) < work.stat().st_size else work.read_bytes()
            else:
                candidate = work.read_bytes()

            if len(candidate) < orig_size:
                src.write_bytes(candidate)
            final_size = src.stat().st_size
            after_total += final_size

    print(
        f"Optimized {len(USED_CARD_FILES)} card PNGs: "
        f"{before_total / 1024:.1f} KB -> {after_total / 1024:.1f} KB "
        f"({100.0 * (1 - after_total / before_total):.1f}% smaller)"
    )


def build_pack():
    manifest = {}
    payload = bytearray()
    for name in sorted(USED_CARD_FILES):
        src = CARDS_DIR / name
        raw = src.read_bytes()
        if raw[:8] != b"\x89PNG\r\n\x1a\n":
            raise ValueError(f"Invalid PNG in pack: {src}")
        uri = f"/images/cards/{name}"
        manifest[uri] = [len(payload), len(raw)]
        payload.extend(raw)

    header_bytes = json.dumps(manifest, separators=(",", ":")).encode("utf-8")
    pack_bytes = struct.pack(">I", len(header_bytes)) + header_bytes + bytes(payload)
    PACK_PATH.write_bytes(pack_bytes)
    print(f"Wrote {PACK_PATH.relative_to(BASE_DIR)} ({len(pack_bytes) / 1024:.1f} KB, {len(manifest)} cards)")


def pregzip_assets():
    for path in COMPRESSIBLE_FILES:
        if not path.exists():
            continue
        raw = path.read_bytes()
        gz_path = Path(str(path) + ".gz")
        gz_bytes = gzip.compress(raw, compresslevel=9, mtime=0)
        if len(gz_bytes) < len(raw):
            gz_path.write_bytes(gz_bytes)
            print(
                f"Pre-gzipped {path.relative_to(BASE_DIR)}: "
                f"{len(raw) / 1024:.1f} KB -> {len(gz_bytes) / 1024:.1f} KB"
            )
        else:
            if gz_path.exists():
                gz_path.unlink()
            print(
                f"Skipped gzip for {path.relative_to(BASE_DIR)} "
                f"(compressed {len(gz_bytes) / 1024:.1f} KB >= raw {len(raw) / 1024:.1f} KB)"
            )


def main():
    remove_unused_cards()
    optimize_cards()
    build_pack()
    pregzip_assets()


if __name__ == "__main__":
    main()
