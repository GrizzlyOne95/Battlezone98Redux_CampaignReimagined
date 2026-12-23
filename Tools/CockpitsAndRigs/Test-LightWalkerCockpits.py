"""Native-rest geometry and offline-art contracts; no installed game required."""
# The shipped meshes carry the weapon-rig layer (Build-WeaponRigs.py), which retargets each mesh at <name>_recoil.skeleton; skeleton selectors are compared with that suffix removed.
import sys as _sys; from pathlib import Path as _Path
_sys.path.insert(0, str(_Path(__file__).resolve().parent))
from pathlib import Path
import io,json,hashlib,sys
import numpy as np
import lightwalkercockpits as cp
import cockpitglass as cg
import kitchecks
import weaponrigs
ROOT=Path(__file__).resolve().parents[2];REF=ROOT/'References/LightWalkerCockpits';checks=0;report=[]


def check(ok,label):
    global checks
    assert ok,label
    checks+=1


def sha(p):
    b=(p).read_bytes();return hashlib.sha256(b.replace(b'\r\n',b'\n') if p.suffix=='.material' else b).hexdigest()


def cuts_match(recorded,actual):
    """Cut planes come from BLAS matmuls whose last bits differ between CPUs, so
    compare plane normal/distance with a tolerance; contour/cap counts stay exact."""
    return len(recorded)==len(actual) and all(r['loops']==a['loops'] and r['capTriangles']==a['capTriangles'] and np.allclose(r['normal'],a['normal'],rtol=0,atol=1e-9) and np.isclose(r['distance'],a['distance'],rtol=0,atol=1e-9) for r,a in zip(recorded,actual))


def values(sub):return np.column_stack([cp.shared.values(sub.vertex_data,sem) for sem in (cp.shared.om.VES.POSITION,cp.shared.om.VES.NORMAL,cp.shared.om.VES.TEXTURE_COORDINATES,cp.shared.om.VES.TANGENT)])


def world(s,rot,base):
    return cp.walkerpose.world(s,rot,raw=base!='cvltnk')


def posed_data(sub,s,rot,base):
    d=values(sub);bind=world(s,None,base);posed=world(s,rot,base);result=d.copy()
    for a in sub.bone_assignments():
        T=posed[a.bone_index]@np.linalg.inv(bind[a.bone_index]);result[a.vertex_index:a.vertex_index+1]=cp.transform(d[a.vertex_index:a.vertex_index+1],T)
    return result


members={r['source'].replace('\\','/'):r['runtime'] for r in json.loads((ROOT/'Shipping/shipping.lock.json').read_text(encoding='utf-8-sig'))['files']}
for base,cfg in cp.CONFIG.items():
    ref=REF/base;receipt=json.loads((ref/'build.json').read_text());meta=receipt['alignment'];rigpath=ref/'source-rig.skeleton' if base=='cvltnk' else ROOT/'Assets/ModelFixes'/(base+'_c.skeleton');s,_,eye,shell=cp.shared.rig(rigpath,cfg['shell']);rot=meta['nativeBoneRotations'];posed=world(s,rot,base);bind=world(s,None,base);origin=posed[eye.handle][:3,3];R=posed[eye.handle][:3,:3]
    if base=='cvltnk':
        check(sha(ROOT/'Assets/Models/cvltnk_cockpit.skeleton')==sha(rigpath),'byte-exact original light-tank rig')
    else:
        old={b.name:b for b in weaponrigs.read_skeleton((ref/'source-rig.skeleton').read_bytes()).bones};new_rig=weaponrigs.read_skeleton(rigpath.read_bytes());new={b.name:b for b in new_rig.bones}
        check(list(old)==list(new) and all(new[n]==old[n] for n in old if n!=shell.name),'walker hierarchy, POV and drivers unchanged except the shell '+base)
        # The bind pose must be the one the game uses: chain the raw file bones independently of the toolkit reader.
        want={b.handle:weaponrigs.flash.bone_world(new_rig,b.handle)[0] for b in new_rig.bones};got=world(s,None,base)
        check(all(np.allclose(got[h][:3,3],want[h],atol=1e-4) for h in want),'bind pose matches the raw skeleton '+base)
        check(new[shell.name].parent==eye.handle and new[shell.name].position==(0,0,0) and new[shell.name].orientation==(0,0,0,1),'shell locked to the eye bone '+base)
        native=(ROOT/'Assets/ModelFixes'/(base+'.vdf')).read_bytes()
        mirror=np.diag([-1.,1.,1.]);expected={p.name:(mirror@np.array(p.matrix[:9]).reshape(3,3).T@mirror).tolist() for p in cp.legacy.read_vdf(native).band(0) if p.name.lower()!='null'};check(rot==expected,'native GEO-local rest rotations independently reproduce '+base);check(shell.name not in rot,'the engine leaves the shell at its bind rotation '+base)
    for path in receipt['outputs']:check(members.get(path)==Path(path).name,'case-correct shipping resource '+path)
    check(np.allclose(origin,meta['povPosition'],atol=1e-9) and np.allclose(R,meta['povBasis'],atol=1e-9),'full native-parent POV chain retained '+base)
    check(eye.name==('CNA11POV' if base=='cvltnk' else base[:2]+'w11POV') and shell.handle==meta['shellHandle'],'correct actual POV/shell '+base)
    modelpath=ROOT/('Assets/Models' if base=='cvltnk' else 'Assets/ModelFixes')/(cfg['resource']+'.mesh');mesh=cp.shared.read_mesh((modelpath))
    check(mesh.skeleton_name in (cfg['resource']+'.skeleton',base+'_cockpit_recoil.skeleton'),'original runtime rig selection, or its weapon-rig skeleton '+base)
    # Pose the shipped skinning on the skeleton the mesh points at: the source rig plus the weapon rig's crgun_* helper bones.
    rs=cp.shared.rig(ROOT/'Assets/Models'/mesh.skeleton_name,cfg['shell'])[0] if mesh.skeleton_name.endswith('_recoil.skeleton') else s;rig_bones=weaponrigs.rig_helper_handles(mesh)
    STAGE=not mesh.skeleton_name.endswith('_recoil.skeleton')  # Source-reproduction checks need the pre-rig stage; they only run for units the weapon rig left untouched.
    check([sub.material_name for sub in mesh.submesh_list]==[cfg['material'],'CRWX_CockpitGlass','CRV/'+base+'HeadHull','CRV/'+base+'SectionBacks'],'four deliberate batches '+base)
    triangles=[];labels=[];data={}
    for sub in mesh.submesh_list:
        d=values(sub);native=posed_data(sub,rs,rot,base);data[sub.material_name]=native;assign=list(sub.bone_assignments());q=d[sub.index_array.reshape(-1,3),:3];p,n,uv,t=d[:,:3],d[:,3:6],d[:,6:8],d[:,8:11]
        check(np.isfinite(d).all() and np.isfinite(native).all(),'finite bind/native attributes '+base)
        check(np.allclose(np.linalg.norm(n,axis=1),1,atol=.004),'unit compiled normals '+base)
        check(np.allclose(np.linalg.norm(t,axis=1),1,atol=.004) and abs((n*t).sum(1)).max()<.004,'orthonormal compiled tangent basis '+base)
        check(len(assign)==len(d) and all(a.weight==1 for a in assign),'one rigid driver per vertex '+base)
        check((np.linalg.norm(np.cross(q[:,1]-q[:,0],q[:,2]-q[:,0]),axis=1)>1e-10).all(),'no degenerate compiled triangles '+base)
        if sub.material_name in (cfg['material'],'CRWX_CockpitGlass'):check(all(a.bone_index==shell.handle for a in assign),'interior/glass follows original cockpit shell '+base)
        else:
            handles=[a.bone_index for a in assign]
            check(set(handles)-rig_bones=={shell.handle},'head pieces follow the eye-locked shell, not arms or legs '+base)
        if not sub.material_name.startswith('CRWX'):
            check(uv.min()>=0 and uv.max()<=1,'bounded compiled UVs '+base);triangles.extend(native[sub.index_array.reshape(-1,3),:3]);labels.extend([sub.material_name]*len(q))
    tr=np.array(triangles);labels=np.array(labels);interior=data[cfg['material']];charts=cp.hw.CRA_CHARTS if cfg['faction']=='cra' else cp.hw.CCA_CHARTS
    fs,*_=cp.shared.rig(ref/'source-full-rig.skeleton',cfg['shell']);fb=world(fs,None,base);fp=world(fs,rot,base);fixtures=np.load(ref/'source-sections.npz');rows=[];backs=[];face_labels=[]
    for record,(name,bone,seed,planes) in zip(meta['sections'],cp.configs(base,origin,R)):
        raw=fixtures[name+'Data'];indices=fixtures[name+'Indices'];ids=fixtures[name+'SourceIds'];T=fp[bone]@np.linalg.inv(fb[bone])
        if base!='cvltnk':
            fit=np.eye(4);fit[:3,3]=meta['fitPolicy']['eyeSpaceOffset'];T=posed[eye.handle]@fit@np.linalg.inv(bind[eye.handle])
        check(np.allclose(T,record['sourcePose'],atol=1e-9),'native source driver transform '+name)
        a,b,audit=cp.sections.section(cp.transform(raw,T),indices,ids,planes,record['capChart']);cap,collapsed,uv_slivers=cp.stable_caps(b[0],record['capChart']);rows.append(a[0]);backs.append(cap);face_labels.extend([name]*(len(a[1])//3))
        check(record['sourceTriangles']==audit['sourceTriangles'] and record['sourceFaceIds']==audit['sourceFaceIds'],'exact intended source faces, not arbitrary material hits '+name)
        check(cuts_match(record['cuts'],audit['cuts']) and all(c['loops']>0 and c['capTriangles']>0 for c in audit['cuts']),'new cut contours explicitly closed '+name)
        check(record['collapsedCapTriangles']==collapsed and record['remappedCapUVSlivers']==uv_slivers,'documented cap quantization '+name)
    if STAGE:
        check(np.allclose(data['CRV/'+base+'HeadHull'],np.concatenate(rows),atol=7e-6),'compiled native-rest source shape/UVs unchanged '+base)
    check(np.allclose(data['CRV/'+base+'SectionBacks'],np.concatenate(backs),atol=7e-6),'compiled explicit cut backs reproduce '+base)
    check(meta['innerShell']['boundaryLoops']==1 and meta['glassPolicy']=='cabin-only' and receipt['glass']['bone']==shell.name,'closed liner, only canopy open, cabin-only glass '+base)
    def cast(yaw,pitch):
        y,p=np.radians(yaw),np.radians(pitch);d=np.column_stack([np.cos(p)*np.sin(y),np.sin(p),np.cos(p)*np.cos(y)])@R.T;return cg.cast(origin,d,tr[:,0],tr[:,1],tr[:,2])
    for pitch,label in [(-80,'floor'),(85,'roof'),(0,'rear')]:
        yaw=np.array([180]) if label=='rear' else np.arange(-180,180,10);dist,_=cast(yaw,np.full(len(yaw),pitch));check(np.isfinite(dist).all(),'one-sided closed '+label+' '+base)
    yaw,pitch=np.meshgrid(np.arange(-10,11,2),np.arange(0,3));dist,_=cast(yaw.ravel(),pitch.ravel());check(np.isinf(dist).all(),'clear central forward aim corridor '+base)
    yaw,pitch=np.meshgrid(np.arange(-45,46),np.arange(-30,31));dist,hit=cast(yaw.ravel(),pitch.ravel());visible=np.isfinite(dist)&(labels[np.maximum(hit,0)]=='CRV/'+base+'HeadHull');check(visible.any(),'actual source surface visible, caps do not satisfy it '+base)
    part_hits={}
    if STAGE:
        face_names=np.array(face_labels);exterior_first=int(np.flatnonzero(labels=='CRV/'+base+'HeadHull')[0]);part_hits={name:int((visible&(face_names[np.clip(hit-exterior_first,0,len(face_names)-1)]==name)).sum()) for name in sorted(set(face_names))}
        for name,hits in part_hits.items():
            if name!='chin':check(hits>0,'intended original surface visible through complete cockpit '+base+' '+name)
    # At this eye the lower helmet is an inward-facing armor back, not proof
    # of visible original outer skin. Keep that cap claim separate and ensure
    # it never hides an instrument (checked independently below).
    if base!='cvltnk':check((np.isfinite(dist)&(labels[np.maximum(hit,0)]=='CRV/'+base+'SectionBacks')).any(),'closed inner head armor visible, not counted as source skin '+base)
    kit=kitchecks.is_kit(cfg['material'])
    if kit:kitchecks.panels(check,meta,mesh.submesh_list[0],base)
    for panel in meta['panels'] if kit else []:
        if not panel['boards']:continue
        p=np.array(panel['points']);grid=np.array([(1-v)*((1-u)*p[0]+u*p[1])+v*((1-u)*p[3]+u*p[2]) for u in (.2,.5,.8) for v in (.2,.5,.8)])@R.T
        distance=np.linalg.norm(grid,axis=1);hitdist,hitface=cg.cast(origin,grid/distance[:,None],tr[:,0],tr[:,1],tr[:,2])
        seen=(labels[np.maximum(hitface,0)]==cfg['material'])&(np.abs(hitdist-distance)<.15)
        check(seen.sum()>=7,'instrument board not hidden by new hull/cap '+base+' '+str(seen.sum())+'/9')
    for panel in [] if kit else meta['panels']:
        p=np.array(panel['instrumentPoints']);u=p[1]-p[0];v=p[3]-p[0];check(abs(np.dot(u,v))<1e-8 and np.allclose(p[2],p[1]+p[3]-p[0]),'planar rectangular instrument insert '+base)
        check(abs(np.linalg.norm(u)/np.linalg.norm(v)-panel['sourceAspect'])<1e-7,'original artwork proportions '+base)
        x0,y0,x1,y1=charts[panel['chart']]
        if panel['section'] is not None:a,b=panel['section'];x0,x1=x0+(x1-x0)*a,x0+(x1-x0)*b
        for point,uv in zip(p@R.T+origin,[(x1,y0),(x0,y0),(x0,y1),(x1,y1)]):check(np.any((np.linalg.norm(interior[:,:3]-point,axis=1)<1e-5)&(np.linalg.norm(interior[:,6:8]-uv,axis=1)<1e-6)),'native-rest compiled chart corner '+base)
        if panel['chart'] in ('switch','service','console'):
            point=p.mean(0)@R.T+origin;delta=point-origin;distance=np.linalg.norm(delta);hitdist,_=cg.cast(origin,(delta/distance)[None,:],tr[:,0],tr[:,1],tr[:,2]);check(abs(hitdist[0]-distance)<.003,'instrument not hidden by new hull/cap '+base)
    if base!='cvltnk':
        # Omitting inverse bind compensation recreates the old tilted shell.
        wrong=cp.transform(interior,posed[shell.handle]@np.linalg.inv(bind[shell.handle]));check(np.abs(wrong[:,:3]-interior[:,:3]).max()>.10,'uncompensated-native-shell negative fixture '+base)
        # Head-pitch diagnostic: camera, visor and controls must move together.
        for angle in (-15,15):
            a=np.radians(angle);c,z=np.cos(a),np.sin(a);pitch=np.array([[1,0,0],[0,c,-z],[0,z,c]]);r2={**rot};head=base[:2]+'w11hed';r2[head]=(np.array(rot[head])@pitch).tolist();p2=world(s,r2,base);o2=p2[eye.handle][:3,3];R2=p2[eye.handle][:3,:3]
            for sub in (mesh.submesh_list[0],mesh.submesh_list[2]):check(np.allclose((posed_data(sub,rs,r2,base)[:,:3]-o2)@R2,(data[sub.material_name][:,:3]-origin)@R,atol=1e-5),'synthetic head pitch preserves cockpit/head relationship '+base)
    material=(ROOT/'Materials'/('CR_'+base+'_cockpit.material')).read_text().split('material CRV/'+base+'SectionBacks')[1];check('EmissiveMap capblack_E.dds' in material,'cut armor never emits '+base)
    src=cg.Sources(game=str(ROOT/'Local/no-game'),cr=str(ROOT));path,kind,_=cg.cockpit_mesh(src,base);check(Path(path).name==cfg['resource']+'.mesh' and kind==('separate' if base=='cvltnk' else 'table'),'actual fixed-table / namespaced routing '+base)
    report.append(dict(base=base,opaqueTriangles=len(tr),sourceCueSamples=part_hits,pov=eye.name,eye=origin.tolist()))
result=dict(checks=checks,units=report)
if '--report' in sys.argv:Path(sys.argv[sys.argv.index('--report')+1]).write_text(json.dumps(result,indent=2)+'\n',newline='\n')
print('LIGHT_WALKER_COCKPITS_PASS',json.dumps(result))
