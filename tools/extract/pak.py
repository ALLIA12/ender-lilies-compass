"""Minimal read-only UE 4.26 .pak (v10/v11) reader, unencrypted, zlib/none."""
import struct, zlib

MAGIC = 0x5A6F12E1


class Pak:
    def __init__(self, path):
        self.path = path
        with open(path, "rb") as f:
            f.seek(0, 2); size = f.tell()
            f.seek(size - 221); foot = f.read(221)
        guid, enc_idx, magic, ver, idx_off, idx_size = struct.unpack_from("<16sBIIqq", foot, 0)
        assert magic == MAGIC, hex(magic)
        assert not enc_idx, "encrypted index"
        assert ver >= 10, ver
        self.methods = [foot[61 + i * 32: 61 + (i + 1) * 32].rstrip(b"\0").decode() for i in range(5)]
        with open(path, "rb") as f:
            f.seek(idx_off); idx = f.read(idx_size)
            p = 0

            def fs(buf, q):
                n, = struct.unpack_from("<i", buf, q); q += 4
                if n < 0:
                    return buf[q:q - 2 * n].decode("utf-16-le").rstrip("\0"), q - 2 * n
                return buf[q:q + n].decode("utf-8", "replace").rstrip("\0"), q + n

            self.mount, p = fs(idx, p)
            n_entries, seed = struct.unpack_from("<iQ", idx, p); p += 12
            has_phi, = struct.unpack_from("<I", idx, p); p += 4
            if has_phi:
                p += 8 + 8 + 20
            has_fdi, = struct.unpack_from("<I", idx, p); p += 4
            assert has_fdi
            fdi_off, fdi_size = struct.unpack_from("<qq", idx, p); p += 16 + 20
            enc_size, = struct.unpack_from("<i", idx, p); p += 4
            self.encoded = idx[p:p + enc_size]
            f.seek(fdi_off); fdi = f.read(fdi_size)
        q = 0
        ndirs, = struct.unpack_from("<i", fdi, q); q += 4
        self.files = {}
        for _ in range(ndirs):
            d, q = fs(fdi, q)
            nf, = struct.unpack_from("<i", fdi, q); q += 4
            for _ in range(nf):
                fn, q = fs(fdi, q)
                loc, = struct.unpack_from("<i", fdi, q); q += 4
                self.files[self.mount + d + fn] = loc

    def _decode(self, loc):
        b = self.encoded; p = loc
        v, = struct.unpack_from("<I", b, p); p += 4
        bs = v & 0x3F
        nblocks = (v >> 6) & 0xFFFF
        encrypted = (v >> 22) & 1
        method = (v >> 23) & 0x3F
        if bs == 0x3F:
            bs, = struct.unpack_from("<I", b, p); p += 4
        else:
            bs <<= 11

        def rd(fits32):
            nonlocal p
            if fits32:
                x, = struct.unpack_from("<I", b, p); p += 4
            else:
                x, = struct.unpack_from("<Q", b, p); p += 8
            return x

        offset = rd((v >> 31) & 1)
        usize = rd((v >> 29) & 1)
        size = rd((v >> 30) & 1) if method else usize
        blocks = []
        if method and nblocks:
            hdr = 8 + 8 + 8 + 4 + 20 + 4 + nblocks * 16 + 1 + 4
            if nblocks == 1 and not encrypted:
                blocks = [(hdr, hdr + size)]
            else:
                cur = hdr
                for _ in range(nblocks):
                    s, = struct.unpack_from("<I", b, p); p += 4
                    blocks.append((cur, cur + s))
                    cur += (s + 15) & ~15 if encrypted else s
        assert not encrypted
        return offset, size, usize, method, blocks

    def read(self, name):
        offset, size, usize, method, blocks = self._decode(self.files[name])
        with open(self.path, "rb") as f:
            if not method:
                f.seek(offset + 53)
                return f.read(usize)
            out = bytearray()
            for s, e in blocks:
                f.seek(offset + s)
                out += zlib.decompress(f.read(e - s))
            return bytes(out)
