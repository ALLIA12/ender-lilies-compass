"""Unreal .locres (localized strings) reader, versions 0-3."""
import struct

MAGIC = bytes.fromhex('0e147475674a03fc4a15909dc3377f1b')


def parse_locres(d):
    p = 0

    def i32():
        nonlocal p
        v, = struct.unpack_from('<i', d, p); p += 4
        return v

    def fstr():
        nonlocal p
        n = i32()
        if n == 0:
            return ''
        if n < 0:
            s = d[p:p - 2 * n].decode('utf-16-le', 'replace'); p += -2 * n
        else:
            s = d[p:p + n].decode('utf-8', 'replace'); p += n
        return s.rstrip('\0')

    assert d[:16] == MAGIC, 'not a locres file'
    ver = d[16]
    p = 17
    arr_off, = struct.unpack_from('<q', d, p); p += 8
    if ver >= 2:
        i32()
    back, p = p, arr_off
    strings = []
    for _ in range(i32()):
        strings.append(fstr())
        if ver >= 2:
            i32()
    p = back
    out = {}
    for _ in range(i32()):
        if ver >= 2:
            i32()
        ns = fstr()
        for _ in range(i32()):
            if ver >= 2:
                i32()
            key = fstr()
            i32()
            out[(ns, key)] = strings[i32()]
    return out
