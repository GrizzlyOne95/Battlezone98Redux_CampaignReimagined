"""Export the Achilles (misn17) water: the river, stream and pool meshes and the wake mask.

Build-Misn17Jungle.py needs the ISDF Chronicles checkout to regenerate everything.
This exporter does not: it executes only the water model slice of that builder (the text
between its WATER-MODEL BEGIN/END markers, so there is one copy of the pool and stream
code), on the original heightmap, and writes the three water meshes, `watermask=` in the generated
sites module and the water counts in source-assets.json. The heightmap, trees and plants stay as
they are: the modelled channel beds must equal the shipped Missions/misn17.hg2 or it refuses.

    python Tools/MissionBuild/Export-Misn17WaterMask.py            # write
    python Tools/MissionBuild/Export-Misn17WaterMask.py --check    # fail if an output is stale

"""
from pathlib import Path
import argparse
import json
import math
import re
import shutil
import subprocess
import sys
import tempfile
import textwrap

import numpy as np

ROOT = Path(__file__).resolve().parents[2]
SITES = ROOT / 'Scripts' / 'CRJungle17Sites.lua'


def lua(v):
    if isinstance(v, dict):
        return '{' + ','.join(k + '=' + lua(x) for k, x in v.items()) + '}'
    if isinstance(v, (list, tuple)):
        return '{' + ','.join(lua(x) for x in v) + '}'
    return json.dumps(v)


def compute(toolbox):
    sys.path.insert(0, str(toolbox))
    from battlezone.bzn.bz1 import read_bzn
    from battlezone.terrain.hg2 import read_hg2
    from battlezone.terrain.mat import read_mat
    source = (ROOT / 'Tools' / 'MissionBuild' / 'Build-Misn17Jungle.py').read_text(encoding='utf-8').replace('\r\n', '\n')
    begin = source.index('    # WATER-MODEL BEGIN')
    end = source.index('    # WATER-MODEL END')
    model = textwrap.dedent(source[begin:end])
    # The builder's own namespace for this slice (its module-level helpers included).
    spec_ns = {'__name__': 'water_model', '__file__': str(ROOT / 'Tools' / 'MissionBuild' / 'Build-Misn17Jungle.py')}
    helpers = source[:source.index('def build(src,toolbox):')]
    exec(compile(helpers, 'Build-Misn17Jungle.py', 'exec'), spec_ns)
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        (root / 'Missions').mkdir()
        original = subprocess.check_output(['git', 'show', 'ce18e89:Missions/misn17.hg2'], cwd=ROOT)
        (root / 'Missions' / 'misn17.hg2').write_bytes(original)
        for name in ('misn17.mat', 'misn17cr.bzn'):
            shutil.copyfile(ROOT / 'Missions' / name, root / 'Missions' / name)
        spec_ns.update(ROOT=root, np=np, math=math, read_hg2=read_hg2, read_mat=read_mat, read_bzn=read_bzn)
        exec(compile(model, 'water-model', 'exec'), spec_ns)
    return spec_ns


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('--toolbox', type=Path, default=ROOT.parent / 'Battlezone98_Modding_Toolbox')
    ap.add_argument('--check', action='store_true')
    a = ap.parse_args()

    ns = compute(a.toolbox)
    from battlezone.meshes import ogre
    from battlezone.terrain.hg2 import read_hg2
    _, shipped = read_hg2(ROOT / 'Missions' / 'misn17.hg2')
    if not np.array_equal(np.rint(ns['bed'] * 10), shipped):
        sys.exit('water model drifted: its channel beds differ from Missions/misn17.hg2')
    ribbon, river, streams, points, buried, rocks, fall_mesh, fall = ns['running_water'](ns['line'], ns['courses'], shipped * .1, ogre)
    if max(buried) > .1:
        sys.exit('running water lies under the ground')
    models = ROOT / 'Assets' / 'Models'
    outputs = {models / 'cr17_river.mesh': ribbon.mesh_bytes(ogre, 'CR17/River', *river),
               models / 'cr17_streams.mesh': ribbon.mesh_bytes(ogre, 'CR17/Streams', *streams, rocks),
               models / 'cr17_fall.mesh': ribbon.mesh_bytes(ogre, 'CR17/Streams', *fall_mesh),
               models / 'cr17_pools.mesh': ns['pool_mesh'](ogre, 'CR17/Pools', ns['pverts'], ns['pindices'])}
    record = ROOT / 'References/Misn17Jungle/source-assets.json'
    reference = json.loads(record.read_text(encoding='utf-8'))
    got = {'pool_cells': int(ns['pool_cells'].sum()), 'stream_paths': len(ns['paths']),
           'stream_points': len(points)}
    mask = ns['water_mask'](ns['pool_cells'], points, ns['r0'], ns['c0'], ns['ground'].shape)
    block = 'watermask=' + lua(mask)

    text = SITES.read_text(encoding='utf-8')
    if 'watermask=' in text:
        new = re.sub(r'watermask=\{.*?\}(?=,cascade=)', lambda m: block, text, count=1, flags=re.S)
    else:
        assert text.count(',cascade=') == 1
        new = text.replace(',cascade=', ',' + block + ',cascade=', 1)
    new = re.sub(r'(,cascade=\{[^}]*\})(,fall=\{.*?\}\})?', lambda m: m[1] + ',fall=' + lua(fall), new, count=1)
    if a.check:
        stale = [p.name for p, data in outputs.items() if not p.exists() or p.read_bytes() != data]
        if new != text:
            stale.append('CRJungle17Sites.lua')
        if any(reference[k] != v for k, v in got.items()):
            stale.append(record.name)
        if stale:
            sys.exit('stale: ' + ', '.join(stale) + '; run Tools/MissionBuild/Export-Misn17WaterMask.py')
        print('misn17 water up to date')
        return
    SITES.write_text(new, encoding='utf-8', newline='')
    for path, data in outputs.items():
        path.write_bytes(data)
    reference.update(got)
    record.write_text(json.dumps(reference, indent=2) + '\n', encoding='utf-8', newline='\n')
    print(f'watermask: {mask["cells"]} cells, {len(mask["rows"])} rows, {len(block)} bytes ({got})')


if __name__ == '__main__':
    main()
