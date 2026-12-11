"""Reader for Elden Ring FXR effect files (format version 5).

Design: docs/superpowers/specs/2026-12-10-ash-of-war-effects-design.md, "The FXR format".

Layouts follow the open-source `@cccode/fxr` library (EvenTorset/fxr): a file is a tree of nodes;
a node holds configs (the library's "effects") and children; a config holds actions. An action is
typed (600 PointSprite, 603 BillboardEx, 10000 GPU particles, ...) and carries two lists of 4-byte
fields and two lists of properties. A property is a constant or a keyframed curve over time.

This reader keeps the raw tree (`read`) and is used by `bake.py`, which turns the actions it can
draw into the client's simpler emitter records.
"""
import struct

ROOT, PROXY, LOD, BASIC, NODE_EMITTER = 2000, 2001, 2002, 2200, 2202
SCALAR, VEC2, VEC3, VEC4 = 0, 1, 2, 3
ZERO, ONE, CONSTANT, STEPPED, LINEAR, BEZIER, HERMITE, COMPONENT_HERMITE = range(8)


class Property:
    """A value over time: `components` floats per key; `times` in seconds."""

    __slots__ = ("function", "components", "times", "values", "loop", "modifiers")

    def __init__(self, function, components, times, values, loop, modifiers):
        self.function = function
        self.components = components
        self.times = times
        self.values = values
        self.loop = loop
        self.modifiers = modifiers

    def at(self, t):
        """The value at time `t` (seconds), as a list of `components` floats (no modifiers)."""
        c = self.components
        if self.function == ZERO:
            return [0.0] * c
        if self.function == ONE:
            return [1.0] * c
        if not self.times:
            return list(self.values[0]) if self.values else [0.0] * c
        times = self.times
        if self.loop and times[-1] > 0:
            t = t % times[-1]
        if t <= times[0]:
            return list(self.values[0])
        for i in range(1, len(times)):
            if t < times[i]:
                if self.function == STEPPED:
                    return list(self.values[i - 1])
                span = times[i] - times[i - 1]
                f = 0.0 if span <= 0 else (t - times[i - 1]) / span
                return [a + (b - a) * f for a, b in zip(self.values[i - 1], self.values[i])]
        return list(self.values[-1])

    def first(self):
        return self.at(0.0)


class Action:
    __slots__ = ("type", "fields1", "fields2", "props1", "props2", "section10")

    def __init__(self, type_, fields1, fields2, props1, props2, section10):
        self.type = type_
        self.fields1 = fields1
        self.fields2 = fields2
        self.props1 = props1
        self.props2 = props2
        self.section10 = section10

    def i1(self, n, default=0):
        return struct.unpack("<i", self.fields1[n])[0] if n < len(self.fields1) else default

    def f1(self, n, default=0.0):
        return struct.unpack("<f", self.fields1[n])[0] if n < len(self.fields1) else default

    def i2(self, n, default=0):
        return struct.unpack("<i", self.fields2[n])[0] if n < len(self.fields2) else default

    def f2(self, n, default=0.0):
        return struct.unpack("<f", self.fields2[n])[0] if n < len(self.fields2) else default

    def p1(self, n):
        return self.props1[n] if n < len(self.props1) else None

    def p2(self, n):
        return self.props2[n] if n < len(self.props2) else None


class Config:
    __slots__ = ("type", "actions")

    def __init__(self, type_, actions):
        self.type = type_
        self.actions = actions

    def action(self, *types):
        for a in self.actions:
            if a.type in types:
                return a
        return None


class Node:
    __slots__ = ("type", "configs", "actions", "children")

    def __init__(self, type_, configs, actions, children):
        self.type = type_
        self.configs = configs
        self.actions = actions
        self.children = children

    def walk(self, depth=0, parents=()):
        yield self, depth, parents
        for child in self.children:
            yield from child.walk(depth + 1, parents + (self,))


class Fxr:
    __slots__ = ("id", "root")

    def __init__(self, id_, root):
        self.id = id_
        self.root = root


def read(data):
    if data[:4] != b"FXR\0":
        raise ValueError("not an FXR")
    version, = struct.unpack_from("<H", data, 6)
    if version != 5:
        raise ValueError("FXR version %d, expected 5" % version)
    fxr_id, state_list, = struct.unpack_from("<ii", data, 0x0C)
    states_off, = struct.unpack_from("<i", data, 0x18)
    node_off, = struct.unpack_from("<i", data, 0x28)
    _zero, _count, states_ptr = struct.unpack_from("<iiQ", data, state_list)
    base = states_ptr - states_off

    def at(ptr):
        return ptr - base

    def values(ptr, count):
        off = at(ptr)
        return [data[off + i * 4: off + i * 4 + 4] for i in range(count)]

    def floats(ptr, count):
        return list(struct.unpack_from("<%df" % count, data, at(ptr))) if count else []

    def read_property(off):
        enum_a, = struct.unpack_from("<h", data, off)
        field_count, = struct.unpack_from("<i", data, off + 8)
        fields_ptr, mods_ptr = struct.unpack_from("<QQ", data, off + 16)
        mod_count, = struct.unpack_from("<i", data, off + 32)
        vt = enum_a & 3
        function = (enum_a >> 4) & 0xF
        loop = bool(enum_a >> 12 & 1)
        c = vt + 1
        times, vals = [], []
        if function == CONSTANT:
            vals = [floats(fields_ptr, c)]
        elif function in (STEPPED, LINEAR, BEZIER, HERMITE) and field_count:
            raw_off = at(fields_ptr)
            n, = struct.unpack_from("<i", data, raw_off)
            times = list(struct.unpack_from("<%df" % n, data, raw_off + 4 * (1 + 2 * c)))
            flat = struct.unpack_from("<%df" % (n * c), data, raw_off + 4 * (1 + 2 * c + n))
            vals = [list(flat[i * c:(i + 1) * c]) for i in range(n)]
        elif function == COMPONENT_HERMITE and field_count:
            vals = [[0.0] * c]
        mods = []
        for m in range(mod_count):
            mo = at(mods_ptr) + m * 32
            m_enum, = struct.unpack_from("<H", data, mo)
            m_fields, m_props = struct.unpack_from("<ii", data, mo + 8)
            m_fptr, = struct.unpack_from("<Q", data, mo + 16)
            mods.append((m_enum, values(m_fptr, m_fields)))
        return Property(function, c, times, vals, loop, mods)

    def read_action(off):
        a_type, = struct.unpack_from("<h", data, off)
        f1, s10, p1, f2, _z, p2 = struct.unpack_from("<iiiiii", data, off + 8)
        fields_ptr, s10_ptr, props_ptr = struct.unpack_from("<QQQ", data, off + 32)
        fields = values(fields_ptr, f1 + f2) if f1 + f2 else []
        props = [read_property(at(props_ptr) + i * 40) for i in range(p1 + p2)] if p1 + p2 else []
        section10 = []
        for i in range(s10):
            sp, sc = struct.unpack_from("<Qi", data, at(s10_ptr) + i * 16)
            section10.append(list(struct.unpack_from("<%di" % sc, data, at(sp))) if sc else [])
        return Action(a_type, fields[:f1], fields[f1:], props[:p1], props[p1:], section10)

    def read_config(off):
        c_type, = struct.unpack_from("<h", data, off)
        count, = struct.unpack_from("<i", data, off + 12)
        ptr, = struct.unpack_from("<Q", data, off + 24)
        return Config(c_type, [read_action(at(ptr) + i * 64) for i in range(count)])

    def read_node(off, depth=0):
        n_type, = struct.unpack_from("<h", data, off)
        configs, actions, children = struct.unpack_from("<iii", data, off + 8)
        c_ptr, a_ptr, n_ptr = struct.unpack_from("<QQQ", data, off + 24)
        kids = [read_node(at(n_ptr) + i * 48, depth + 1) for i in range(children)] if depth < 32 else []
        return Node(
            n_type,
            [read_config(at(c_ptr) + i * 32) for i in range(configs)],
            [read_action(at(a_ptr) + i * 64) for i in range(actions)],
            kids,
        )

    return Fxr(fxr_id, read_node(node_off))
