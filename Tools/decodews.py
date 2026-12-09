# SPDX-License-Identifier: GPL-3.0-or-later
"""Reference decoder for Wavestation SR Multi Mode Setup dumps (55, 5E, 62).

    python3 Tools/decodews.py Fixtures/wavestation/multi-mode-setup-3-62.syx
    python3 Tools/decodews.py Fixtures/wavestation/multi-mode-setup-*.syx --all

Layouts are from Korg's MIDI implementation (in the owner's manual), sections 5.3 to 5.5, checked against the
captures in Fixtures/wavestation/. What the manual does not say is marked "unverified".
"""
import sys

MULTISET_SIZE = 1 + 21 + 16 * 4  # effects control channel, effects block, 16 x (enable, bank, program, level)
BLOCK_SIZE = 16 * MULTISET_SIZE  # 1376 bytes: 16 multisets


def record_offset(n):
    """Where Multiset n (0-31) starts in a `62`: a spare byte sits between the two halves, so 16 to 31 start one
    byte after 16 x 86. (Found 2026-10-31; reading them from n x 86 gave nonsense such as enable 127.)"""
    return n * MULTISET_SIZE + (1 if n >= 16 else 0)
PERFORMANCE_SIZE = 181  # 16-byte name, 21-byte effects block, parts; 50 per bank (confirmed by the 4D capture)
CODES = {
    0x55: "Multi Mode Setup", 0x5E: "Multi Mode Setup Expanded", 0x62: "Multi Mode Setup SR Expanded",
    0x51: "System Setup", 0x5C: "System Setup Expanded", 0x61: "System Setup SR Expanded",
    0x4D: "All Performance Dump",
}
# First fields of the System Setup structure, section 5.8. Names are the manual's; what the values
# mean (for example midi_mode 2) is unverified.
SYSTEM_FIELDS = ["current_multi", "current_tune", "master_tune", "effects_enable", "pitch_bend_range",
                 "velocity_response", "midi_mode", "midi_base", "num_mono_chans", "key_num_offset", "param_enable"]


def unnibble(body):
    """Each data byte is sent low 4 bits first, then high 4 bits."""
    assert len(body) % 2 == 0 and all(b < 0x10 for b in body), "not nibble data"
    return bytes(body[i] | (body[i + 1] << 4) for i in range(0, len(body), 2))


def nibble(data):
    out = bytearray()
    for b in data:
        out += bytes((b & 0x0F, b >> 4))
    return bytes(out)


def checksum(body):
    """Sum of the nibble bytes as sent, modulo 128. Confirmed against captures of 55, 5E and 62."""
    return sum(body) & 0x7F


def parse(message):
    """Returns (channel, function code, decoded data, stored checksum, checksum OK)."""
    assert message[:2] == b"\xf0\x42" and message[2] & 0xF0 == 0x30 and message[3] == 0x28 and message[-1] == 0xF7, \
        "not a Wavestation message"
    body = message[5:-2]
    # 4D carries a plain bank number (0..11) before the nibble data. The checksum does NOT cover it (checked on
    # banks 1 to 11 on 2026-10-31; bank 0 sums the same either way).
    if message[4] == 0x4D:
        return (message[2] & 0x0F) + 1, message[4], unnibble(body[1:]), message[-2], checksum(body[1:]) == message[-2]
    return (message[2] & 0x0F) + 1, message[4], unnibble(body), message[-2], checksum(body) == message[-2]


def build(channel, code, data):
    """Re-encodes decoded data. Used only to check that decode then encode reproduces a capture."""
    body = nibble(data)
    if code == 0x4D:
        raise ValueError("4D needs its bank byte; re-encode is not supported for it")
    return bytes([0xF0, 0x42, 0x30 | (channel - 1), 0x28, code]) + body + bytes([checksum(body), 0xF7])


def split_messages(blob):
    """A file may hold one message or several back to back."""
    out, start = [], 0
    while start < len(blob):
        end = blob.index(0xF7, start) + 1
        out.append(blob[start:end])
        start = end
    return out


def multiset_at(data, offset):
    block = data[offset:offset + MULTISET_SIZE]
    return {
        "fx_channel": block[0],
        "fx_block": block[1:22],
        "channels": [tuple(block[22 + 4 * i:26 + 4 * i]) for i in range(16)],  # enable, bank, program, level
    }


def describe_multiset(number, m, name=None, outputs=None):
    title = f"Multiset {number + 1:2d}" + (f"  '{name}'" if name is not None else "")
    print(f"{title}   fx control channel={m['fx_channel']}  fx block={m['fx_block'].hex(' ')}")
    for i, (enable, bank, program, level) in enumerate(m["channels"]):
        pan = f" output/pan={outputs[i]}" if outputs is not None else ""
        print(f"   ch{i + 1:2d} enable={enable:3d} bank={bank:3d} program={program:3d} level={level:3d}{pan}")


def main(paths, show_all):
    for path in paths:
        blob = open(path, "rb").read()
        for message in split_messages(blob):
            channel, code, data, stored, ok = parse(message)
            print(f"{path}: function {code:02X} ({CODES.get(code, 'other')}), global channel {channel}, "
                  f"{len(message)} bytes, {len(data)} data bytes, checksum {stored:02X} {'OK' if ok else 'WRONG'}")
            if code != 0x4D:
                print(f"  re-encode reproduces the message: {build(channel, code, data) == message}")
            if code in (0x55, 0x5E):
                # 16 multisets, then one spare byte (unverified: always seen as 00).
                assert len(data) == BLOCK_SIZE + 1, "unexpected size"
                print(f"  spare byte: {data[-1]:02X}")
                shown = range(16)
                for n in shown if show_all else range(2):
                    describe_multiset(n, multiset_at(data, n * MULTISET_SIZE))
            elif code == 0x62:
                # 16 multisets, 1 spare byte, 16 multisets, 32 names x 16, 32 outputs x 16, 1 byte at the end. The
                # spare byte between the halves is the manual's multiset_block spare; the byte at the end is
                # unlisted (unverified).
                names_at = 2 * BLOCK_SIZE + 1
                outputs_at = names_at + 32 * 16
                assert len(data) == outputs_at + 32 * 16 + 1, "unexpected size"
                print(f"  spare byte between the halves: {data[BLOCK_SIZE]:02X}   last byte: {data[-1]:02X}  (unverified)")
                for n in range(32) if show_all else (0, 16):
                    raw = data[names_at + n * 16:names_at + (n + 1) * 16]
                    name = raw.split(b"\0")[0].decode("latin-1")
                    outputs = list(data[outputs_at + n * 16:outputs_at + (n + 1) * 16])
                    describe_multiset(n, multiset_at(data, record_offset(n)), name, outputs)
            elif code in (0x51, 0x5C, 0x61):
                print(f"  data: {data.hex(' ')}")
                if code == 0x51:
                    print("  first fields (meaning of values unverified): "
                          + ", ".join(f"{n}={v}" for n, v in zip(SYSTEM_FIELDS, data)))
            elif code == 0x4D:
                print(f"  bank {message[5]}, {len(data)} data bytes = {len(data) // PERFORMANCE_SIZE} performances of {PERFORMANCE_SIZE}")
                for n in range(50) if show_all else range(3):
                    raw = data[n * PERFORMANCE_SIZE:n * PERFORMANCE_SIZE + 16]
                    name = raw.split(b"\0")[0].decode("latin-1")
                    print(f"   {n:2d} '{name}'")
            if not show_all and code in (0x55, 0x5E, 0x62, 0x4D):
                print("  (first multisets only; --all shows every one)")


if __name__ == "__main__":
    files = [a for a in sys.argv[1:] if not a.startswith("--")]
    if not files:
        sys.exit(__doc__)
    main(files, "--all" in sys.argv)
