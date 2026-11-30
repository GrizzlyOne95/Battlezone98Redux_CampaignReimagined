"""Purpose-built CRA fighter interior; stock rig and selected gun geometry only."""
import sys as _sys; from pathlib import Path as _Path
_sys.path.insert(0, str(_Path(__file__).resolve().parent))
from pathlib import Path
from collections import Counter
import io,math
import numpy as np
import reddevilcockpit as shared
import tankcockpits as tank
import cockpitsections
import cockpitframes as frames

MATERIAL='CRV/CVFighterCockpit';GUNS='CRV/CVFighterGuns'
SILL_FIT=dict(rearLip=-.34,forwardLip=-.58)
# Pixel-authored rectangles in the 1254-square generated master; inset gutters.
CHARTS={'console':(24,28,1230,397),'switch':(24,436,610,706),'engine':(644,436,1230,706),'armor':(24,743,609,1227),'frame':(720,775,1150,875),'trim':(644,954,1230,1227)}

def rig(path):
    s=shared.oss.SkeletonSerializer(io.BytesIO(Path(path).read_bytes())).read();world={}
    def visit(b):
        if b.handle in world:return world[b.handle]
        q=b.orientation;x,y,z,w=q.x,q.y,q.z,q.w
        r=np.array([[1-2*(y*y+z*z),2*(x*y-z*w),2*(x*z+y*w)],[2*(x*y+z*w),1-2*(x*x+z*z),2*(y*z-x*w)],[2*(x*z-y*w),2*(y*z+x*w),1-2*(x*x+y*y)]])
        p=np.array([b.position.x,b.position.y,b.position.z])
        if b.parent is not None:pp,pr=visit(b.parent);p=pp+pr@p;r=pr@r
        world[b.handle]=(p,r);return p,r
    for b in s.bones():visit(b)
    eye=next(b for b in s.bones() if b.name=='CFL11POV');shell=next(b for b in s.bones() if b.name=='CFL21BDA')
    return s,world,eye,shell

def geometry(source,skeleton_path):
    skeleton,world,eye,shell=rig(skeleton_path);origin,R=world[eye.handle];rows=[];indices=[]
    def face(points,chart='trim',hint=None,uvs=None):
        p=np.array(points,float);normal=np.cross(p[1]-p[0],p[2]-p[0]);normal/=np.linalg.norm(normal)
        hint=-p.mean(0) if hint is None else np.array(hint)
        if np.dot(normal,hint)<0:p=p[::-1];normal=-normal;uvs=None if uvs is None else list(reversed(uvs))
        if uvs is None:
            x0,y0,x1,y1=np.array(CHARTS[chart])/1254
            uvs=[(x0,y1),(x1,y1),(x1,y0),(x0,y0)] if len(p)==4 else [(x0+(x1-x0)*(.5+.5*math.cos(2*math.pi*i/len(p))),y0+(y1-y0)*(.5+.5*math.sin(2*math.pi*i/len(p)))) for i in range(len(p))]
        start=len(rows)
        for v,uv in zip(p,uvs):rows.append([*(origin+R@v),*(R@normal),*uv])
        for i in range(1,len(p)-1):indices.extend([start,start+i,start+i+1])
    NCHARTS={k:tuple(np.array(v)/1254) for k,v in CHARTS.items()}  # frame sweeps take normalized rectangles
    def beam(a,b,width=.032,depth=.045):
        a=np.array(a,float);b=np.array(b,float);axis=b-a;axis/=np.linalg.norm(axis);across=np.cross(axis,[0,1,0] if abs(axis[1])<.92 else [1,0,0]);across/=np.linalg.norm(across);up=np.cross(axis,across)
        ring=[(-.3,-.5),(.3,-.5),(.5,-.3),(.5,.3),(.3,.5),(-.3,.5),(-.5,.3),(-.5,-.3)]
        rings=[[v+across*x*width+up*y*depth for x,y in ring] for v in (a,b)];center=(a+b)/2
        for i in range(8):j=(i+1)%8;p=[rings[0][i],rings[1][i],rings[1][j],rings[0][j]];face(p,'frame',np.mean(p,0)-center)
        face(rings[0],'trim',-axis);face(rings[1],'trim',axis)
    # A low, broad, raked canopy: no central upright or tall generic cage.
    rim=[(-.76,-.33,1.02),(0,-.38,1.28),(.76,-.33,1.02),(.86,.10,.70),(.60,.43,.30),(0,.47,.40),(-.60,.43,.30),(-.86,.10,.70)]
    # One continuous filleted rim; posts and the sill drop land in welded collars on its corners.
    RIM_W,RIM_D,RIM_F=.043,.030,.06;rim_n=frames.loop_normal(rim)
    frames.sweep(face,NCHARTS,rim,RIM_W,RIM_D,closed=True,pref=rim_n,fillet=RIM_F)
    node=lambda i:tuple(frames.corner(rim,i,radius=RIM_F))
    for i in (0,2,3,4,6,7):frames.collar(face,NCHARTS,node(i),frames.node_axis(rim,i),RIM_W,RIM_D,rim_n)
    for sign in (-1,1):
        frames.sweep(face,NCHARTS,[frames.inset(node(3 if sign>0 else 7),(sign*.88,.16,-.55)),(sign*.88,.16,-.55)],.033,.049,fillet=0)
        frames.sweep(face,NCHARTS,[frames.inset(node(4 if sign>0 else 6),(sign*.64,.49,-.55)),(sign*.64,.49,-.55)],.029,.041,fillet=0)
        # Drop the forward/outboard sill below the native barrel sightlines.
        # Keep its closed liner behind it, not a hole cut through the cabin.
        face([(sign*.74,SILL_FIT['forwardLip'],1.02),(sign*.88,SILL_FIT['rearLip'],-.40),(sign*.94,-.72,-.35),(sign*.78,-.72,.91)],'armor')
        frames.sweep(face,NCHARTS,[frames.inset(node(2 if sign>0 else 0),(sign*.74,SILL_FIT['forwardLip'],1.02)),(sign*.74,SILL_FIT['forwardLip'],1.02)],.022,.030,fillet=0)
        face([(sign*.61,-.43,.73),(sign*.84,-.43,.17),(sign*.82,-.68,-.17),(sign*.58,-.68,.39)],'switch' if sign<0 else 'engine')
        beam((sign*.63,-.42,.72),(sign*.85,-.42,.17),.026,.031)
    dash=[(-.61,-.37,1.03),(.61,-.37,1.03),(.56,-.67,.67),(-.56,-.67,.67)]
    x0,y0,x1,y1=np.array(CHARTS['console'])/1254
    face(dash,'console',uvs=[(x1,y0),(x0,y0),(x0,y1),(x1,y1)])
    frames.sweep(face,NCHARTS,dash,.022,.030,closed=True,fillet=.04)
    # Restrained split-nose apron joins the sill, not a full exterior hull merge.
    face([(-.75,-.36,1.04),(0,-.38,1.28),(.75,-.36,1.04),(.56,-.49,1.52),(0,-.53,1.64),(-.56,-.49,1.52)],'armor',hint=[0,1,0])
    # The real capped wing/pod sections replace the old invented gun outriggers.
    shell_start=len(indices);rings=[]
    for z,w,lip in [(-.55,.88,SILL_FIT['rearLip']),(.17,.85,SILL_FIT['forwardLip']),(1.02,.76,SILL_FIT['forwardLip'])]:
        rings.append([(-w,lip,z),(-w*.97,-.72,z),(-w*.66,-1.04,z),(w*.66,-1.04,z),(w*.97,-.72,z),(w,lip,z)])
    # One continuous unwrap across the entire lower tub, not a repeated full
    # panel stamp on every small facet. Shared seam coordinates remain exact.
    profile=np.array(rings[0]);length=np.r_[0,np.cumsum(np.linalg.norm(np.diff(profile,axis=0),axis=1))];length/=length[-1]
    tx0,ty0,tx1,ty1=np.array(CHARTS['trim'])/1254
    def tub_uv(i,z):return (tx0+(tx1-tx0)*length[i],ty0+(ty1-ty0)*(1-(z+.55)/1.57))
    for a,b in zip(rings,rings[1:]):
        for i in range(5):face([a[i],b[i],b[i+1],a[i+1]],'trim',uvs=[tub_uv(i,a[i][2]),tub_uv(i,b[i][2]),tub_uv(i+1,b[i+1][2]),tub_uv(i+1,a[i+1][2])])
    face(rings[0],'trim');face(rings[-1]+[(0,-.38,1.28)],'trim')
    face([rings[0][0],rings[0][-1],(.88,.16,-.55),(.64,.49,-.55),(-.64,.49,-.55),(-.88,.16,-.55)],'trim')
    face([(-.64,.49,-.55),(.64,.49,-.55),(.60,.43,.30),(0,.47,.40),(-.60,.43,.30)],'trim')
    # A single connected inner tub with exactly one intentional canopy loop.
    shell_tri=np.array(rows)[:,:3][np.array(indices[shell_start:]).reshape(-1,3)];edges=Counter()
    for tri in shell_tri:
        keys=[tuple(np.round(p,6)) for p in tri]
        for i in range(3):edges[tuple(sorted((keys[i],keys[(i+1)%3])))]+=1
    boundary=[e for e,n in edges.items() if n==1];adj={}
    for a,b in boundary:adj.setdefault(a,set()).add(b);adj.setdefault(b,set()).add(a)
    assert max(edges.values())==2 and all(len(v)==2 for v in adj.values())
    seen=set();todo=[next(iter(adj))]
    while todo:
        p=todo.pop()
        if p not in seen:seen.add(p);todo.extend(adj[p]-seen)
    assert len(seen)==len(adj),'unintended separate tub opening'
    parts={MATERIAL:(np.array(rows,dtype='<f4'),np.array(indices,dtype='<u2'))}
    # Keep the miniguns UNDER their real wing/pod shells, at native coordinates.
    # A sideways fit would separate their bores from the unchanged shot rays.
    body=shared.read_mesh(source).submesh_list[0];vd=body.vertex_data;p=shared.values(vd,shared.om.VES.POSITION);n=shared.values(vd,shared.om.VES.NORMAL);uv=shared.values(vd,shared.om.VES.TEXTURE_COORDINATES);t=shared.values(vd,shared.om.VES.TANGENT);tri=body.index_array.reshape(-1,3);q=p[tri]
    weights=np.zeros(len(p))
    for a in body.bone_assignments():
        if a.bone_index==0:weights[a.vertex_index]+=a.weight
    keep=(weights[tri]>.99).all(1)&(np.linalg.norm(np.cross(q[:,1]-q[:,0],q[:,2]-q[:,0]),axis=1)>1e-9);raw,ix,_=tank.source_part(body,keep);sections=[];exterior=[];caps=[]
    for sign in (-1,1):
        a,b,audit=cockpitsections.section(raw,ix,np.flatnonzero(keep),[([sign,0,0],.90),([0,0,1],.80)],np.array(CHARTS['trim'])/1254);sections.append(dict(side=sign,**audit));exterior.append(a[0]);caps.append(b[0][:,:8])
    data=np.concatenate(exterior);parts[GUNS]=(data,np.arange(len(data),dtype='<u2'));interior,ii=parts[MATERIAL];capdata=np.concatenate(caps);parts[MATERIAL]=(np.concatenate([interior,capdata]),np.r_[ii,np.arange(len(capdata))+len(interior)].astype('<u2'))
    return parts,skeleton,world,eye,shell,dict(pov=eye.name,povPosition=origin.tolist(),povBasis=R.tolist(),shell=shell.name,shellHandle=shell.handle,gunTriangles=len(data)//3,gunSourceIndices=sorted(set(i for section in sections for i in section['sourceTriangles'])),gunPlacement=dict(inboard=0,up=0,forward=0),wingSections=sections,wingCapTriangles=len(capdata)//3,sillFit=SILL_FIT,rim=np.array(rim).tolist(),innerShell=dict(triangles=len(shell_tri),boundaryEdges=len(boundary),boundaryLoops=1))
