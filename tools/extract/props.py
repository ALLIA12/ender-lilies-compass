"""Tagged (versioned) UE 4.26 property decoder for zen package export data."""
import struct

NATIVE_STRUCTS = {
    "Vector": ("<fff", 12), "Rotator": ("<fff", 12), "Vector2D": ("<ff", 8), "IntPoint": ("<ii", 8),
    "Quat": ("<ffff", 16), "LinearColor": ("<ffff", 16), "Color": ("<BBBB", 4), "Vector4": ("<ffff", 16),
    "IntVector": ("<iii", 12),
}


class Reader:
    def __init__(self, pkg, data, pos=0, end=None):
        self.pkg, self.d, self.p = pkg, data, pos
        self.end = len(data) if end is None else end

    def u8(self):
        v = self.d[self.p]; self.p += 1; return v

    def i32(self):
        v, = struct.unpack_from("<i", self.d, self.p); self.p += 4; return v

    def u32(self):
        v, = struct.unpack_from("<I", self.d, self.p); self.p += 4; return v

    def f32(self):
        v, = struct.unpack_from("<f", self.d, self.p); self.p += 4; return v

    def name(self):
        idx, num = struct.unpack_from("<II", self.d, self.p); self.p += 8
        s = self.pkg.names[idx]
        return s if num == 0 else f"{s}_{num - 1}"

    def fstring(self):
        n = self.i32()
        if n == 0:
            return ""
        if n < 0:
            s = self.d[self.p:self.p - n * 2].decode("utf-16-le"); self.p += -n * 2
        else:
            s = self.d[self.p:self.p + n].decode("utf-8", "replace"); self.p += n
        return s.rstrip("\0")

    def guid(self):
        g = self.d[self.p:self.p + 16]; self.p += 16; return g


def read_text(r, end):
    try:
        flags = r.u32(); ht = struct.unpack("<b", bytes([r.u8()]))[0]
        if ht == -1:
            has = r.u32()
            return {"invariant": r.fstring()} if has else {"text": None}
        if ht == 0:
            return {"ns": r.fstring(), "key": r.fstring(), "src": r.fstring()}
        if ht == 11:
            return {"table": r.name(), "key": r.fstring()}
    except Exception:
        pass
    r.p = end
    return {"text": "?"}


def read_value(r, typ, size, tag, in_container=False):
    start = r.p
    end = start + size if size is not None else None
    if typ == "BoolProperty":
        return bool(r.u8()) if in_container else tag.get("bool")
    if typ == "IntProperty":
        return r.i32()
    if typ == "UInt32Property":
        return r.u32()
    if typ == "Int64Property" or typ == "UInt64Property":
        v = struct.unpack_from("<q", r.d, r.p)[0]; r.p += 8; return v
    if typ == "FloatProperty":
        return r.f32()
    if typ == "NameProperty":
        return r.name()
    if typ == "StrProperty":
        return r.fstring()
    if typ == "TextProperty":
        return read_text(r, end)
    if typ in ("ObjectProperty", "ClassProperty", "WeakObjectProperty", "InterfaceProperty"):
        return {"obj": r.i32()}
    if typ in ("SoftObjectProperty", "SoftClassProperty"):
        return {"soft": r.name(), "sub": r.fstring()}
    if typ == "EnumProperty":
        return r.name()
    if typ == "ByteProperty":
        if tag.get("enum", "None") != "None" or (size == 8 and not in_container):
            return r.name()
        return r.u8()
    if typ == "StructProperty":
        return read_struct(r, tag.get("struct"), end)
    if typ in ("ArrayProperty", "SetProperty"):
        inner = tag["inner"]
        if typ == "SetProperty":
            r.i32()  # num to remove
        n = r.i32()
        if inner == "StructProperty":
            # inner tag follows
            itag = read_tag(r)
            return [read_struct(r, itag.get("struct"), None) for _ in range(n)]
        return [read_value(r, inner, None, {}, True) for _ in range(n)]
    if typ == "MapProperty":
        r.i32()  # num to remove
        n = r.i32()
        out = []
        for _ in range(n):
            k = read_value(r, tag["inner"], None, {}, True) if tag["inner"] != "StructProperty" else r.guid()
            v = read_value(r, tag["value"], None, {}, True) if tag["value"] != "StructProperty" else read_props(r)
            out.append((k, v))
        return out
    # unknown: skip
    if end is not None:
        r.p = end
    return {"raw_type": typ}


def read_struct(r, sname, end):
    if sname in NATIVE_STRUCTS:
        fmt, sz = NATIVE_STRUCTS[sname]
        v = struct.unpack_from(fmt, r.d, r.p); r.p += sz
        return v
    if sname == "Guid":
        return r.guid().hex()
    if sname in ("SoftObjectPath", "SoftClassPath"):
        return {"soft": r.name(), "sub": r.fstring()}
    if sname == "Box2D":
        v = struct.unpack_from("<ffffB", r.d, r.p); r.p += 17; return v
    if sname == "Box":
        v = struct.unpack_from("<ffffffB", r.d, r.p); r.p += 25; return v
    if sname == "GameplayTagContainer":
        n = r.i32(); return [r.name() for _ in range(n)]
    if sname == "GameplayTag":
        return r.name()
    if sname == "DateTime" or sname == "Timespan":
        v = struct.unpack_from("<q", r.d, r.p)[0]; r.p += 8; return v
    try:
        return read_props(r)
    except Exception:
        if end is not None:
            r.p = end
            return {"raw_struct": sname}
        raise


def read_tag(r):
    name = r.name()
    if name == "None":
        return None
    typ = r.name(); size = r.i32(); aidx = r.i32()
    tag = {"name": name, "type": typ, "size": size, "index": aidx}
    if typ == "StructProperty":
        tag["struct"] = r.name(); r.guid()
    elif typ == "BoolProperty":
        tag["bool"] = bool(r.u8())
    elif typ in ("ByteProperty", "EnumProperty"):
        tag["enum"] = r.name()
    elif typ in ("ArrayProperty", "SetProperty"):
        tag["inner"] = r.name()
    elif typ == "MapProperty":
        tag["inner"] = r.name(); tag["value"] = r.name()
    if r.u8():
        r.guid()
    return tag


def read_props(r):
    out = {}
    while True:
        tag = read_tag(r)
        if tag is None:
            return out
        start = r.p
        end = start + tag["size"]
        try:
            v = read_value(r, tag["type"], tag["size"], tag)
        except Exception:
            v = {"error": tag["type"]}
        r.p = end  # trust tag size
        key = tag["name"] if tag["index"] == 0 else f"{tag['name']}[{tag['index']}]"
        out[key] = v
