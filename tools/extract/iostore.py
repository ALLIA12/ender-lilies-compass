"""Minimal read-only UE 4.26 IoStore (.utoc/.ucas) reader. Zlib-compressed, unencrypted containers only."""
import struct, zlib, os


class IoStore:
    def __init__(self, utoc_path):
        self.utoc_path = utoc_path
        self.ucas_path = utoc_path[:-5] + ".ucas"
        with open(utoc_path, "rb") as f:
            d = f.read()
        assert d[:16] == b"-==--==--==--==-", "bad magic"
        (ver, hdr_size, n_entries, n_blocks, block_entry_size, n_methods, method_len,
         self.block_size, dir_index_size) = struct.unpack_from("<B3xIIIIIIII", d, 16)
        flags = d[0x50]
        assert not (flags & 2), "encrypted container"
        p = hdr_size
        self.chunk_ids = [d[p + i * 12: p + i * 12 + 12] for i in range(n_entries)]
        p += n_entries * 12
        self.offlen = []
        for i in range(n_entries):
            b = d[p + i * 10: p + i * 10 + 10]
            self.offlen.append((int.from_bytes(b[0:5], "big"), int.from_bytes(b[5:10], "big")))
        p += n_entries * 10
        self.blocks = []
        for i in range(n_blocks):
            b = d[p + i * 12: p + i * 12 + 12]
            self.blocks.append((int.from_bytes(b[0:5], "little"), int.from_bytes(b[5:8], "little"),
                                int.from_bytes(b[8:11], "little"), b[11]))
        p += n_blocks * block_entry_size
        self.methods = [d[p + i * method_len: p + (i + 1) * method_len].rstrip(b"\0").decode() for i in range(n_methods)]
        p += n_methods * method_len
        if flags & 4:  # signed
            hsz, = struct.unpack_from("<i", d, p)
            p += 4 + hsz * 2 + n_blocks * 20
        self.files = self._read_dir_index(d[p:p + dir_index_size]) if dir_index_size else {}

    def _read_dir_index(self, d):
        p = 0

        def fstring():
            nonlocal p
            n, = struct.unpack_from("<i", d, p); p += 4
            if n == 0:
                return ""
            if n < 0:
                s = d[p:p - n * 2].decode("utf-16-le"); p += -n * 2
            else:
                s = d[p:p + n].decode("utf-8", "replace"); p += n
            return s.rstrip("\0")

        mount = fstring()
        n, = struct.unpack_from("<i", d, p); p += 4
        dirs = [struct.unpack_from("<IIII", d, p + i * 16) for i in range(n)]; p += n * 16
        n, = struct.unpack_from("<i", d, p); p += 4
        files = [struct.unpack_from("<III", d, p + i * 12) for i in range(n)]; p += n * 12
        n, = struct.unpack_from("<i", d, p); p += 4
        strings = [fstring() for _ in range(n)]
        NONE = 0xFFFFFFFF
        out = {}

        def walk(di, path):
            name, first_child, next_sib, first_file = dirs[di]
            if name != NONE:
                path = path + strings[name] + "/"
            f = first_file
            while f != NONE:
                fname, nxt, user = files[f]
                out[mount + path + strings[fname]] = user
                f = nxt
            c = first_child
            while c != NONE:
                walk(c, path)
                c = dirs[c][2]

        walk(0, "")
        return out

    def read_chunk(self, idx):
        off, ln = self.offlen[idx]
        first = off // self.block_size
        last = (off + ln - 1) // self.block_size
        out = bytearray()
        with open(self.ucas_path, "rb") as f:
            for bi in range(first, last + 1):
                boff, csize, usize, m = self.blocks[bi]
                f.seek(boff)
                raw = f.read((csize + 15) & ~15)[:csize]
                if m == 0:
                    out += raw[:usize]
                else:
                    meth = self.methods[m - 1].lower()
                    assert meth == "zlib", meth
                    out += zlib.decompress(raw)
        start = off - first * self.block_size
        return bytes(out[start:start + ln])

    def read_file(self, path):
        return self.read_chunk(self.files[path])
