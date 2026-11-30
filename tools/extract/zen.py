"""Minimal UE 4.26 zen (IoStore) package parser: name map + export map."""
import struct


def fname(names, idx, number):
    s = names[idx]
    return s if number == 0 else f"{s}_{number - 1}"


class ZenPackage:
    def __init__(self, data):
        self.data = data
        (n_idx, n_num, s_idx, s_num, self.flags, self.header_size,
         nm_off, nm_size, nh_off, nh_size, im_off, em_off, eb_off, gd_off, gd_size, _pad) = \
            struct.unpack_from("<IIIIIIiiiiiiiiii", data, 0)
        # name map
        count = nh_size // 8 - 1
        self.names = []
        p = nm_off
        for _ in range(count):
            b0, b1 = data[p], data[p + 1]
            utf16 = b0 & 0x80
            ln = ((b0 & 0x7F) << 8) | b1
            p += 2
            if utf16:
                self.names.append(data[p:p + ln * 2].decode("utf-16-le", "replace")); p += ln * 2
            else:
                self.names.append(data[p:p + ln].decode("latin-1")); p += ln
        self.name = fname(self.names, n_idx & 0x3FFFFFFF, n_num)
        # import map
        self.imports = [struct.unpack_from("<Q", data, im_off + i * 8)[0] for i in range((em_off - im_off) // 8)]
        # export map (72 bytes each)
        self.exports = []
        for i in range((eb_off - em_off) // 72):
            o = em_off + i * 72
            (ser_off, ser_size, on_idx, on_num, outer, cls, sup, tmpl, gimp, oflags, filt) = \
                struct.unpack_from("<QQIIQQQQQIB", data, o)
            self.exports.append(dict(
                name=fname(self.names, on_idx & 0x3FFFFFFF, on_num),
                serial_offset=ser_off, serial_size=ser_size,
                outer=outer, cls=cls, template=tmpl, flags=oflags))
        # exports are laid out after the header in export-bundle order; compute absolute offsets
        self.data_start = gd_off + gd_size
        self._compute_offsets(eb_off, gd_off)

    def _compute_offsets(self, eb_off, gd_off):
        # FExportBundleHeader {u32 FirstEntryIndex, u32 EntryCount}; FExportBundleEntry {u32 LocalExportIndex, u32 CommandType}
        # 4.26: bundle count is not stored directly; headers come first, then entries. Use serial order instead:
        # the cooked serial offsets are relative to the legacy header; data after header_size is exports in bundle order.
        d = self.data
        p = eb_off
        # read headers until the entries begin: header count determined by first header's FirstEntryIndex==0 and total entries
        headers = []
        total_entries = None
        while True:
            first, cnt = struct.unpack_from("<II", d, p)
            headers.append((first, cnt))
            p += 8
            s = sum(c for _, c in headers)
            # entries region would span s*8 bytes; stop when it ends exactly at graph data
            if p + s * 8 == gd_off:
                total_entries = s
                break
            if p >= gd_off:
                headers = None
                break
        cur = self.data_start
        if headers is None:
            return
        for first, cnt in headers:
            for e in range(first, first + cnt):
                idx, cmd = struct.unpack_from("<II", d, p + e * 8)
                if cmd == 1:  # Serialize
                    ex = self.exports[idx]
                    ex["abs_offset"] = cur
                    cur += ex["serial_size"]

    def export_data(self, ex):
        o = ex.get("abs_offset")
        return None if o is None else self.data[o:o + ex["serial_size"]]
