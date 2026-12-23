"""Stock-layout tank cockpit detailing, using shared codecs and existing atlases."""
import sys as _sys; from pathlib import Path as _Path
_sys.path.insert(0, str(_Path(__file__).resolve().parent))
_sys.path.insert(0, str(_Path(__file__).resolve().parent.parent))  # Tools/ root: shared libs (bzmodellibs, bcdds, ...)
from collections import Counter
import io, math
import numpy as np
import reddevilcockpit as shared
import cockpitframes as frames
import cockpitkit, kitcabins
from bzmodellibs import legacy, legacy_port

CONFIG={
 'nsdf':dict(base='avtank',shell='agr21bda',batch=2,body=0,bodyBone=2,gun=[18],material='CRV/NSDFCockpitKit',kit='avckit',stock='avtank01',exterior='avtank00',width=.98,lip=-.49,front=.91,roof=.62,cut=2.02),
 'bdog':dict(base='bvtank',shell='bgr21bda',batch=0,body=1,bodyBone=2,gun=[1],material='CRV/BlackDogCockpitKit',kit='bvckit',stock='bvtank01',exterior='bvtank00',width=.98,lip=-.35,front=.80,roof=.85,cut=2.02),
 'cca':dict(base='svtank',shell='scz21bda',batch=2,body=0,bodyBone=1,gun=[2,3],gunSource={26:3},material='CRV/CCACockpitKit',kit='svckit',stock='svtank01',exterior='svtank00',charts={'console':(.370,.158,.553,.297),'switch':(.207,.006,.350,.298),'service':(.770,.008,.986,.190),'armor':(.635,.06,.739,.23),'frame':(.635,.06,.739,.23),'trim':(.745,.35,.757,.56),'plate':(.640,.585,.770,.705)},hood=dict(tex='crcca_svhood',x=(-1.9,1.9),z=(3.29,4.82)),width=.76,lip=-.44,front=1.10,roof=.62,cut=1.62),
 'cra':dict(base='cvtnk',shell='CYE21BDA',batch=1,body=0,bodyBone=0,gun=[11],material='CRV/CRACockpitKit',kit='cvckit',stock='cvtnk01',exterior='cvtnk',width=.34,lip=-.43,front=.69,roof=.30,cut=3.95,barrelFrom=.85,gunOffset=(0.,-.40,3.40),gunPitch=24.)}

def native_eye(world,eye,game,base,root):
    """Native local GEO rotation is authoritative; bind translations stay intact."""
    source=legacy_port.AssetSource(folders=[root/'Assets/ModelFixes',root/'Assets/Models'] if root else [],archives=[game/'bzone.zfs',game/'tro_cam.zfs'])
    raw=source(base+'.vdf');assert raw,'native POV reference required'
    record=next(p for p in legacy.read_vdf(raw).parts if p.name==eye.name)
    mirror=np.diag([-1.,1.,1.]);local=mirror@np.array(record.matrix[:9]).reshape(3,3).T@mirror
    parent_r=world[eye.parent.handle][1] if eye.parent is not None else np.eye(3)
    world[eye.handle]=(world[eye.handle][0],parent_r@local)
    return raw

def raw_world(world):
    """shared.rig reads skeletons through the toolkit serializer, which negates X; mesh data keeps raw Ogre X.
    Without this an off-centre eye (CZar, raw x=+0.276) builds the whole cabin mirrored onto the other side."""
    M=np.diag([-1.,1.,1.]);return {h:(M@p,M@r@M) for h,(p,r) in world.items()}

def clip(poly,k,c,sign):
    """Sutherland-Hodgman: keep the part of a 2D polygon with sign*(x[k]-c)>=0."""
    out=[]
    for i in range(len(poly)):
        a,b=poly[i],poly[(i+1)%len(poly)];da,db=sign*(a[k]-c),sign*(b[k]-c)
        if da>=0:out.append(a)
        if da*db<0:out.append(a+(b-a)*da/(da-db))
    out=[q for i,q in enumerate(out) if np.linalg.norm(q-out[i-1])>1e-7]
    out=[q for i,q in enumerate(out) if abs((out[i-1][0]-q[0])*(out[(i+1)%len(out)][1]-q[1])-(out[i-1][1]-q[1])*(out[(i+1)%len(out)][0]-q[0]))>1e-10]
    return np.array(out) if len(out)>=3 else np.zeros((0,2))

def source_part(sub,mask=None):
    vd=sub.vertex_data;p=shared.values(vd,shared.om.VES.POSITION);n=shared.values(vd,shared.om.VES.NORMAL);uv=shared.values(vd,shared.om.VES.TEXTURE_COORDINATES)
    t=shared.values(vd,shared.om.VES.TANGENT)[:,:3] if vd.vertex_declaration.find_by_semantic(shared.om.VES.TANGENT) else np.zeros_like(n)
    tri=sub.index_array.reshape(-1,3);tri=tri if mask is None else tri[mask];used,remap=np.unique(tri,return_inverse=True)
    n=n[used];n/=np.maximum(np.linalg.norm(n,axis=1)[:,None],1e-9);t=t[used];t-=n*(t*n).sum(1)[:,None]
    for i in np.flatnonzero(np.linalg.norm(t,axis=1)<1e-8):t[i]=np.cross(np.eye(3)[np.argmin(abs(n[i]))],n[i])
    t/=np.linalg.norm(t,axis=1)[:,None]
    return np.column_stack([p[used],n,uv[used],t]).astype('<f4'),remap.astype('<u2').reshape(-1),used

def geometry(source,skelpath,faction,game,root):
    import kithardware,combatcockpits      # at build time: combatcockpits itself imports this module
    cfg={'charts':combatcockpits.CRA_CHARTS,**CONFIG[faction]}
    s,w,eye,shell=shared.rig(skelpath,cfg['shell']);native=native_eye(w,eye,game,cfg['base'],root);w=raw_world(w);origin,R=w[eye.handle]
    mesh=shared.read_mesh(source);rows=[];ix=[];parts={};panels=[]
    def emitter(rows,ix,charts):
        def face(points,chart='trim',hint=None,rect=None,uvs=None):
            p=np.array(points,float);n=np.cross(p[1]-p[0],p[2]-p[0]);n/=np.linalg.norm(n);hint=-p.mean(0) if hint is None else np.array(hint)
            if np.dot(n,hint)<0:p=p[::-1];n=-n;uvs=None if uvs is None else uvs[::-1]
            x0,y0,x1,y1=charts[chart] if rect is None else rect
            uv=uvs if uvs is not None else ([(x1,y0),(x0,y0),(x0,y1),(x1,y1)] if len(p)==4 else [(x0+(x1-x0)*(.5+.5*math.cos(i*2*math.pi/len(p))),y0+(y1-y0)*(.5+.5*math.sin(i*2*math.pi/len(p)))) for i in range(len(p))])
            start=len(rows)
            for v,t in zip(p,uv):rows.append([*(origin+R@v),*(R@n),*t])
            for i in range(1,len(p)-1):ix.extend([start,start+i,start+i+1])
        return face
    face=emitter(rows,ix,cfg['charts'])
    # Every cabin is built from its faction's modelled cockpit kit (cockpitkit.py, kitcabins.py).
    hw=kithardware.KitHardware(cfg['base'],cfg['material'],origin,R,cfg['charts']);kit=hw.kit
    kface=lambda points,chart='trim',hint=None,**_:kit.tiled(points,'armor' if chart=='trim' else 'teal',hint=hint)
    if faction=='cca':face=kface
    stock=mesh.submesh_list[cfg['batch']];stockdata,stockix,_=source_part(stock)
    if faction!='cca':parts[cfg['stock']]=(stockdata,stockix)
    if faction!='cca':
        points=(stockdata[:,:3]-origin)@R;tri=stockix.reshape(-1,3)
        if faction=='cra':hw.least,hw.size=.5,.55;replaced=kitcabins.tiger(hw,points,tri)
        else:replaced,hw.walls=kitcabins.grizzly(kit,points,tri,faction)
        keep=np.ones(len(tri),bool);keep[replaced]=False
        if keep.any():parts[cfg['stock']]=source_part(stock,keep)[:2]
        else:del parts[cfg['stock']]
    if faction=='cra':
        # Keep original tiny split-console pit, ceiling and yellow braces.
        # Orthogonal square cassettes sit inside painted backing plates on the
        # tapered stock console bays so neither the lamps nor the dial clip.
        # A continuous filleted tubular canopy arch (cockpitframes.py) clamps
        # the stock upper wing tips down to the lower side walls and back to
        # the rear bulkhead, keeping the side windows wide open at FOV 100+.
        def hface(p,chart='trim',hint=None,uvs=None,wall=False):hw.lining=wall;hw.face(p,chart,hint,uvs);hw.lining=False
        # Continuous tubular front windshield arch: left lower sill -> left A-pillar
        # -> wraps left stock wing outer edge -> upper header behind stock visor ->
        # wraps right stock wing outer edge -> right A-pillar -> right lower sill.
        # Stock upper wing outer tips are slightly asymmetric (+X: 0.246/0.257, -X: -0.233/-0.244).
        arch=[
            ( .310,-.116, .375),  # 0: left lower sill socket
            ( .254, .114, .276),  # 1: left stock wing bottom-front tip
            ( .244, .147, .212),  # 2: left stock wing top-rear tip
            ( .144, .178, .244),  # 3: left inner wing header
            ( .000, .210, .276),  # 4: center overhead header
            (-.151, .178, .244),  # 5: right inner wing header
            (-.231, .147, .212),  # 6: right stock wing top-rear tip
            (-.241, .114, .276),  # 7: right stock wing bottom-front tip
            (-.290,-.116, .375),  # 8: right lower sill socket
        ]
        FW,FD,FF=.018,.018,.016
        fface=lambda q,c,h,uvs=None:hface(q,c,h,uvs=uvs)
        frames.sweep(fface,hw.sweep_charts(),arch,FW,FD,
                     closed=False,pref=(0.,0.,-1.),fillet=FF,steps=3,tile=.18,
                     frame='frame',body='frame',cap='trim')
        node=lambda i:tuple(frames.corner(arch,i,closed=False,radius=FF))
        # Machined contrasting collars at wing-tip and sill joints, plus slim
        # side roof rails and lower sill rails back to the rear bulkhead.
        for sign,i_bot,i_top,i_tip,wx_sill in ((1,0,2,1,.268),(-1,8,6,7,-.283)):
            top_pt=node(i_top);bot_pt=node(i_bot);tip_pt=node(i_tip)
            roof_rear=(sign*.340,.300,-.220)
            sill_rear=(wx_sill,-.004,-.054)
            sill_back=(sign*.340,-.004,-.220)
            # Welded machined collars at the wing-tip and sill nodes.
            frames.collar(fface,hw.sweep_charts(),top_pt,
                          frames.node_axis(arch,i_top,closed=False),FW,FD,(0.,0.,-1.),
                          length=.028,grow=1.28,frame='trim',body='trim',cap='trim')
            frames.collar(fface,hw.sweep_charts(),bot_pt,
                          frames.node_axis(arch,i_bot,closed=False),FW,FD,(0.,0.,-1.),
                          length=.030,grow=1.28,frame='trim',body='trim',cap='trim')
            # Slim side roof rail from upper wing-tip collar back to rear roof corner.
            frames.sweep(fface,hw.sweep_charts(),
                         [frames.inset(top_pt,roof_rear,.010),roof_rear],
                         .016,.016,closed=False,pref=(-sign,0.,0.),fillet=0,tile=.18,
                         frame='frame',body='frame',cap='trim')
            # Slim lower sill rail seated along top edge of stock lower side wall.
            frames.sweep(fface,hw.sweep_charts(),
                         [frames.inset(bot_pt,sill_rear,.010),sill_rear,sill_back],
                         .015,.015,closed=False,pref=(-sign,0.,0.),fillet=.02,steps=2,tile=.18,
                         frame='frame',body='frame',cap='trim')
            # Close the full outer lower side wall at x = +-width (cleanly outboard
            # of the stock wall max |x|=0.332) from the rear bulkhead to the front
            # coaming below the sill rail so side and down looks never see sky
            # under the stock walls or at the z=-0.054 seam.
            hface([sill_back,(sign*.340,-.004,-.054),(sign*.340,-.430,-.054),(sign*.340,-.430,-.220)],'trim',hint=[-sign,0,0])
            hface([(sign*.340,-.004,-.054),(sign*.340,-.120,.375),(sign*.340,-.430,.375),(sign*.340,-.430,-.054)],'trim',hint=[-sign,0,0])
            hface([(sign*.340,-.120,.375),(sign*.340,-.305,.690),(sign*.340,-.430,.690),(sign*.340,-.430,.375)],'trim',hint=[-sign,0,0])
            # Sloped roof brow closing only the narrow gap ABOVE the stock visor
            # and side roof rail so no sky slit shows overhead at FOV 100.
            ox_top=.244 if sign>0 else -.231
            ix_in=.144 if sign>0 else -.151
            # Inner brow: roof front edge down to header behind stock visor.
            hface([(sign*.055,.300,.262),(sign*.231,.300,.262),(ix_in,.174,.246),(sign*.055,.206,.278)],'trim',hint=[0,-.6,-.8])
            # Outer brow: roof front corner to upper wing-tip header.
            hface([(sign*.231,.300,.262),top_pt,(ix_in,.174,.246)],'trim',hint=[0,-.6,-.8])
            # Side roof corner gusset: roof side edge down to the side roof rail.
            hface([(sign*.340,.300,-.220),(sign*.231,.300,.262),top_pt],'trim',hint=[-sign*.5,-.7,-.3])
        # Center brow bridge above the stock overhead block.
        hface([(-.055,.300,.262),(.055,.300,.262),(.055,.206,.278),(-.055,.206,.278)],'trim',hint=[0,-.4,-.9])
    # CCA builds its deck hatch after the real deck crop exists (below).
    # CCA's hatch cupola is closed on its own (above); the others keep the tub and deck slab.
    topology=None;width=cfg['width'];lip=cfg['lip'];front=cfg['front'];roof=cfg['roof']
    if faction!='cca':
        # Continuous inner tub behind instruments, with a rear bulkhead and roof.
        # This patch has exactly ONE intentional window boundary, never little holes.
        shellstart=len(ix);floor=-1.18 if faction!='cra' else -.47;back=-.62 if faction!='cra' else -.22
        rings=[]
        for z in (back,front*.30,front):
            midy=lip+(floor-lip)*.70 if faction=='cra' else floor*.70
            rings.append([(-width,lip,z),(-width*.98,midy,z),(-width*.65,floor,z),(width*.65,floor,z),(width*.98,midy,z),(width,lip,z)])
        length=np.r_[0,np.cumsum(np.linalg.norm(np.diff(np.array(rings[0]),axis=0),axis=1))];length/=length[-1];tx0,ty0,tx1,ty1=cfg['charts']['trim']
        def tubuv(i,z):return (tx0+(tx1-tx0)*length[i],ty0+(ty1-ty0)*(z-back)/(front-back))
        for a,b in zip(rings,rings[1:]):
            for i in range(5):face([a[i],b[i],b[i+1],a[i+1]],uvs=[tubuv(i,a[i][2]),tubuv(i,b[i][2]),tubuv(i+1,b[i+1][2]),tubuv(i+1,a[i+1][2])])
        face(rings[-1]);face(rings[0])
        face([rings[0][0],rings[0][-1],(width,roof,back),(-width,roof,back)])
        face([(-width,roof,back),(width,roof,back),(width*.68,roof,front*.38),(-width*.68,roof,front*.38)])
        shellend=len(ix)
        edges=Counter()
        for tri in np.array(rows)[:,:3][np.array(ix[shellstart:shellend]).reshape(-1,3)]:
            keys=[tuple(np.round(p,6)) for p in tri]
            for i in range(3):edges[tuple(sorted((keys[i],keys[(i+1)%3])))]+=1
        boundary=[e for e,n in edges.items() if n==1];adj={}
        for a,b in boundary:adj.setdefault(a,set()).add(b);adj.setdefault(b,set()).add(a)
        assert max(edges.values())==2 and all(len(v)==2 for v in adj.values())
        seen=set();todo=[next(iter(adj))]
        while todo:
            p=todo.pop()
            if p not in seen:seen.add(p);todo.extend(adj[p]-seen)
        assert len(seen)==len(adj),'only one intentional window boundary'
        topology=dict(triangles=(shellend-shellstart)//3,boundaryEdges=len(boundary),boundaryLoops=1)
        # A bounded solid coaming joins the lower window to the visible hull apron.
        # Grizzly's broader nose needs a continuous lower fairing behind the cut
        # source group; otherwise sky shows through the rear crop beside the horns.
        if faction in ('nsdf','bdog'):
            # NSDF drops further so the slab stays under the widened hull shoulders.
            drop=.30 if faction=='nsdf' else .20
            rear,taper=(2.55,.72) if faction=='nsdf' else (1.85,1.)
            deck=[(-width,lip,front),(width,lip,front),(width*taper,lip-drop*(rear-front)/(1.85-front),rear),(-width*taper,lip-drop*(rear-front)/(1.85-front),rear)]
        else:deck=[(-width,lip,front),(width,lip,front),(width*.90,lip-.075,front+.35),(-width*.90,lip-.075,front+.35)]
        if kit:
            # The kit skins the tub planes with whole metric plates; the plain faces above only prove the closed topology.
            for a in range(shellstart,shellend,3):kit.tiled((np.array([rows[i][:3] for i in ix[a:a+3]])-origin)@R,'armor')
            rows.clear();ix.clear();face=kface
        (kit.tiled(deck,'teal',hint=[0,1,0],u=[1,0,0]) if kit else face(deck,'trim',hint=[0,1,0]));bottom=np.array(deck)-[0,.07,0];face(bottom,hint=[0,-1,0])
        for i in range(4):j=(i+1)%4;face([deck[i],deck[j],bottom[j],bottom[i]],'frame')
    parts[cfg['material']]=(np.array(rows,dtype='<f4'),np.array(ix,dtype='<u2')) if not kit else None      # a kit cabin is filled in at the end; the slot keeps the batch order
    body=mesh.submesh_list[cfg['body']];p=shared.values(body.vertex_data,shared.om.VES.POSITION);n=shared.values(body.vertex_data,shared.om.VES.NORMAL);tri=body.index_array.reshape(-1,3)
    weight=np.zeros(len(p))
    for a in body.bone_assignments():
        if cfg.get('gunSource',{}).get(a.bone_index,a.bone_index) in cfg['gun']:weight[a.vertex_index]+=a.weight
    gun=(weight[tri]>.99).all(1)
    # CRA keeps only the barrel: the breech/mount ahead of it would hang in
    # mid-air once moved forward (it joins a turret that is not in view).
    barrel=gun&(p[tri][:,:,2].min(1)>=cfg['barrelFrom']) if 'barrelFrom' in cfg else gun
    gunpart,gunix,used=source_part(body,barrel);gunweights=[];remap={int(old):i for i,old in enumerate(used)}
    for a in body.bone_assignments():
        if a.vertex_index in remap:gunweights.append((remap[a.vertex_index],cfg.get('gunSource',{}).get(a.bone_index,a.bone_index),a.weight))
    # The stock CRA first-person barrel sits behind CYE11POV. Move it forward
    # as one rigid piece to past the cab front and pitch it down, so the
    # cannon hangs from under the roof block above the aim corridor. The
    # offset was swept offline so the roof hides the cut butt from the eye
    # (Test-TankCockpits checks it); closer to the eye it reads as a slab.
    gunoffset=np.array(cfg.get('gunOffset',(0.,0.,0.)))
    # gunPitch tips the muzzle down (degrees, about the eye X axis through the
    # butt) so a barrel sitting back under the roof angles into view.
    pitch=math.radians(cfg.get('gunPitch',0.))
    if pitch:
        c,sn=math.cos(pitch),math.sin(pitch);Rm=R@np.array([[1,0,0],[0,c,-sn],[0,sn,c]])@R.T
        local=(gunpart[:,:3]-origin)@R;pivot=gunpart[np.argmin(local[:,2]),:3].astype(float)
        gunpart[:,:3]=((gunpart[:,:3]-pivot)@Rm.T+pivot).astype('<f4')
        for col in (3,8):gunpart[:,col:col+3]=(gunpart[:,col:col+3]@Rm.T).astype('<f4')
    gunpart[:,:3]+=(R@gunoffset).astype('<f4')
    parts['CRV/'+cfg['base']+'TankGuns']=(gunpart,gunix)
    # Original-painted front glacis, not the whole exterior. Keep triangle
    # shapes and UVs; one rigid fit gives the low view an actual vehicle surface.
    bodyweight=np.zeros(len(p))
    for a in body.bone_assignments():
        if a.bone_index==cfg['bodyBone']:bodyweight[a.vertex_index]+=a.weight
    grizzly=faction in ('nsdf','bdog')
    # A recognizable Grizzly needs the complete front deck/shoulder group,
    # not just the last upward-facing strip at the tip. Keep its original
    # sloping plate, vents, lamp recesses and bevels as one rigid source piece.
    cut=1.0 if grizzly else cfg['cut'];normal_floor=-1.1 if grizzly else (.15 if faction=='cra' else .25)
    q=p[tri];mask=(q[:,:,2].min(1)>cut)&(abs(q[:,:,0]).max(1)<2.05)&(n[tri].mean(1)[:,1]>normal_floor)&(bodyweight[tri]>.99).all(1)&~gun
    if faction=='cra':
        # Keep the complete 3D front nose (center glacis, upper cheek bevels,
        # and angled 3D side fenders) while excluding the turret above and the
        # exterior visor slot box (|x|<0.32, z<origin+0.912) where the pilot looks.
        qe=(q-origin)@R
        visor_box=(abs(qe[:,:,0]).max(1)<.32)&(qe[:,:,2].max(1)<.912)
        mask&=(qe[:,:,1].max(1)<-.01)&~visor_box
    apron,apronix,used=source_part(body,mask);assert len(apronix)>0,'front hull crop must exist'
    # Owner review: both noses read as ramps climbing toward the aim point. Each plate
    # sits lower with less nose-up pitch (negative lifts the nose), so its far edge drops
    # further below the eye line (see README) while enough real hull stays visible;
    # full nose-down pitch hides it behind the console.
    # For CRA, keep the complete 3D front nose (center glacis + cheek bevels +
    # angled side fenders) and level it by -38 deg so all 18 nose faces stay
    # front-facing from the eye while sitting ahead of the cabin (z >= 0.70 for |x| < 0.35).
    pitch=(-3. if faction=='nsdf' else -15.) if grizzly else (-38. if faction=='cra' else 0.);angle=math.radians(pitch);c,ss=math.cos(angle),math.sin(angle);rotation=np.array([[1.,0,0],[0,c,-ss],[0,ss,c]])
    # NSDF review: the nose read as a narrow wedge, so only its breadth grows.
    spread=1.35 if faction=='nsdf' else 1.;rotation=rotation@np.diag([spread,1.,1.])
    pivot_model=np.array([0.,1.25,1.10]) if grizzly else (apron[:,:3].mean(0) if faction=='cra' else np.zeros(3));pivot=(pivot_model-origin)@R
    local=((apron[:,:3]-origin)@R-pivot)@rotation.T+pivot
    top=(-.54 if faction=='nsdf' else -.44) if grizzly else (-.30 if faction=='cra' else lip-.09)
    near=1.10 if grizzly else (.70 if faction=='cra' else front+.04)
    # CCA shows the real front deck exactly where the exterior has it, around the cupola.
    if faction=='cra':
        dz=near-local[abs(local[:,0])<.35,2].min()
        dy=top-local[abs(local[:,0])<.25,1].max()
        offset=np.array([0.,dy,dz])
    else:
        dz=max(near-local[:,2].min(),0.)
        offset=np.zeros(3) if faction=='cca' else np.array([0.,top-local[:,1].max(),dz])
    transform=np.eye(4);transform[:3,:3]=R@rotation@R.T;transform[:3,3]=pivot_model-transform[:3,:3]@pivot_model+R@offset
    apron[:,:3]=apron[:,:3]@transform[:3,:3].T+transform[:3,3]
    normal=np.linalg.inv(transform[:3,:3]).T if spread!=1 else transform[:3,:3];apron[:,3:6]=apron[:,3:6]@normal.T;apron[:,8:11]=apron[:,8:11]@transform[:3,:3].T
    if spread!=1:
        for k in (3,8):apron[:,k:k+3]/=np.linalg.norm(apron[:,k:k+3],axis=1)[:,None]
    parts['CRV/'+cfg['base']+'TankHull']=(apron,apronix)
    if faction=='cca':
        # Owner review (Total Command layout idea, no assets): the pilot's head sits in a small
        # hatch on the deck nose just behind the muzzle, ~15 cm above the deck. The real deck
        # nose fills the bottom of the view and the real barrel runs overhead. The opening is
        # clipped out of the real deck crop; a sunk tub holds one console, a thin coaming hides
        # the cut, and an open hatch lid behind the head closes the rear and roof out of view.
        x0,x1,z0,z1,bottom,rise,coam=-.28,.28,-.30,.32,-.60,.30,.04
        hloc=(apron[:,:3]-origin)@R;ht=apronix.reshape(-1,3);T=hloc[ht]
        def deck(x,z):
            d=__import__('cockpitglass').cast(np.array([x,.28,z]),np.array([[0,-1.,0]]),T[:,0],T[:,1],T[:,2],front_only=False)[0][0]
            assert np.isfinite(d),'real deck under the hatch';return .28-d
        cut_rows=[];cut_ix=[]
        for t in ht:
            poly=np.column_stack([hloc[t][:,0],hloc[t][:,2],apron[t]])  # x,z then the full vertex row
            if poly[:,0].max()<=x0 or poly[:,0].min()>=x1 or poly[:,1].max()<=z0 or poly[:,1].min()>=z1:pieces=[poly]
            else:
                mid=clip(clip(poly,0,x0,1),0,x1,-1);pieces=[clip(poly,0,x0,-1),clip(poly,0,x1,1)]
                if len(mid):pieces+=[clip(mid,1,z0,-1),clip(mid,1,z1,1)]
            for q in pieces:
                if len(q)<3:continue
                start=len(cut_rows);cut_rows.extend(q[:,2:])
                for i in range(1,len(q)-1):cut_ix.extend([start,start+i,start+i+1])
        apron=np.array(cut_rows,dtype=float);apron[:,3:6]/=np.linalg.norm(apron[:,3:6],axis=1)[:,None]
        apron[:,8:11]-=apron[:,3:6]*(apron[:,8:11]*apron[:,3:6]).sum(1)[:,None];apron[:,8:11]/=np.linalg.norm(apron[:,8:11],axis=1)[:,None]
        if 'hood' in cfg:
            # Owner review: the deck nose was blurry at the exterior livery's ~140 px/m. Its own
            # hood texture is mapped top-down in vehicle space: image top = nose, the cream
            # star rows just ahead of the hatch; x spans the full deck (1.24x wider than tall).
            # Tangent = dP/du = -x and cross(n,t) = -dP/dv, the stock hull's convention.
            (hx0,hx1),(hz0,hz1)=cfg['hood']['x'],cfg['hood']['z']
            apron[:,6]=(hx1-apron[:,0])/(hx1-hx0);apron[:,7]=np.minimum((hz1-apron[:,2])/(hz1-hz0),1)
            apron[:,8:11]=[-1,0,0];apron[:,8:11]-=apron[:,3:6]*(apron[:,8:11]*apron[:,3:6]).sum(1)[:,None]
            apron[:,8:11]/=np.linalg.norm(apron[:,8:11],axis=1)[:,None]
        apron=apron.astype('<f4');apronix=np.array(cut_ix,dtype='<u2');parts['CRV/'+cfg['base']+'TankHull']=(apron,apronix)
        # Opening perimeter (front-right, front-left, rear-left, rear-right), sampled so the
        # coaming follows the real deck; one continuous trim strip runs round it (no repeats).
        corners=[(x1,z1),(x0,z1),(x0,z0),(x1,z0)];K=6;loop=[]
        for i in range(4):
            (ax,az),(bx,bz)=corners[i],corners[(i+1)%4]
            for k in range(K):f=k/K;loop.append((ax+(bx-ax)*f,az+(bz-az)*f))
        def out(x,z):return (x+(coam if x>=x1-1e-9 else -coam if x<=x0+1e-9 else 0),z+(coam if z>=z1-1e-9 else -coam if z<=z0+1e-9 else 0))
        rim=lambda i:[p for q in (loop[i],*[tuple((np.array(loop[i])+loop[(i+j)%len(loop)])/2) for j in (-1,1)]) for p in (q,out(*q))]
        lipy=[max(deck(*p) for p in rim(i))+.02 for i in range(len(loop))];base=[min(deck(x,z),deck(*out(x,z)))-.02 for x,z in loop]
        # The console wall leans back toward the pilot; the rear is behind the head.
        inset=.10
        def lower(x,z):return (x,bottom,z-inset*(z-z0)/(z1-z0))  # front leans back; side walls follow linearly
        kitcabins.czar(kit,corners,loop,lipy,lower,out,base,bottom,coam)
        # Open hatch lid hinged on the rear coaming: its rear plate is the bulkhead behind the
        # head and its top leaf the roof, front edge ~75 deg up (outside the forward view).
        def box(a,b,chart):
            (ax,ay,az),(bx,by,bz)=a,b;c=np.array([(ax+bx)/2,(ay+by)/2,(az+bz)/2])
            for q in ([(ax,ay,az),(bx,ay,az),(bx,by,az),(ax,by,az)],[(ax,ay,bz),(bx,ay,bz),(bx,by,bz),(ax,by,bz)],[(ax,ay,az),(bx,ay,az),(bx,ay,bz),(ax,ay,bz)],[(ax,by,az),(bx,by,az),(bx,by,bz),(ax,by,bz)],[(ax,ay,az),(ax,by,az),(ax,by,bz),(ax,ay,bz)],[(bx,ay,az),(bx,by,az),(bx,by,bz),(bx,ay,bz)]):
                face(q,chart,hint=np.mean(q,0)-c)
        zr=z0-coam;yb=min(lipy[2*K:3*K+1])-.01
        box((x0-coam,yb,zr),(x1+coam,rise+.03,zr+.03),'armor');box((x0-coam,rise,zr+.03),(x1+coam,rise+.03,.08),'armor')
    if faction=='nsdf':
        # The level hull leaves a slit over the coaming; a bulkhead leaning in
        # under the plate's open near edge stops see-through rays.
        hull=((apron[:,:3]-origin)@R)[apronix.reshape(-1,3)];zw,zt=near+.04,near+.10;xs=[];tops=[]
        for x in np.linspace(-2.6,2.6,53):
            dist,_=__import__('cockpitglass').cast(np.array([x,2.,zt]),np.array([[0,-1.,0]]),hull[:,0],hull[:,1],hull[:,2])
            if np.isfinite(dist[0]):xs.append(x);tops.append(2-dist[0]-.003)
        floor_y=lip-drop*(zw-front)/(1.85-front)-.03
        for a in range(len(xs)-1):face([(xs[a],floor_y,zw),(xs[a+1],floor_y,zw),(xs[a+1],tops[a+1],zt),(xs[a],tops[a],zt)],'frame',hint=[0,0,-1])
    if faction=='cra':
        # Closed coaming bulkhead and side cheek fairings joining the front deck
        # flush under the actual rear contour of the 3D CRA front nose, plus an
        # under-hood backing apron so zero sky slits or jagged seams show at the
        # visor-cheek step (|x| ~ 0.31) or between the fenders.
        hull=((apron[:,:3]-origin)@R)[apronix.reshape(-1,3)];zw=front;xs=[];tops=[];zts=[];backs=[];zbs=[]
        zs_probe=np.linspace(front,1.45,77)
        for x in np.linspace(-.78,.78,79):
            for zp in zs_probe:
                dist,_=__import__('cockpitglass').cast(np.array([x,2.,zp]),np.array([[0,-1.,0]]),hull[:,0],hull[:,1],hull[:,2],front_only=False)
                if np.isfinite(dist[0]):
                    zt_hit=min(zp+.03,1.48)
                    d2,_=__import__('cockpitglass').cast(np.array([x,2.,zt_hit]),np.array([[0,-1.,0]]),hull[:,0],hull[:,1],hull[:,2],front_only=False)
                    y_hit=(2-d2[0]) if np.isfinite(d2[0]) else (2-dist[0])
                    zt_use=zt_hit if np.isfinite(d2[0]) else zp
                    zb_hit=min(zt_use+.18,1.55)
                    d3,_=__import__('cockpitglass').cast(np.array([x,2.,zb_hit]),np.array([[0,-1.,0]]),hull[:,0],hull[:,1],hull[:,2],front_only=False)
                    y_back=(2-d3[0]-.015) if np.isfinite(d3[0]) else (y_hit-.04)
                    xs.append(x);tops.append(y_hit-.006);zts.append(zt_use);backs.append(y_back);zbs.append(zb_hit if np.isfinite(d3[0]) else zt_use+.08)
                    break
        floor_y=lip-.04
        for a in range(len(xs)-1):
            face([(xs[a],floor_y,zw),(xs[a+1],floor_y,zw),(xs[a+1],tops[a+1],zts[a+1]),(xs[a],tops[a],zts[a])],'trim',hint=[0,0,-1])
            face([(xs[a],tops[a],zts[a]),(xs[a+1],tops[a+1],zts[a+1]),(xs[a+1],backs[a+1],zbs[a+1]),(xs[a],backs[a],zbs[a])],'trim',hint=[0,1,0])
        # Seal the visor-cutout step (|x| ~ 0.31, z = front..1.02) with a gentle
        # under-visor deck plate tucked below the center glacis so zero sky
        # slivers peek through the step and the front edge never pokes above the glacis.
        face([(-.35,top-.007,zw),(.35,top-.007,zw),(.35,top-.010,1.02),(-.35,top-.010,1.02)],'trim',hint=[0,1,0])
        # Seal the narrow outer cheek gaps between the tub corners and the nose
        # outer edges without poking above the stock lower wing-sills.
        for sign,end_x,end_y,end_z in ((-1,xs[0],tops[0],zts[0]),(1,xs[-1],tops[-1],zts[-1])):
            face([(sign*width,lip,front),(end_x,floor_y,zw),(end_x,end_y,end_z),(sign*width,-.305,front)],'trim',hint=[-sign*.4,.3,-.8])
        parts[cfg['material']]=(np.array(rows,dtype='<f4'),np.array(ix,dtype='<u2'))
    if faction!='cca':kithardware.dress(kit,hw.walls,hw.size)
    parts[cfg['material']]=kit.rows(origin,R)
    meta=dict(faction=faction,base=cfg['base'],pov=eye.name,povPosition=origin.tolist(),povBasis=R.tolist(),shell=shell.name,shellHandle=shell.handle,panels=panels,stockCockpitRetained=cfg['stock'] in parts,stockReplacedTriangles=replaced if faction!='cca' else [],stockTriangles=len(stockix)//3,gunWeights=gunweights,gunBones=cfg['gun'],gunOffset=gunoffset.tolist(),gunPitch=float(cfg.get('gunPitch',0.)),apronSourceIndices=np.flatnonzero(mask).tolist(),apronOffset=offset.tolist(),apronTriangles=len(apronix)//3,innerShell=topology,window=dict(width=width,lip=lip,front=front,roof=roof),nativeVdfSha256=__import__('hashlib').sha256(native).hexdigest())
    if grizzly or faction=='cra':meta.update(apronTransform=transform.tolist(),apronPitchDegrees=pitch,apronPivotModel=pivot_model.tolist(),**(dict(apronSpreadX=spread) if spread!=1 else {}))
    return parts,s,w,eye,shell,meta

def compile_mesh(parts,s,w,eye,shell,base,meta):
    # CCA shows the real exterior gun running out to the muzzle (where shots
    # spawn); fit the weather glass to the cabin alone so it is not stretched.
    key='CRV/'+base+'TankGuns'
    glass_parts={k:v for k,v in parts.items() if k!=key} if meta['faction']=='cca' else None
    raw,glass=shared.mesh_bytes(parts,s,w,eye,shell,skeleton_name=base+'_cockpit.skeleton',glass_parts=glass_parts)
    mesh=shared.oms.MeshSerializer(io.BytesIO(raw)).read()
    guns=next(sub for sub in mesh.submesh_list if sub.material_name=='CRV/'+base+'TankGuns');guns.clear_bone_assignments()
    for v,b,weight in meta['gunWeights']:guns.create_bone_assignment(v,b,weight)
    out=io.BytesIO();shared.oms.MeshSerializer(out).write(mesh)
    return out.getvalue(),glass
