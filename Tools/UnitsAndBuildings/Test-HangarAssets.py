"""Static invariants for the NSDF (abhang) and Black Dog (bbhang) hangar model fixes."""
import json
import math
import struct
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
FIX = ROOT / 'Assets' / 'ModelFixes'


def chunks(data, start, end):
    while start < end:
        kind, size = struct.unpack_from('<HI', data, start)
        assert size >= 6 and start + size <= end, 'truncated Ogre chunk'
        yield kind, start + 6, start + size
        start += size
    assert start == end


def skeleton_bones(path):
    data = path.read_bytes()
    head = data.index(b'\n') + 1
    assert data[2:head] == b'[Serializer_v1.80]\n', 'skeleton serializer version'
    bones = {}
    pos = head
    while pos < len(data):
        kind, size = struct.unpack_from('<HI', data, pos)
        s = pos + 6
        if kind == 0x2000:
            # Ogre's skeleton writer leaves the bone name out of the chunk size.
            ne = data.index(b'\n', s)
            name = data[s:ne].decode('ascii')
            handle = struct.unpack_from('<H', data, ne + 1)[0]
            px, py, pz, qx, qy, qz, qw = struct.unpack_from('<7f', data, ne + 3)
            bones[name] = (handle, (px, py, pz), (qw, qx, qy, qz))
            size += ne + 1 - s
        assert size >= 6
        pos += size
    assert pos == len(data)
    assert sorted(h for h, _, _ in bones.values()) == list(range(len(bones))), 'contiguous bone handles'
    return bones


def mesh_info(path):
    data = path.read_bytes()
    head = data.index(b'\n') + 1
    assert data[2:head] == b'[MeshSerializer_v1.100]\n'
    kind, start, end = next(chunks(data, head, len(data)))
    assert kind == 0x3000
    info = {'materials': {}, 'bones': [], 'skeleton': None, 'material': None, 'vertices': 0}
    for kind, ss, se in chunks(data, start + 1, end):
        if kind == 0x9000:
            info['bounds'] = struct.unpack_from('<6f', data, ss)
        if kind == 0x6000:
            info['skeleton'] = data[ss:data.index(b'\n', ss)].decode('ascii')
        if kind != 0x4000:
            continue
        ne = data.index(b'\n', ss)
        info['material'] = data[ss:ne].decode('ascii')
        _, count, wide = struct.unpack_from('<?I?', data, ne + 1)
        pos = ne + 7 + count * (4 if wide else 2)
        for k, gs, ge in chunks(data, pos, se):
            if k == 0x5000:
                info['vertices'] = struct.unpack_from('<I', data, gs)[0]
                info['materials'][info['material']] = info['vertices']
            if k == 0x4100:
                vertex, bone, weight = struct.unpack_from('<IHf', data, gs)
                assert vertex < info['vertices'] and weight > 0
                info['bones'].append(bone)
    return info


def sdf_anim(path):
    data = path.read_bytes()
    geocount = struct.unpack_from('<4sIi', data, 20 + 78)[2]
    a = 20 + 78 + 12 + 6 * geocount * 120
    hdr = struct.unpack_from('=4si16s5ii6i', data, a)
    assert hdr[0] == b'ANIM'
    n_el, n_or, n_rot, n_t2, n_pos = hdr[3:8]
    assert hdr[1] == 72 + n_el * 148 + n_or * 132 + n_rot * 20 + n_t2 * 16 + n_pos * 16, 'ANIM section length'
    o = a + 72
    elements = [struct.unpack_from('=i32iiiif', data, o + i * 148) for i in range(n_el)]
    o += n_el * 148
    ors = {}
    for i in range(n_or):
        r = struct.unpack_from('=8si12f12f6i', data, o + i * 132)
        ors[r[0].rstrip(b'\0').decode('ascii')] = r
    o += n_or * 132
    rots = [struct.unpack_from('=i4f', data, o + i * 20) for i in range(n_rot)]
    o += n_rot * 20 + n_t2 * 16
    poss = [struct.unpack_from('=i3f', data, o + i * 16) for i in range(n_pos)]
    return elements, ors, rots, poss


def dot(a, b):
    return sum(x * y for x, y in zip(a, b))


def yaw(q):
    return math.degrees(2 * math.atan2(q[2], q[0]))


DOORS = ['dra', 'drb', 'drc', 'drd']
LAST = 720      # 48 s at 15 fps: shut, 100 degrees open from 4 s to 40 s, shut again
abh = skeleton_bones(FIX / 'abhang.skeleton')
bbh = skeleton_bones(FIX / 'bbhang.skeleton')
NAMES = {'abh11bbb'} | {'abh11' + d for d in DOORS}
assert set(abh) == NAMES and set(bbh) == NAMES, 'door bones carry the SDF GEO names'
assert {n: abh[n][0] for n in abh} == {n: bbh[n][0] for n in bbh}, 'same bone handles'
for f in ('abhang.skeleton', 'bbhang.skeleton'):
    assert b'Take_001' in (FIX / f).read_bytes(), f + ': without an animation entry the doors stay stiff'


def check_doors(sdf_name, skel):
    """Both hangars run one endless cycle that starts and ends on the closed bind pose."""
    elements, ors, rots, poss = sdf_anim(FIX / sdf_name)
    el0 = elements[0]
    assert el0[0] == 0 and el0[33:36] == (0, LAST + 1, 0) and el0[36] == 15.0, \
        sdf_name + ': element 0 loops frames 0..720 at 15 fps (48 s)'
    for d in DOORS:
        name = 'abh11' + d
        r = ors[name]
        keys = rots[r[26]:r[26] + r[27]]
        frames = [k[0] for k in keys]
        assert frames[0] == 0 and frames[-1] == LAST and all(a < b for a, b in zip(frames, frames[1:])), \
            name + ': rotation keys run from frame 0 to the last one'
        qs = [k[1:] for k in keys]
        assert all(abs(dot(q, q) - 1) < 1e-4 for q in qs), name + ': unit quaternions'
        assert all(dot(a, b) > 0.99 for a, b in zip(qs, qs[1:])), name + ': shortest-path, no sign flips'
        handle, bpos, bq = skel[name]
        assert all(abs(abs(dot(qs[i], bq)) - 1) < 1e-4 for i in (0, -1)), \
            name + ': the cycle starts and ends on the closed bind pose'
        swing = [math.degrees(2 * math.acos(min(1, abs(dot(q, bq))))) for q in qs]
        assert abs(max(swing) - 100) < .1, '%s: opens %.1f deg' % (name, max(swing))
        still = [f for f, a in zip(frames, swing) if a > 99.9]
        assert still[0] <= 61 and still[-1] >= 599, name + ': stands open from 4 s to 40 s'
        pk = poss[r[30]:r[30] + r[31]]
        assert pk, name + ': position key'
        for k in pk:
            assert abs(-k[1] - bpos[0]) < 1e-3 and abs(k[2] - bpos[1]) < 1e-3 and abs(k[3] - bpos[2]) < 1e-3, \
                name + ': SDF position key agrees with the skeleton bind (hinge)'
    return ors


abh_ors = check_doors('abhang.sdf', abh)
bbh_ors = check_doors('bbhang.sdf', bbh)
assert 'abh11lot' in abh_ors, 'abhang keeps its pad'
assert 'abh11lot' not in bbh_ors, 'bbhang SDF has no pad GEO'
assert set(abh_ors) - set(bbh_ors) == {'abh11lot'} and len(bbh_ors) == 12

for ors in (abh_ors, bbh_ors):
    assert {'xbh11bla', 'xbh11blg'} <= set(ors), 'the hangars walk on collision parts of their own (sbhang owns wbh11bla)'

infos = {}
for skel, mesh, material, room, link in [(abh, 'abhang.mesh', 'abhang00', 'uhan', 'abhang.skeleton'),
                                   (bbh, 'bbhang.mesh', 'bbhang', 'bhan', 'bbhang.skeleton')]:
    info = infos[mesh] = mesh_info(FIX / mesh)
    assert info['skeleton'] == link and {material, 'wi_%s_BZBase' % room} <= set(info['materials']), mesh
    assert info['bones'] and max(info['bones']) < len(skel), mesh + ': bone indices in range of its skeleton'
    assert set(range(1, 5)) <= set(info['bones']), mesh + ': all four door bones carry vertices'
a_info, b_info = infos['abhang.mesh'], infos['bbhang.mesh']
assert len(b_info['bones']) == sum(b_info['materials'].values()), 'every bbhang vertex is weighted'
assert a_info['bounds'][5] > 32 and b_info['bounds'][5] < 16, 'the exterior pad (z 15..32) is gone from bbhang'
assert b_info['bounds'][4] < 16.1 and b_info['bounds'][1] < 0, 'the building itself is intact'

lock = json.loads((ROOT / 'Shipping' / 'shipping.lock.json').read_text(encoding='utf-8-sig'))
shipped = {e['runtime'] for e in lock['files']}
for f in ('abhang.mesh', 'abhang.sdf', 'abhang.skeleton', 'bbhang.mesh', 'bbhang.sdf', 'bbhang.skeleton',
          'xbh11bla.geo', 'xbh11blg.geo'):
    assert f in shipped, f + ' is in the shipping lock'
# avwalk.mesh now ships as a hard-edged-normal rebuild (no longer stock-identical); its skeleton is still stock.
assert 'avwalk.skeleton' not in shipped, 'avwalk.skeleton is not shipped'
print('hangar assets: looping door cycle that starts and ends shut, hinge agreement, walk-in room, '
      'own collision parts, bone indices in range, bbhang pad removed passed')
