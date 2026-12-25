"""Guard the restored fighter's native asset contract, balance and shipping."""
from pathlib import Path
from hashlib import sha256
import io,json,re,struct,sys
sys.path.insert(0,str(Path(__file__).resolve().parent.parent))
import importlib.util
from bzmodellibs import bwd2_serializer,ogremesh_serializer,ogreskeleton_serializer
from bcdds import bc_dds_problem
ROOT=Path(__file__).resolve().parents[2]
ORIGINAL=ROOT/'References/FuryFighter/original'
ASSETS=ROOT/'Assets/ModelFixes'
checks=0
def check(ok,why):
    global checks
    assert ok,why
    checks+=1
files={p.name.lower():p for p in ORIGINAL.iterdir()}
manifest=json.loads((ORIGINAL.parent/'provenance.json').read_text())
for name,digest in manifest['original_sha256'].items():
    check(sha256(files[name.lower()].read_bytes()).hexdigest()==digest,'source asset provenance '+name)
check('ISDF' not in manifest['source_folder'],'owner-selected standalone source')
# The shipped model is the HD remake (Docs/FURY_FIGHTER.md): one bending skin whose bones are the VDF parts.
PARTS={'ror':66,'bda':60,'wgl':68,'wgr':68,'atl':67,'atr':67,'fna':68,'fnb':67,'kla':67,'GC1':71,'GC2':71,'GM1':73,'GR1':72,'GS1':74,'LGT':38,'POV':40}
vdf=bwd2_serializer.VDFSerializer(io.BytesIO((ASSETS/'crfraz.vdf').read_bytes())).read()
parts={o.name:o for o in vdf.primary_objects()}
check(vdf.objcount==16 and {n:o.class_id for n,o in parts.items()}=={'cfr11'+n:c for n,c in PARTS.items()},'complete 16-part VDF with its motion classes')
check(sum(o.class_id==67 for o in parts.values())<=8,'engine limit: eight class 67 parts')
check({p.name for p in ASSETS.glob('cfr11*')}=={n.lower()+'.geo' for n in parts},'one GEO companion per VDF part and no leftovers')
def world(name):
    """Forward axis and position in the craft, through every parent."""
    o=parts[name];t=o.transform
    m=((t.rx,t.ry,t.rz),(t.ux,t.uy,t.uz),(t.fx,t.fy,t.fz));p=(t.px,t.py,t.pz)
    if o.parent_name()=='WORLD':return m,p
    pm,pp=world(o.parent_name())
    turn=lambda v:tuple(sum(v[i]*pm[i][k] for i in range(3)) for k in range(3))
    return tuple(turn(r) for r in m),tuple(a+b for a,b in zip(turn(p),pp))
guns=[world('cfr11GC1'),world('cfr11GC2')]
check(all(m[2][2]>0.999 for m,_ in guns),'both guns face ahead')
check(abs(guns[0][1][0]+guns[1][1][0])<1e-3 and all(abs(a-b)<1e-3 for a,b in zip(guns[0][1][1:],guns[1][1][1:])) and abs(guns[0][1][0])>1.5,'guns are a mirrored pair in the two gun eyes')
skeleton=ogreskeleton_serializer.SkeletonSerializer(io.BytesIO((ASSETS/'crfraz.skeleton').read_bytes())).read()
check(all(skeleton.get_bone_by_name(n) is not None for n in parts),'every VDF part drives a bone')
mesh=ogremesh_serializer.MeshSerializer(io.BytesIO((ASSETS/'crfraz.mesh').read_bytes())).read()
check(mesh.skeleton_name=='crfraz.skeleton' and all(s.material_name=='crfraz' for s in mesh.submesh_list),'own skeleton and material, no separate cannon mount')
faces=0;bending=0
for s in mesh.submesh_list:
    faces+=s.index_count//3
    weights={}
    for v in s.bone_assignments():weights.setdefault(v.vertex_index,[]).append(v.weight)
    check(len(weights)==s.vertex_data.vertex_count and all(len(w)<=4 and abs(sum(w)-1)<1e-3 for w in weights.values()),'every vertex is weighted, at most four parts, sum 1')
    bending+=sum(len(w)>1 for w in weights.values())
check(9000<=faces<=12000,'HD hull, not the 1998 one')
check(bending>1000,'the hull bends between its parts')
def odf(name):
    text=(ROOT/'ODF'/f'{name}.odf').read_text()
    return {m[1].lower():m[2].strip().strip('"') for m in re.finditer(r'(?m)^(\w+)\s*=\s*([^/\n]*)',text)}
craft=odf('crfraz');pulse=odf('crfp0');arc=odf('crfa0')
check(craft['basename']=='crfraz' and craft['classlabel']=='wingman','uses its own model and commandable hover process')
check(craft['pilotname']=='' and int(craft['pilotcost'])==0,'no human pilot ejects from alien hull')
check(int(craft['maxhealth'])==2400 and float(craft['velocforward'])==35,'lighter/faster balance baseline')
check(craft['weaponname1']=='crfpuls' and craft['weaponname2']=='crfarc' and craft['weaponmask']=='00011','both custom cannons enabled')
dps=float(pulse['damageballistic'])/float(odf('crfpuls')['shotdelay'])+float(arc['damageballistic'])/float(odf('crfarc')['shotdelay'])
check(abs(dps-210)<0.001,'combined sustained damage below stock 250 DPS Bolt Buddy')
check(float(pulse['shotSpeed'.lower()])*float(pulse['lifespan'])==180,'pulse maximum range 180 m')
check(float(arc['shotspeed'])*float(arc['lifespan'])==160,'arc maximum range 160 m')
for key in ('pitchthrotnacelle','pitchsteernacelle','rollsteerfin'):
    check(0<float(craft[key+'run'])<=0.3 and craft[key+'run']==craft[key+'jump'],'claw, wing and fin motion: '+key)
material=(ROOT/'Materials/crfraz.material').read_text()
TEXTURES=[f'crfraz_{k}.dds' for k in 'dnse']
check(sorted(re.findall(r'\S+\.dds',material))==sorted(TEXTURES) and material.count('\nmaterial ')==1,'one material on its own four textures')
for name in TEXTURES:
    check(bc_dds_problem((ROOT/'Assets/Textures'/name).read_bytes(),2048) is None,'BC1 atlas with full offline mips: '+name)
lock=json.loads((ROOT/'Shipping/shipping.lock.json').read_text(encoding='utf-8-sig'))
members={x['source'].replace('\\','/'):x['runtime'] for x in lock['files']}
shipped=[p for p in ASSETS.iterdir() if p.name.startswith(('crfraz.','cfr11'))]
shipped+=[ROOT/'Assets/Textures'/n for n in TEXTURES]+[ROOT/'Materials/crfraz.material',ROOT/'Scripts/CRFuryRoster.lua']
shipped+=[ROOT/'ODF'/f'{n}.odf' for n in ('crfraz','crfpuls','crfp0','crfarc','crfa0')]
for p in shipped:check(members.get(p.relative_to(ROOT).as_posix())==p.name,'shipping admission: '+p.name)
check(not any('crfraz_hpmount' in x or re.search(r'cfr11bd[bcd]',x) for x in members),'retired cannon mount and old parts are not shipped')
print(f'Fury fighter assets: {checks} checks passed')
