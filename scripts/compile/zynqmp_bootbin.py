#!/usr/bin/env python3
"""zynqmp_bootbin.py - inspect a ZynqMP boot image (BOOT.BIN), or replace one of
its images (partitions) with the contents of an ELF file, leaving everything
else as it is.

    zynqmp_bootbin.py info <image>
    zynqmp_bootbin.py replace <image> <image name> <elf> -o <output>

Used to put a different BL31 (TF-A) into a boot firmware image whose other
components (FSBL, PMU firmware, U-Boot, ...) are only available as that image,
e.g. the Kria SOM boot firmware in the QSPI of a Kria Starter Kit:

    zynqmp_bootbin.py replace BOOT-k26-smk-v1.06.bin arm-trusted-firmware.elf build/.../bl31.elf -o BOOT.BIN

The layout is the one of UG1085 ("Boot Image Format") and UG1283 (bootgen): the
boot header, the image header table, image headers (which carry the image
names, as bootgen writes them: the file name of the image's source) and 64-byte
partition headers, one per partition, in one array. bootgen makes one partition
per loadable segment of an ELF, so an image can have several partitions (e.g. a
TF-A whose read-write data is a segment of its own). Only unencrypted,
unauthenticated partitions without a partition checksum can be replaced
(refused otherwise).

The new data is the ELF's allocated PROGBITS sections, from the lowest to the
highest address, gaps filled with zeros (what objcopy -O binary gives), as one
partition; the load address is the lowest section address and the execution
address the ELF entry point. It goes where the image's first partition was if
it fits before the data of the next other partition, else after the last
partition. Only the replaced image's partition header changes (lengths,
addresses, data offset, header checksum). If the image had more partitions,
they are removed: their data is zeroed, their headers leave the array (the
headers after them move up, with their next-header offsets and partition
numbers), and the image header, its partition count and the image header
table's partition count and checksum follow. The output is checked: every
other partition and the boot header are byte-identical. The output ends after
the last partition (an image read back from flash is padded with 0xff up to the
size of its flash partition).
"""
import argparse
import struct
import sys

PH_SIZE = 64
ALIGN = 64


def u32(d, off):
    return struct.unpack_from("<I", d, off)[0]


def checksum(words):
    return (~sum(words)) & 0xFFFFFFFF


def image_name(d, off):
    # bootgen stores the name as 32-bit words with the bytes of each word reversed
    raw = b"".join(d[off + 16 + 4 * i:off + 20 + 4 * i][::-1] for i in range(32))
    return raw.split(b"\0")[0].decode("ascii", "replace")


def image_headers(d):
    iht = u32(d, 0x98)
    ihs = []
    off = u32(d, iht + 12) * 4
    while off:
        ihs.append(off)
        off = u32(d, off) * 4
        if len(ihs) > 32:
            sys.exit("ERROR: image header chain does not end")
    return ihs


def parse(d):
    if d[0x24:0x28] != b"XNLX" or u32(d, 0x20) != 0xAA995566:
        sys.exit("ERROR: not a ZynqMP boot image (no XNLX header)")
    iht = u32(d, 0x98)
    parts = []
    off = u32(d, iht + 8) * 4
    while off:
        words = list(struct.unpack_from("<16I", d, off))
        parts.append({"hdr_off": off, "words": words})
        off = words[3] * 4
        if len(parts) > 32:
            sys.exit("ERROR: partition header chain does not end")
    # every partition header has the offset of its image's header (word 12)
    ihs = set(image_headers(d))
    for p in parts:
        w = p["words"]
        p["image"] = w[12] * 4 if w[12] * 4 in ihs else None
        p["name"] = image_name(d, p["image"]) if p["image"] else "?"
        p["data_off"] = w[8] * 4
        p["len"] = w[1] * 4
        p["total"] = w[2] * 4
        p["exec"] = w[4] | (w[5] << 32)
        p["load"] = w[6] | (w[7] << 32)
        p["checksum_ok"] = checksum(w[:15]) == w[15]
    return parts


def end_of_partitions(parts):
    return max(p["data_off"] + p["total"] for p in parts)


def elf_data(path):
    e = open(path, "rb").read()
    if e[:4] != b"\x7fELF" or e[4] != 2 or e[5] != 1:
        sys.exit(f"ERROR: {path} is not a 64-bit little-endian ELF")
    entry = struct.unpack_from("<Q", e, 0x18)[0]
    shoff = struct.unpack_from("<Q", e, 0x28)[0]
    shentsize, shnum = struct.unpack_from("<HH", e, 0x3A)
    secs = []
    for i in range(shnum):
        s = shoff + i * shentsize
        sh_type, sh_flags = struct.unpack_from("<IQ", e, s + 4)
        addr, off, size = struct.unpack_from("<QQQ", e, s + 0x10)
        if sh_type == 1 and sh_flags & 2 and size:  # PROGBITS, SHF_ALLOC
            secs.append((addr, off, size))
    if not secs:
        sys.exit(f"ERROR: {path} has no allocated PROGBITS sections")
    lo = min(a for a, _, _ in secs)
    hi = max(a + s for a, _, s in secs)
    data = bytearray(hi - lo)
    for a, o, s in secs:
        data[a - lo:a - lo + s] = e[o:o + s]
    return bytes(data), lo, entry


def cmd_info(args):
    d = open(args.image, "rb").read()
    print(f"FSBL exec 0x{u32(d, 0x2C):x}, PMU firmware 0x{u32(d, 0x34):x} bytes, "
          f"FSBL 0x{u32(d, 0x3C):x} bytes, key source 0x{u32(d, 0x28):x}")
    parts = parse(d)
    for i, p in enumerate(parts):
        w = p["words"]
        group = [q for q in parts if p["image"] and q["image"] == p["image"]]
        name = p["name"] + (f" ({group.index(p) + 1}/{len(group)})" if len(group) > 1 else "")
        print(f"{i}: {name:<14} data 0x{p['data_off']:08x} len 0x{p['len']:08x} "
              f"load 0x{p['load']:x} exec 0x{p['exec']:x} attr 0x{w[9]:08x} "
              f"header checksum {'ok' if p['checksum_ok'] else 'BAD'}")
    print(f"partitions end at 0x{end_of_partitions(parts):x} (file 0x{len(d):x})")


def cmd_replace(args):
    orig = open(args.image, "rb").read()
    parts = parse(orig)
    d = bytearray(orig[:end_of_partitions(parts)])
    iht = u32(orig, 0x98)

    # the image's partitions: consecutive headers, as many as the first one's section count
    group = [i for i, p in enumerate(parts) if p["name"] == args.name]
    if not group or len({parts[i]["image"] for i in group}) != 1:
        sys.exit(f"ERROR: {len({parts[i]['image'] for i in group})} images named {args.name!r} "
                 f"({', '.join(sorted({p['name'] for p in parts}))})")
    first, rest = group[0], group[1:]
    if group != list(range(first, first + len(group))) or parts[first]["words"][10] != len(group):
        sys.exit(f"ERROR: the partitions of {args.name!r} are not the consecutive ones its first header counts")
    for i in group:
        w = parts[i]["words"]
        if w[0] != w[1] or w[1] != w[2] or w[11] or w[13] or u32(orig, 0x28):
            sys.exit("ERROR: the partition is encrypted, authenticated or has a checksum")
    p = parts[first]
    ph_base = parts[0]["hdr_off"]
    array_end = ph_base + PH_SIZE * len(parts)
    if rest:
        if any(q["hdr_off"] != ph_base + PH_SIZE * i for i, q in enumerate(parts)):
            sys.exit("ERROR: the partition headers are not one array")
        if array_end + PH_SIZE > min(q["data_off"] for q in parts):
            sys.exit("ERROR: partition data right after the partition header array")
        if u32(orig, iht + 4) != len(parts) or checksum(struct.unpack_from("<15I", orig, iht)) != u32(orig, iht + 60):
            sys.exit("ERROR: unexpected image header table (partition count or checksum)")

    new, load, entry = elf_data(args.elf)
    padded = new + b"\0" * (-len(new) % ALIGN)
    if load != p["load"] or entry != p["exec"]:
        print(f"note: load/exec 0x{p['load']:x}/0x{p['exec']:x} -> 0x{load:x}/0x{entry:x}")
    for i in rest:
        q = parts[i]
        d[q["data_off"]:q["data_off"] + q["total"]] = b"\0" * q["total"]
        print(f"note: removing the image's partition {i} (load 0x{q['load']:x}, 0x{q['len']:x} bytes)")

    others = [q["data_off"] for i, q in enumerate(parts) if i not in group and q["data_off"] > p["data_off"]]
    if not others or p["data_off"] + len(padded) <= min(others):
        data_off = p["data_off"]
        slot_end = min(others) if others else max(len(d), data_off + len(padded))
        d[data_off:slot_end] = padded + b"\0" * (slot_end - data_off - len(padded))
        where = "in place"
    else:
        data_off = len(d) + (-len(d) % ALIGN)
        d += b"\0" * (data_off - len(d)) + padded
        d[p["data_off"]:p["data_off"] + p["total"]] = b"\0" * p["total"]
        where = f"appended at 0x{data_off:x}"

    # partition headers: the image's first one gets the new data, its other ones go
    keep = [i for i in range(len(parts)) if i not in rest]
    hdr = {i: (ph_base + PH_SIZE * k if rest else parts[i]["hdr_off"]) for k, i in enumerate(keep)}
    numbered = all(q["words"][14] == i for i, q in enumerate(parts))
    new_words = {}
    for k, i in enumerate(keep):
        w = list(parts[i]["words"])
        if rest:
            w[3] = hdr[keep[k + 1]] // 4 if k + 1 < len(keep) else 0
            if numbered:
                w[14] = k
        if i == first:
            w[0] = w[1] = w[2] = len(padded) // 4
            w[4], w[5] = entry & 0xFFFFFFFF, entry >> 32
            w[6], w[7] = load & 0xFFFFFFFF, load >> 32
            w[8] = data_off // 4
            w[10] = 1
        w[15] = checksum(w[:15])
        new_words[i] = w
        struct.pack_into("<16I", d, hdr[i], *w)
    if rest:
        # what followed the array (bootgen: an all-zero header) moves up too; 0xff after it
        new_end = ph_base + PH_SIZE * len(keep)
        d[new_end:array_end + PH_SIZE] = orig[array_end:array_end + PH_SIZE] + b"\xff" * (array_end - new_end)
        for ih in image_headers(orig):
            w = list(struct.unpack_from("<4I", orig, ih))
            i = [j for j, q in enumerate(parts) if q["hdr_off"] == w[1] * 4]
            if len(i) != 1 or i[0] in rest:
                sys.exit(f"ERROR: the image header at 0x{ih:x} does not point to an image's first partition")
            w[1] = hdr[i[0]] // 4
            if i[0] == first:
                w[3] = 1
            struct.pack_into("<4I", d, ih, *w)
        t = list(struct.unpack_from("<16I", orig, iht))
        t[1] = len(keep)
        t[15] = checksum(t[:15])
        struct.pack_into("<16I", d, iht, *t)
    d = d[:max(w[8] * 4 + w[2] * 4 for w in new_words.values())]

    # check: re-parse, compare everything else with the original
    out_parts = parse(d)
    if len(out_parts) != len(keep):
        sys.exit("ERROR: wrong number of partitions in the output")
    for q, i in zip(out_parts, keep):
        o = parts[i]
        if not q["checksum_ok"] or q["name"] != o["name"]:
            sys.exit(f"ERROR: header of {o['name']} is wrong (checksum or name)")
        if i == first:
            if d[q["data_off"]:q["data_off"] + q["len"]] != padded:
                sys.exit("ERROR: the new partition data reads back different")
            continue
        changed = [n for n in range(16) if q["words"][n] != o["words"][n] and not (rest and n in (3, 14, 15))]
        if changed or d[q["data_off"]:q["data_off"] + q["total"]] != orig[o["data_off"]:o["data_off"] + o["total"]]:
            sys.exit(f"ERROR: partition {o['name']} changed")
    if d[:iht] != orig[:iht]:
        sys.exit("ERROR: the boot header changed")
    if not rest and d[:p["hdr_off"]] != orig[:p["hdr_off"]]:
        sys.exit("ERROR: the headers before the replaced partition header changed")

    open(args.output, "wb").write(d)
    print(f"{args.name}: 0x{sum(parts[i]['len'] for i in group):x} bytes in {len(group)} partition(s) -> "
          f"0x{len(padded):x} bytes in 1 ({where}), load 0x{load:x}, exec 0x{entry:x}; "
          f"{args.output}: 0x{len(d):x} bytes")


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    sub = ap.add_subparsers(dest="cmd", required=True)
    a = sub.add_parser("info")
    a.add_argument("image")
    a.set_defaults(func=cmd_info)
    a = sub.add_parser("replace")
    a.add_argument("image")
    a.add_argument("name")
    a.add_argument("elf")
    a.add_argument("-o", "--output", required=True)
    a.set_defaults(func=cmd_replace)
    args = ap.parse_args()
    args.func(args)


if __name__ == "__main__":
    main()
