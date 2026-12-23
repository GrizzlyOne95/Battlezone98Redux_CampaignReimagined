"""Offline tank cockpit contracts; no retail game installation required."""
# The shipped meshes carry the weapon-rig layer (Build-WeaponRigs.py), which retargets each mesh at <name>_recoil.skeleton; skeleton selectors are compared with that suffix removed.
import sys as _sys; from pathlib import Path as _Path
_sys.path.insert(0, str(_Path(__file__).resolve().parent))
from pathlib import Path
import hashlib,json,sys
import numpy as np
sys.path.insert(0,str(Path(__file__).resolve().parent.parent))
import tankcockpits as cp
import cockpitglass as cg
import kitchecks
import weaponrigs
ROOT=Path(__file__).resolve().parents[2];REF=ROOT/'References/TankCockpits';checks=0
def check(ok,message):
    global checks
    assert ok,message
    checks+=1
members={x['source'].replace('\\','/'):x['runtime'] for x in json.loads((ROOT/'Shipping/shipping.lock.json').read_text(encoding='utf-8-sig'))['files']}
eyes={'nsdf':[0,1.4254159927368164,1.229254961013794],'bdog':[0,.6254140138626099,1.2293000221252441],'cca':[.12000000663101673,1.6200000047683716,3.0999999046325684],'cra':[0,1.7300000190734863,3.5074000358581543]}
report={}
for faction,cfg in cp.CONFIG.items():
    base=cfg['base'];receipt=json.loads((REF/faction/'build.json').read_text());meta=receipt['alignment'];source=ROOT/'Assets/ModelFixes'/(base+'.mesh');skel=ROOT/'Assets/Models'/(base+'_cockpit.skeleton')
    for relative in receipt['outputs']:
        check(members.get(relative)==Path(relative).name,'shipping member '+relative)
    s,w,eye,shell=cp.shared.rig(skel,cfg['shell']);w=cp.raw_world(w);origin,bindR=w[eye.handle];R=np.array(meta['povBasis'])
    check(np.allclose(origin,eyes[faction],atol=1e-8),'exact individual eye position')
    check(np.allclose(R,np.eye(3),atol=2e-5),'native VDF rest POV basis')
    if faction=='cca':check(not np.allclose(bindR,R),'CCA native versus bind orientation fixture is meaningful')
    mesh=cp.shared.read_mesh((ROOT/'Assets/Models'/(base+'_cockpit.mesh')));check(mesh.skeleton_name.replace('_recoil.skeleton','.skeleton')==base+'_cockpit.skeleton','namespaced rig reference')
    helper_parents=weaponrigs.rig_helper_parents(mesh)  # crgun_* helper bone -> the gun bone it hangs from
    STAGE=not weaponrigs.is_rigged(source)  # Source-reproduction checks need the pre-rig stage; they only run for units the weapon rig left untouched.
    if faction=='cca': # only off-centre eye; mirroring is invisible at x=0
      cabin=next(cp.shared.values(sub.vertex_data,cp.shared.om.VES.POSITION) for sub in mesh.submesh_list if sub.material_name==cfg['material'])
      check(abs(cabin[:,0].mean()-origin[0])<.05,'deck hatch centred on the raw-X eye, not mirrored')
    check(len(mesh.submesh_list)==(4 if faction=='cca' else 5),'bounded material batch count (the CZar is all kit, the others keep a stock shell batch)')
    kitsub=next((x for x in mesh.submesh_list if kitchecks.is_kit(x.material_name)),None);check((kitsub is not None)==(faction in ('nsdf','cca')),'NSDF and CCA cabins use their modelled kit')
    if kitsub is not None:report[faction+'Kit']=kitchecks.parts(check,kitsub,faction)
    opaque=[];ranges={};cursor=0
    for sub in mesh.submesh_list:
        vd=sub.vertex_data;p=cp.shared.values(vd,cp.shared.om.VES.POSITION);n=cp.shared.values(vd,cp.shared.om.VES.NORMAL);uv=cp.shared.values(vd,cp.shared.om.VES.TEXTURE_COORDINATES);t=cp.shared.values(vd,cp.shared.om.VES.TANGENT)
        check(np.isfinite(np.column_stack([p,n,uv,t])).all(),'finite vertex data')
        check(np.allclose(np.linalg.norm(n,axis=1),1,atol=.003),'unit normals')
        check(np.allclose(np.linalg.norm(t,axis=1),1,atol=.003),'unit tangents')
        check(abs((n*t).sum(1)).max()<.003,'orthogonal tangent basis')
        tri=p[sub.index_array.reshape(-1,3)];check((np.linalg.norm(np.cross(tri[:,1]-tri[:,0],tri[:,2]-tri[:,0]),axis=1)>1e-10).all(),'nondegenerate triangles')
        if sub.material_name.endswith('TankPanels'):
            # Instrument art keeps its drawn proportions: every triangle mapped
            # wholly inside an art chart is a uniform scale of the square atlas
            # (no oval dials). Metric-tiled plate/trim/frame/hazard are exempt.
            for name in ('scope','pod','switch','service','gauge'):
                x0,y0,x1,y1=cp.tankpanelatlas.CHARTS[name];lo2,hi2=np.minimum((x0,y0),(x1,y1))-1e-4,np.maximum((x0,y0),(x1,y1))+1e-4
                for t in sub.index_array.reshape(-1,3):
                    u2=uv[t][:,:2]
                    if not ((u2>=lo2)&(u2<=hi2)).all():continue
                    D=np.column_stack([u2[1]-u2[0],u2[2]-u2[0]])
                    if abs(np.linalg.det(D))<1e-10:continue
                    sv=np.linalg.svd(np.column_stack([p[t[1]]-p[t[0]],p[t[2]]-p[t[0]]])@np.linalg.inv(D),compute_uv=False)
                    check(sv[0]/sv[1]<1.03,f'undistorted {name} art (UV anisotropy {sv[0]/sv[1]:.2f})')
        weights=list(sub.bone_assignments());check(len(weights)==len(p) and all(a.weight==1 for a in weights),'one normalized skin weight per vertex')
        if sub.material_name.endswith('TankGuns'):
            # The weapon rig re-skins the cut gun pieces to crgun_* helpers hung from the gun bones.
            check({helper_parents.get(a.bone_index,a.bone_index) for a in weights}==set(cfg['gun']),'retain original gun bones, not frozen to shell')
        else:check(all(a.bone_index==shell.handle for a in weights),'stable cockpit shell weights')
        if sub.material_name!='CRWX_CockpitGlass':ranges[sub.material_name]=(cursor,cursor+len(tri));cursor+=len(tri);opaque.append(tri)
    tri=np.concatenate(opaque)
    def cast(yaws,pitch):
        y=np.radians(yaws);p=np.radians(pitch);dirs=np.column_stack([np.cos(p)*np.sin(y),np.full(len(y),np.sin(p)),np.cos(p)*np.cos(y)])@R.T
        return cg.cast(origin,dirs,tri[:,0],tri[:,1],tri[:,2])
    hit=lambda pitch:cast(np.arange(-10,11,2),pitch)
    for pitch in (0,5,10):
        d,k=hit(pitch)[:2]
        # The CZar barrel sits on the exterior muzzle, which is where shots
        # spawn (VDF hardpoint parts; Docs/AGENT_KNOWLEDGE_BASE.md), so it
        # legitimately crosses the corridor's right edge (yaw <= -8; -yaw is
        # screen-right). Nothing else may, and the centre +-6 deg stays clear.
        g=ranges.get('CRV/'+base+'TankGuns',(0,0)) if faction=='cca' else (0,0)
        check(all(np.isinf(x) or (g[0]<=j<g[1] and a<=-8) for a,x,j in zip(np.arange(-10,11,2),d,k)),'clear aiming corridor')
    for pitch,label in [(-80,'floor'),(85,'roof')]:check(np.isfinite(cast(np.arange(-180,180,10),pitch)[0]).all(),'closed '+label)
    check(np.isfinite(cast([180],0)[0]).all(),'closed rear bulkhead')
    if faction!='cca':check(meta['innerShell']['boundaryLoops']==1,'one connected intentional window boundary')
    check(receipt['glass']['bone'].lower()==cfg['shell'].lower() and receipt['glass']['vertices']>0,'refitted weather glass')
    src=cg.Sources(game=str(ROOT/'Local/no-game'),cr=str(ROOT));path,kind,_=cg.cockpit_mesh(src,base);check(kind=='separate' and Path(path).name==base+'_cockpit.mesh','separate first-person resource discovery')
    raw=cp.shared.read_mesh((source))
    if faction!='cca':
        stock=raw.submesh_list[cfg['batch']];new=mesh.submesh_list[0];replaced=meta.get('stockReplacedTriangles',[])
        if faction in ('nsdf','bdog'):check(len(replaced)>0,'Grizzly lower walls and sills rebuilt as panels')
        keep=np.ones(len(stock.index_array)//3,bool);keep[replaced]=False;d,i,_=cp.source_part(stock,keep)
        check(np.array_equal(cp.shared.values(new.vertex_data,cp.shared.om.VES.POSITION),d[:,:3]),'retained stock triangles keep exact positions')
        check(np.array_equal(cp.shared.values(new.vertex_data,cp.shared.om.VES.TEXTURE_COORDINATES),d[:,6:8]),'retained stock triangles keep exact UVs')
        check(np.array_equal(i,new.index_array),'every non-replaced stock shell triangle retained')
    gunsub=next(x for x in mesh.submesh_list if x.material_name.endswith('TankGuns'));body=raw.submesh_list[cfg['body']];weights=np.zeros(body.vertex_data.vertex_count)
    for a in body.bone_assignments():
        if a.bone_index in cfg['gun']:weights[a.vertex_index]+=a.weight
    mask=(weights[body.index_array.reshape(-1,3)]>.99).all(1);d,i,used=cp.source_part(body,mask);fitted=cp.shared.values(gunsub.vertex_data,cp.shared.om.VES.POSITION)
    if STAGE:
        src=d[:,:3].astype(float);a=np.radians(meta.get('gunPitch',0.))
        if a:
            Rm=R@np.array([[1,0,0],[0,np.cos(a),-np.sin(a)],[0,np.sin(a),np.cos(a)]])@R.T;pivot=src[np.argmin(((src-origin)@R)[:,2])];src=(src-pivot)@Rm.T+pivot
        check(np.allclose(fitted,src+R@np.array(meta['gunOffset']),atol=1e-5),'complete original barrel geometry, rigid fit only')
        check(np.array_equal(cp.shared.values(gunsub.vertex_data,cp.shared.om.VES.TEXTURE_COORDINATES),d[:,6:8]),'original barrel UVs')
    hull=next(x for x in mesh.submesh_list if x.material_name.endswith('TankHull'))
    if STAGE:
        mask=np.zeros(len(body.index_array)//3,bool);mask[meta['apronSourceIndices']]=True;d,i,_=cp.source_part(body,mask)
    transform=np.eye(4);transform[:3,3]=R@np.array(meta['apronOffset']);transform=np.array(meta.get('apronTransform',transform))
    if STAGE:
        check(np.allclose(cp.shared.values(hull.vertex_data,cp.shared.om.VES.POSITION),d[:,:3]@transform[:3,:3].T+transform[:3,3],atol=1e-6),'bounded original hull geometry, rigid fit only')
    spread=meta.get('apronSpreadX',1.);rigid=transform[:3,:3]@np.diag([1/spread,1.,1.])
    check(1<=spread<=1.5 and np.allclose(rigid.T@rigid,np.eye(3),atol=1e-6) and abs(np.linalg.det(rigid)-1)<1e-6,'hull fit only widens, never mirrors or skews the real shape')
    if STAGE:
        check(np.array_equal(cp.shared.values(hull.vertex_data,cp.shared.om.VES.TEXTURE_COORDINATES),d[:,6:8]),'real hull paint and UV layout retained')
        normal=d[:,3:6]@np.linalg.inv(transform[:3,:3]);normal/=np.linalg.norm(normal,axis=1)[:,None]
        check(np.allclose(cp.shared.values(hull.vertex_data,cp.shared.om.VES.NORMAL),normal,atol=1e-5),'hull normals follow the geometry')
        check(0<len(i)//3<(500 if faction in ('nsdf','bdog') else 100),'not a whole exterior merge')
    hullhits=0;hull_sides=[0,0];hlo,hhi=ranges[hull.material_name]
    if faction in ('nsdf','bdog'):
        check(len(i)//3==448,'complete Grizzly front group including recess walls and bevels')
        for pitch in range(-31,-9):
            yaws=np.arange(-45,46);dist,hit=cast(yaws,pitch);visible=(hit>=hlo)&(hit<hhi)&np.isfinite(dist);hullhits+=int(visible.sum());hull_sides[0]+=int((visible&(yaws< -10)).sum());hull_sides[1]+=int((visible&(yaws>10)).sum())
        check(hullhits>150 and min(hull_sides)>30,'recognizable real hull visible across both sides of the lower forward view')
        check(np.isfinite(cast(np.array([-25,25]),-23)[0]).all(),'no sky slivers beside the horns at the rear hull join')
        ya,pa=np.meshgrid(np.radians(np.arange(-50,51.)),np.radians(np.arange(-30,-11.)));dirs=np.column_stack([np.cos(pa.ravel())*np.sin(ya.ravel()),np.sin(pa.ravel()),np.cos(pa.ravel())*np.cos(ya.ravel())])@R.T
        front=cg.cast(origin,dirs,tri[:,0],tri[:,1],tri[:,2])[0];both=cg.cast(origin,dirs,tri[:,0],tri[:,1],tri[:,2],front_only=False)[0]
        check(not (np.isinf(front)&np.isfinite(both)).any(),'no see-through into the hull from the pilot eye')
    if faction=='cca':
        # Deck hatch: the real deck nose fills the low forward view, the hatch console the down-look.
        cab=cp.CONFIG['cca']['material'];clo,chi=ranges[cab]
        for pitch in range(-28,-19):
            dist,hit=cast(np.arange(-20,21),pitch);hullhits+=int(((hit>=hlo)&(hit<hhi)&np.isfinite(dist)).sum())
        check(hullhits>280,'real deck nose visible ahead of the hatch')
        check(all(clo<=h<chi for h in cast(np.array([-8,-3,3,8]),-40)[1]),'hatch console (shell or its kit cassettes) fills the down-look')
        above=[(pitch,int(y)) for pitch in range(-24,1,3) for y,h in zip(np.arange(-30,31,5),cast(np.arange(-30,31,5),pitch)[1]) if clo<=h<chi]
        check(not above,'hatch coaming stays below the forward sightline (no cabin geometry above -24 deg within 30 deg of ahead; the lip grazes -26 at the sides)')
    gunhits=0;lo,hi=ranges[gunsub.material_name]
    for pitch in np.arange(-31,32,1):
        dist,hit=cast(np.arange(-45,46,1),pitch);gunhits+=int(((hit>=lo)&(hit<hi)&np.isfinite(dist)).sum())
    if faction=='cra':
        check(100<=gunhits<=800,'CRA barrel clearly visible through the window without filling it')
        # The barrel is cut from the turret: its open butt must stay hidden
        # behind the roof block, so the cannon never floats in the view.
        gp=cp.shared.values(gunsub.vertex_data,cp.shared.om.VES.POSITION);butt=gp[((gp-origin)@R)[:,2]<((gp-origin)@R)[:,2].min()+.02]
        occ=np.concatenate([tri[:lo],tri[hi:]]);d=butt-origin;L=np.linalg.norm(d,axis=1)
        dist=cg.cast(origin,d/L[:,None],occ[:,0],occ[:,1],occ[:,2],front_only=False)[0]
        check((dist<L-.01).all(),'CRA barrel butt hidden from the pilot eye')
    report[faction]=dict(opaqueTriangles=len(tri),gunScreenSamples=gunhits,hullScreenSamples=hullhits,hullSideSamples=hull_sides,materials=len(mesh.submesh_list))
print('TANK_COCKPITS_PASS',checks,json.dumps(report))
