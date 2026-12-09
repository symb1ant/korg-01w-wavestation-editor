# SPDX-License-Identifier: GPL-3.0-or-later
import sys

def unpack(midi):
    out = []
    for i in range(0, len(midi), 8):
        grp = midi[i:i + 8]
        hi = grp[0]
        for j, b in enumerate(grp[1:]):
            out.append(b | (((hi >> j) & 1) << 7))
    return bytes(out)

def s8(v):
    return v - 256 if v > 127 else v

STATUS = {0: "OFF", 1: "INT", 2: "EXT", 3: "BOTH"}
PAN = {0x0B: "C", 0x0C: "C+D", 0x0D: "D", 0x0E: "ALL", 0x0F: "PRG"}

def pan(v):
    if v <= 0x0A:
        return f"A{10 - v}:B{v}"
    return PAN.get(v, hex(v))

def prog(v):
    if v <= 0x63:
        return f"A/C{v:02d}"
    if v <= 0xC7:
        return f"B/D{v - 100:02d}"
    return hex(v)

def track_defaults(b, t):
    o = 77 + t * 11
    return b[o] == 0 and b[o + 1] == 127 and b[o + 2] == 0 and b[o + 3] == 0 and b[o + 4] == 5 and b[16 + t] == 3 and b[t] == t

def main(path, show_all=False):
    d = open(path, "rb").read()
    assert d[0] == 0xF0 and d[1] == 0x42 and d[3] == 0x2B and d[-1] == 0xF7, "not an 01/W dump"
    print(f"bytes={len(d)} global_ch={(d[2] & 0x0F) + 1} func={d[4]:02X} b5={d[5]:02X}")
    size = d[6] | (d[7] << 7)
    print(f"seq data size field={size} (steps={size * 4})")
    data = unpack(d[8:-1])
    print(f"unpacked={len(data)} expected control=3462 + seq={size * 4 * 4}")
    for s in range(10):
        b = data[s * 272:(s + 1) * 272]
        name = bytes(b[37:47]).decode("ascii", "replace")
        tracks = []
        for t in range(16):
            o = 77 + t * 11
            tr = b[o:o + 11]
            st = b[16 + t]
            tracks.append(
                f"  T{t + 1:02d} ch={b[t] + 1:2d} status={STATUS[st & 3]}{'/mute' if st & 4 else ''} "
                f"prog={prog(tr[0])} lvl={tr[1]} trans={s8(tr[2])} det={s8(tr[3])} pan={pan(tr[4])} "
                f"key={tr[5]}-{tr[6]} vel={tr[7]}-{tr[8]} filt={tr[9]:04b} midich={tr[10] + 1}"
            )
        fx = b[48:77]
        print(f"Song{s} name='{name}' beat={b[32]:02X} tempo={b[33]} next={b[36]} "
              f"fx1type={fx[0]} fx2type={fx[1]} io={fx[8]:08b} fx1={list(fx[9:17])} fx2={list(fx[19:27])}")
        if show_all or fx[0] or fx[1] or not all(track_defaults(b, t) for t in range(16)):
            print("\n".join(tracks))

if __name__ == "__main__":
    args = [a for a in sys.argv[1:] if a != "--all"]
    if len(args) != 1:
        sys.exit("usage: decode01w.py [--all] dump.syx")
    main(args[0], "--all" in sys.argv[1:])
