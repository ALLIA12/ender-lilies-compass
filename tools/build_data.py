"""
Builds Mods/EnderLiliesCompass/data/rooms.lua from an Ender Lilies install.

    python tools/build_data.py ["C:/Program Files (x86)/Steam/steamapps/common/ENDER LILIES"]

Reads the game's IoStore container (room levels, data tables, the in-game map layout) and the
.pak (English text). Every room's item list is checked against the game's own
ActorCountForMapCompletion, so the build fails loudly if anything does not add up.
Standard library only.
"""
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from extract.iostore import IoStore  # noqa: E402
from extract.zen import ZenPackage  # noqa: E402
from extract.props import Reader, read_props  # noqa: E402
from extract.pak import Pak  # noqa: E402
from extract.locres import parse_locres  # noqa: E402

DEFAULT_GAME = r'C:\Program Files (x86)\Steam\steamapps\common\ENDER LILIES'
OUT = os.path.join(HERE, '..', 'Mods', 'EnderLiliesCompass', 'data', 'rooms.lua')
CONTENT = '../../../EnderLilies/Content/'

# What counts toward 100% (validated against ActorCountForMapCompletion for all 168 rooms).
RULES = [
    ('Finding', r'^BP_Interactable_Item_Tip'),
    ('Blight', r'^BP_SCR_'),
    ('Amulet fragment', r'^BP_Interactable_Item_MaxHPUp|^BP_Breakable_UniqueDrop_MaxHpUp'),
    ('Chain of Sorcery', r'^BP_Interactable_Item_PassiveSlot|^BP_Breakable_UniqueDrop_PassiveSlot'),
    ("Priestess' wish", r'^BP_Interactable_Item_HealPower_Up'),
    ('Relic', r'^BP_Interactable_Passives?_'),
    ('Spirit', r'^BP_Interactable_Spirit_'),
    ('Tablet', r'^BP_Interactable_Item_FinalPassivePart'),
    ('Elite', r'^BP_EnemySpawnPoint_Unique'),
    ('Boss', r'^BP_EnemySpawnPoint_Boss'),
]
AREAS = ['area_church', 'area_forest', 'area_swamp', 'area_village', 'area_cave', 'area_fort', 'area_castle',
         'area_oubliette', 'area_outside', 'area_abyss']


def kind_of(name):
    for k, rx in RULES:
        if re.search(rx, name):
            return k
    return None


def jsonable(o):
    if isinstance(o, bytes):
        return o.hex()
    if isinstance(o, dict):
        return {k: jsonable(v) for k, v in o.items()}
    if isinstance(o, (list, tuple)):
        return [jsonable(v) for v in o]
    return o


class Game:
    def __init__(self, root):
        paks = os.path.join(root, 'EnderLilies', 'Content', 'Paks')
        self.io = IoStore(os.path.join(paks, 'EnderLilies-WindowsNoEditor.utoc'))
        self.pak = Pak(os.path.join(paks, 'EnderLilies-WindowsNoEditor.pak'))

    def package(self, path):
        return ZenPackage(self.io.read_file(path))

    def datatable(self, rel):
        pk = self.package(CONTENT + '_Zenith/' + rel)
        r = Reader(pk, pk.export_data(pk.exports[0]))
        read_props(r)
        r.i32()
        rows = {}
        for _ in range(r.i32()):
            rn = r.name()
            rows[rn] = read_props(r)
        return rows

    def english(self):
        out = {}
        for f in self.pak.files:
            if '/EnderLilies/' in f and '/en-US/' in f and f.endswith('.locres'):
                for (ns, k), v in parse_locres(self.pak.read(f)).items():
                    out[f'{ns}|{k}'] = v
        return out


def props_of(pk, idx):
    try:
        return read_props(Reader(pk, pk.export_data(pk.exports[idx])))
    except Exception:
        return {}


def scan_room(game, folder):
    """All PersistentLevel actors of a room's sublevels: name, location, clearable, a few properties."""
    actors, clamps = [], []
    for f in sorted(game.io.files):
        if not (f.startswith(folder) and f.endswith('.umap')):
            continue
        pk = game.package(f)
        pls = [i for i, e in enumerate(pk.exports) if e['name'] == 'PersistentLevel']
        if not pls:
            continue
        for e in pk.exports:
            if e['outer'] != pls[0]:
                continue
            p = props_of(pk, pk.exports.index(e))
            loc, rp = None, {}
            rc = p.get('RootComponent')
            if isinstance(rc, dict) and rc.get('obj', 0) > 0:
                rp = props_of(pk, rc['obj'] - 1)
                loc = rp.get('RelativeLocation')
            if e['name'].startswith('BP_CameraClampVolume') and 'ClampComponent' in p:
                cp = props_of(pk, p['ClampComponent']['obj'] - 1)
                sc = rp.get('RelativeScale3D', (1, 1, 1)); rl = rp.get('RelativeLocation', (0, 0, 0))
                cl = cp.get('RelativeLocation', (0, 0, 0)); ext = cp.get('BoxExtent', (32, 100, 100))
                cy, cz = rl[1] + cl[1] * sc[1], rl[2] + cl[2] * sc[2]
                ey, ez = abs(ext[1] * sc[1]), abs(ext[2] * sc[2])
                clamps.append([cy - ey, cz - ez, cy + ey, cz + ez])
            extra = jsonable({k: p[k] for k in ('UniqueItem', 'Item', 'GameMapToLoad') if k in p})
            actors.append({'name': e['name'], 'loc': loc, 'clearable': 'ClearableComponent' in p, 'extra': extra})
    return actors, clamps


def lua_str(s):
    return '"' + s.replace('\\', '\\\\').replace('"', '\\"').replace('\n', ' ') + '"'


def main():
    root = sys.argv[1] if len(sys.argv) > 1 else DEFAULT_GAME
    game = Game(root)
    print('reading text...')
    LOC = game.english()

    def loc(tk):
        if not isinstance(tk, dict) or 'table' not in tk:
            return None
        v = LOC.get(f"{tk['table'].rsplit('.', 1)[-1]}|{tk['key']}")
        return v.replace('\ufffd', 'x').replace('×', 'x').replace('\n', ' ') if v else None

    print('reading item tables...')
    rowname, tipnum = {}, {}
    for t in ['DT_Items_Tips', 'DT_Items_Passives', 'DT_Items_Parameters', 'DT_Items_Spirits']:
        for row, d in game.datatable(f'Gameplay/Data/{t}.uasset').items():
            d = jsonable(d)
            if loc(d.get('Name')):
                rowname[row] = loc(d['Name'])
            if 'Number' in d:
                tipnum[row] = d['Number']
    for row, key in [('i_PassiveSlot_Up', 'ITEM_PASSIVESLOT_NAME'), ('i_HealPower_Up', 'ITEM_HEALPOWER_UP_NAME'),
                     ('i_FinalPassivePart_Up', 'ITEM_FINALPASSIVEPART_NAME'), ('i_maxHPUp_01', 'ITEM_MAXHPUP_01_NAME')]:
        rowname.setdefault(row, LOC.get(f'ST_Items|{key}', row))

    print('reading blueprint defaults...')
    cdo = {}
    for f in game.io.files:
        b = f.rsplit('/', 1)[-1]
        if b.endswith('.uasset') and b.startswith(('BP_Interactable_', 'BP_SCR_', 'BP_Breakable_UniqueDrop_')):
            try:
                pk = game.package(f)
                for i, e in enumerate(pk.exports):
                    if e['name'].startswith('Default__'):
                        it = props_of(pk, i).get('Item') or props_of(pk, i).get('UniqueItem')
                        if isinstance(it, dict) and it.get('RowName'):
                            cdo[b[:-7]] = it['RowName']
            except Exception:
                pass
    cdo_keys = sorted(cdo, key=len, reverse=True)
    fixed = {'Amulet fragment': 'i_maxHPUp_01', 'Chain of Sorcery': 'i_PassiveSlot_Up',
             "Priestess' wish": 'i_HealPower_Up', 'Tablet': 'i_FinalPassivePart_Up'}

    def item_row(a, k):
        for key in ('Item', 'UniqueItem'):
            v = a['extra'].get(key)
            if isinstance(v, dict) and v.get('RowName') not in (None, 'None'):
                return v['RowName']
        for c in cdo_keys:
            if a['name'].startswith(c):
                return cdo[c]
        return fixed.get(k)

    def display_name(a, k, row):
        if k == 'Blight':
            m = re.match(r'BP_SCR_LV(\d)(LL|L|M|S)', a['name'])
            if not m:
                return 'Blight'
            if m.group(1) == '3':
                return 'Ancient Soul'
            amt = {'S': 10, 'M': 30, 'L': 100, 'LL': 800}[m.group(2)]
            return f"{'Stagnant' if m.group(1) == '1' else 'Furious'} Blight x{amt}"
        if k == 'Elite':
            return 'Elite enemy'
        if k == 'Boss':
            return 'Boss'
        n = rowname.get(row, k)
        if k == 'Finding' and row in tipnum:
            n = f'#{tipnum[row]:02d} {n}'
        return n

    print('reading map layout...')
    pk = game.package(CONTENT + '_Zenith/UI/Map/MapLayout/MapLayout_Widget.uasset')
    P = [props_of(pk, i) for i in range(len(pk.exports))]
    rects = {}
    for p in P:
        if 'GameMapHandle' in p and 'Slot' in p:
            lo = P[p['Slot']['obj'] - 1].get('LayoutData', {}).get('Offsets', {})
            rects[p['GameMapHandle']['RowName']] = [lo.get('Left', 0.0), lo.get('Top', 0.0),
                                                    lo.get('Right', 100.0), lo.get('Bottom', 30.0)]

    print('scanning 168 rooms (takes a minute)...')
    maps = game.datatable('Gameplay/Data/DT_GameMapData.uasset')
    rooms = {}
    for mid, r in maps.items():
        world = r['World']['soft']
        if world == 'None':
            continue
        folder = world.rsplit('/', 1)[0].replace('/Game/', CONTENT) + '/'
        actors, clamps = scan_room(game, folder)
        count = r['MapCompleteData']['ActorCountForMapCompletion']
        items = []
        for a in actors:
            k = kind_of(a['name']) if a['clearable'] else None
            if not k or (mid == 'map_abyss_03' and k == 'Boss'):  # final boss is not a completion target
                continue
            row = item_row(a, k)
            items.append({'a': a['name'], 'k': k, 'n': display_name(a, k, row), 'loc': a['loc']})
        if len(items) < count:  # boss spawners that were renamed in the level
            for a in actors:
                if a['clearable'] and (a['name'] == 'Boss' or a['name'].startswith('BP_e5010_')):
                    items.append({'a': a['name'], 'k': 'Boss', 'n': 'Boss', 'loc': a['loc']})
        if mid == 'map_church_13' and len(items) < count:
            # the Luminant Aegis Curio: spawned at runtime once its conditions are met, saved under a generated
            # name like BP_Interactable_Passive_final_C_2147324575. A leading '*' means "any actor with this prefix".
            sp = next(a for a in actors if a['name'].startswith('BP_ConditionedActorSpawner_FinalPassive'))
            items.append({'a': '*BP_Interactable_Passive_final', 'k': 'Relic',
                          'n': rowname['i_passive_flag_ending_c'] + ' (appears later)', 'loc': sp['loc']})
        assert len(items) == count, f'{mid}: found {len(items)} completion items, game says {count}'
        area = re.sub(r'_\d+$', '', r['AreaData']['RowName'].replace('area_other_', 'area_'))
        exits = [{'a': a['name'], 'to': a['extra']['GameMapToLoad']['RowName']} for a in actors
                 if a['extra'].get('GameMapToLoad')]
        rooms[mid] = {'area': area, 'level': world.rsplit('/', 1)[1].split('.')[0].replace('_Map', ''),
                      'rect': rects[mid], 'bounds': [min(c[0] for c in clamps), min(c[1] for c in clamps),
                                                     max(c[2] for c in clamps), max(c[3] for c in clamps)],
                      'items': items, 'exits': exits, 'rest': any(a['name'].startswith('BP_Interactable_RestingPoint') for a in actors)}

    area_names = {a: LOC.get(f'ST_AreaNames|{a}', a) for a in AREAS}
    official = {m: LOC[f'ST_GameMap|{m}'] for m in rooms if f'ST_GameMap|{m}' in LOC}
    for m, r in rooms.items():
        r['exits'] = [e for e in r['exits'] if e['to'] in rooms]
        num = re.sub(r'^map_[a-z]+_', '', m).replace('_', '.')
        r['name'] = official.get(m, f"{area_names[r['area']]} {num}")

    total = sum(len(r['items']) for r in rooms.values())
    lines = ['-- Generated by tools/build_data.py from the game files. Do not edit by hand.',
             f'-- {len(rooms)} rooms, {total} completion items.', 'return {', f'total = {total},', 'areas = {']
    for a in AREAS:
        lines.append(f'  {{id = {lua_str(a)}, name = {lua_str(area_names[a])}}},')
    lines += ['},', 'rooms = {']
    for m in sorted(rooms):
        r = rooms[m]
        lines.append(f'  [{lua_str(m)}] = {{area = {lua_str(r["area"])}, name = {lua_str(r["name"])}, '
                     f'level = {lua_str(r["level"])}, rest = {str(r["rest"]).lower()},')
        lines.append('    rect = {%g, %g, %g, %g}, bounds = {%g, %g, %g, %g},' % (*r['rect'], *[round(x) for x in r['bounds']]))
        lines.append('    items = {')
        for it in r['items']:
            y, z = (round(it['loc'][1]), round(it['loc'][2])) if it['loc'] else (0, 0)
            lines.append(f'      {{a = {lua_str(it["a"])}, k = {lua_str(it["k"])}, n = {lua_str(it["n"])}, y = {y}, z = {z}}},')
        lines.append('    },')
        lines.append('    exits = {' + ' '.join(f'{{a = {lua_str(e["a"])}, to = {lua_str(e["to"])}}},' for e in r['exits']) + '},')
        lines.append('  },')
    lines += ['},', '}', '']
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    with open(OUT, 'w', encoding='utf-8', newline='\n') as f:
        f.write('\n'.join(lines))
    print(f'wrote {os.path.normpath(OUT)}: {len(rooms)} rooms, {total} items')


if __name__ == '__main__':
    main()
