"""Five combat-only cockpit prototypes; shared codecs, faction art, fitted hardware."""
import sys as _sys; from pathlib import Path as _Path
_sys.path.insert(0, str(_Path(__file__).resolve().parent))
from collections import Counter
import math
import numpy as np
import reddevilcockpit as shared
import cockpitframes as frames
import tankcockpits as tank
import scoutcockpits as scout
import cvhrazcockpit as bomber

CCA_CHARTS={'console':(.02,.02,.98,.30),'switch':(.02,.34,.48,.64),'service':(.52,.34,.98,.64),'armor':(.02,.68,.48,.98),'frame':(.52,.68,.98,.80),'trim':(.52,.84,.98,.98)}
CRA_CHARTS={**bomber.CHARTS,'switch':bomber.CHARTS['pilot'],'service':bomber.CHARTS['ordnance']}
# Ratios of the original bitmap crops, before atlas repacking. A square UV
# allocation need not contain square artwork: never fit dials to a trapezoid.
ART_ASPECT={
 'cca':{'console':1219/306,'switch':566/461,'service':618/461},
 'cra':{'console':.96/.30,'switch':.46/.28,'service':.46/.28},
 'nsdf':{'console':1218/296,'switch':595/385,'service':588/385},
 'bdog':{'console':1218/279,'switch':596/476,'service':588/476}}
CONFIG={
 'cvturr':dict(faction='cra',role='turret',shell='CAD21BDA',batch=1,material='CRV/CVBomberCockpit',charts=CRA_CHARTS,stock='cvturr01',exterior='cvturr',width=.86,lip=-.40,front=1.10,roof=.66,back=-.64),
 'svfigh':dict(faction='cca',role='fighter',shell='SFL21bda',batch=2,material='CRV/CCACockpitKit',charts=CCA_CHARTS,stock='svfigh01',exterior='svfigh00',animated=('SFL11ROR','SFL11NFL','SFL11NFR'),bulkheadUV={'SFL11ROR':(12/1024,713/1024,259/1024,792/1024)},width=.72,lip=-.38,front=1.07,roof=.54,back=-.54),
 'svltnk':dict(faction='cca',role='lighttank',shell='slt21ckp',batch=2,material='CRV/CCACockpitKit',charts=CCA_CHARTS,stock='svltnk01',exterior='svltnk00',width=.78,lip=-.44,front=1.34,roof=.59,back=-.60),
 'avhraz':dict(faction='nsdf',role='bomber',shell='ahr21bda',batch=2,material='CRV/NSDFCockpitKit',charts=scout.CHARTS,stock='avhraz01',exterior='avhraz00',width=.98,lip=-.48,front=1.37,roof=.76,back=-.72),
 'bvhraz':dict(faction='bdog',role='bomber',shell='bhr21bda',batch=2,material='CRV/BDogScoutCockpit',charts=scout.CHARTS,stock='bvhraz01',exterior='bvhraz00',width=.98,lip=-.48,front=1.37,roof=.76,back=-.72)}

# Rolling-nose envelope. Steady roll is the strafe gain rollStrafRotator[i]
# (all_decompiled.c:194995 =0.1 rad, :195005 =0.4 rad, chosen by a unit flag at
# :193627); cover the larger, 22.9 deg, rounded up. Clearance keeps a visible gap.
NOSE_ROLL_DEG=23.0
NOSE_CLEARANCE=scout.NOSE_CLEARANCE

def _dot(a,b):return np.einsum('...i,...i',a,b)
def _seg_point(a,b,p):
    d=b-a;t=np.clip(_dot(p-a,d)/np.maximum(_dot(d,d),1e-30),0,1);return np.linalg.norm(a+d*t[...,None]-p,axis=-1)
def _point_tri(p,t):
    a,b,c=t[...,0,:],t[...,1,:],t[...,2,:];n=np.cross(b-a,c-a);nn=np.maximum(_dot(n,n),1e-30);dist=_dot(p-a,n)/nn;q=p-n*dist[...,None];inside=np.ones(q.shape[:-1],bool)
    for u,v in ((a,b),(b,c),(c,a)):inside&=_dot(np.cross(v-u,q-u),n)>=0
    edge=np.minimum(np.minimum(_seg_point(a,b,p),_seg_point(b,c,p)),_seg_point(c,a,p))
    return np.where(inside,np.abs(dist)*np.sqrt(nn),edge)
def _seg_seg(p1,q1,p2,q2):
    d1=q1-p1;d2=q2-p2;r=p1-p2;a=_dot(d1,d1);e=_dot(d2,d2);f=_dot(d2,r);c=_dot(d1,r);b=_dot(d1,d2);den=a*e-b*b
    s=np.where(den>1e-20,np.clip((b*f-c*e)/np.where(den>1e-20,den,1),0,1),0);t=(b*s+f)/np.maximum(e,1e-30)
    s=np.where(t<0,np.clip(-c/np.maximum(a,1e-30),0,1),np.where(t>1,np.clip((b-c)/np.maximum(a,1e-30),0,1),s));t=np.clip(t,0,1)
    return np.linalg.norm(p1+d1*s[...,None]-(p2+d2*t[...,None]),axis=-1)
def _seg_crosses(p,q,t):
    a,b,c=t[...,0,:],t[...,1,:],t[...,2,:];d=q-p;e1=b-a;e2=c-a;h=np.cross(d,e2);det=_dot(e1,h);ok=np.abs(det)>1e-14;inv=1/np.where(ok,det,1);s=p-a
    u=_dot(s,h)*inv;qq=np.cross(s,e1);v=_dot(d,qq)*inv;w=_dot(e2,qq)*inv
    return ok&(u>=0)&(v>=0)&(u+v<=1)&(w>=0)&(w<=1)
def tri_tri(A,B):
    """Exact distance between broadcast triangle stacks (...,3,3); 0 when they intersect."""
    d=np.full(np.broadcast_shapes(A.shape,B.shape)[:-2],np.inf);hit=np.zeros(d.shape,bool)
    for i in range(3):
        j=(i+1)%3;d=np.minimum(d,_point_tri(A[...,i,:],B));d=np.minimum(d,_point_tri(B[...,i,:],A))
        hit|=_seg_crosses(A[...,i,:],A[...,j,:],B)|_seg_crosses(B[...,i,:],B[...,j,:],A)
        for k in range(3):l=(k+1)%3;d=np.minimum(d,_seg_seg(A[...,i,:],A[...,j,:],B[...,k,:],B[...,l,:]))
    return np.where(hit,0.,d)
def rotor_sweep(moving,static,pivot,axis,degrees,clearance):
    """Per static triangle, the least distance (capped at clearance) to the moving
    triangles rolled about pivot/axis through each angle."""
    k=np.asarray(axis,float);k/=np.linalg.norm(k);K=np.array([[0,-k[2],k[1]],[k[2],0,-k[0]],[-k[1],k[0],0]])
    lo=static.min(1)-clearance;hi=static.max(1)+clearance;worst=np.full(len(static),clearance)
    for deg in degrees:
        th=math.radians(deg);M=(moving-pivot)@(np.eye(3)+math.sin(th)*K+(1-math.cos(th))*K@K).T+pivot;mlo=M.min(1);mhi=M.max(1)
        near=np.flatnonzero(((lo<=mhi.max(0))&(hi>=mlo.min(0))).all(1))
        for c in range(0,len(near),64):
            sj=near[c:c+64];si,mi=np.nonzero(((lo[sj,None]<=mhi[None])&(hi[sj,None]>=mlo[None])).all(2))
            if len(si):np.minimum.at(worst,sj[si],tri_tri(static[sj[si]],M[mi]))
    return worst

glass_limit=scout.glass_limit

def source_island(points,triangles,eligible,seed):
    """One complete welded source island, including faces split at UV seams."""
    indices=np.flatnonzero(eligible);parent={int(i):int(i) for i in indices};at={}
    def find(i):
        while parent[i]!=i:parent[i]=parent[parent[i]];i=parent[i]
        return i
    for i in indices:
        for point in points[triangles[i]]:
            key=tuple(np.rint(point*10000).astype(np.int64))
            if key in at:parent[find(int(i))]=find(at[key])
            else:at[key]=int(i)
    nearest=int(indices[np.argmin(np.linalg.norm(points[triangles[indices]]-np.array(seed),axis=2).min(1))]);root=find(nearest)
    return np.array([i in parent and find(i)==root for i in range(len(triangles))])

class Hardware:
    def __init__(self,origin,R,charts,aspects=None):self.origin=origin;self.R=R;self.charts=charts;self.aspects=aspects or {};self.rows=[];self.ix=[];self.panels=[];self.queued=[]
    def face(self,points,chart='trim',hint=None,uvs=None):
        p=np.array(points,float);n=np.cross(p[1]-p[0],p[2]-p[0]);n/=np.linalg.norm(n);hint=-p.mean(0) if hint is None else np.array(hint)
        if np.dot(n,hint)<0:p=p[::-1];n=-n;uvs=None if uvs is None else list(reversed(uvs))
        x0,y0,x1,y1=self.charts[chart]
        if uvs is None:uvs=[(x1,y0),(x0,y0),(x0,y1),(x1,y1)] if len(p)==4 else [(x0+(x1-x0)*(.5+.5*math.cos(i*2*math.pi/len(p))),y0+(y1-y0)*(.5+.5*math.sin(i*2*math.pi/len(p)))) for i in range(len(p))]
        start=len(self.rows)
        for v,uv in zip(p,uvs):self.rows.append([*(self.origin+self.R@v),*(self.R@n),*uv])
        for i in range(1,len(p)-1):self.ix.extend([start,start+i,start+i+1])
    def beam(self,a,b,width=.032,chart='frame'):
        a=np.array(a,float);b=np.array(b,float);axis=b-a;axis/=np.linalg.norm(axis);u=np.cross(axis,[0,1,0] if abs(axis[1])<.9 else [1,0,0]);u/=np.linalg.norm(u);v=np.cross(axis,u)
        profile=[(-.3,-.5),(.3,-.5),(.5,-.3),(.5,.3),(.3,.5),(-.3,.5),(-.5,.3),(-.5,-.3)]
        rings=[[p+u*x*width+v*y*width for x,y in profile] for p in (a,b)];c=(a+b)/2
        for i in range(8):j=(i+1)%8;p=[rings[0][i],rings[1][i],rings[1][j],rings[0][j]];self.face(p,chart,np.mean(p,0)-c)
        self.face(rings[0],'trim',-axis);self.face(rings[1],'trim',axis)
    def sweep_charts(self):return self.charts  # chart rectangles frame sweeps use (a subclass may remap some)
    def rim(self,points,width,fillet=.06):
        """One continuous filleted closed frame loop; later struts that start near a
        corner land in a welded collar there (see strut)."""
        points=[tuple(p) for p in points];n=frames.loop_normal(points)
        self.loop=dict(points=points,width=width,fillet=fillet,normal=n,collared=set())
        frames.sweep(self.face,self.sweep_charts(),points,width,width,closed=True,pref=n,fillet=fillet)
        for args in self.queued:self.strut(*args[0],**args[1])
        self.queued=[]
    def ring(self,points,width,chart='frame',fillet=.06):
        """A closed frame loop that is not the rim (no collars); one continuous sweep."""
        P=[tuple(p) for p in points];body='armor' if chart=='frame' else chart
        frames.sweep(self.face,self.sweep_charts(),P,width,width,closed=True,pref=frames.loop_normal(P),fillet=fillet,frame=chart,body=body)
    def _snap(self,p,toward,reach):
        """If p is near a rim corner, return that corner's filleted point (collared once) pulled in toward the strut."""
        L=getattr(self,'loop',None)
        if L is None:return p
        d=[np.linalg.norm(np.array(q)-p) for q in L['points']];i=int(np.argmin(d))
        if d[i]>reach:return p
        c=frames.corner(L['points'],i,radius=L['fillet'])
        if i not in L['collared']:
            L['collared'].add(i);frames.collar(self.face,self.sweep_charts(),c,frames.node_axis(L['points'],i),L['width'],L['width'],L['normal'])
        return np.array(frames.inset(c,toward,.03))
    def strut(self,points,width,chart='frame',fillet=0.,reach=.12,snap=(True,True)):
        """Open frame member (one sweep through all points); ends near a rim corner snap onto it."""
        if not hasattr(self,'loop') and any(snap):self.queued.append(((points,width),dict(chart=chart,fillet=fillet,reach=reach,snap=snap)));return  # drawn once the rim exists
        P=[np.array(p,float) for p in points]
        if snap[0] and hasattr(self,'loop'):P[0]=self._snap(P[0],P[1],reach)
        if snap[1] and hasattr(self,'loop'):P[-1]=self._snap(P[-1],P[-2],reach)
        body='armor' if chart=='frame' else chart
        frames.sweep(self.face,self.sweep_charts(),P,width,width,fillet=fillet,frame=chart,body=body)
    def cassette(self,p,chart='console',depth=.035,section=None):
        p=np.array(p,float);c=p.mean(0);_,_,axes=np.linalg.svd(p-c);n=axes[-1]
        # Project the authored corner profile to one physical mounting plane.
        # A warped rear quad can cut through its own recessed instrument face.
        p-=(p-c)@n[:,None]*n[None,:]
        if np.dot(n,-c)<0:n=-n
        # Closed wedge housing, recessed glass and a positive-thickness bezel.
        front=c+(p-c)*.94+n*depth;inside=front.mean(0)+(front-front.mean(0))*.92-n*.006
        for i in range(4):
            j=(i+1)%4;self.face([p[i],p[j],front[j],front[i]],'armor',hint=np.mean([p[i],front[j]],axis=0)-c);self.face([front[i],front[j],inside[j],inside[i]],'trim',hint=n)
        frames.sweep(self.face,self.sweep_charts(),list(front),.009,.009,closed=True,pref=n,fillet=.01,frame='frame',body='frame')
        self.face(p,'trim',hint=-n)
        x0,y0,x1,y1=self.charts[chart]
        if section is not None:a,b=section;x0,x1=x0+(x1-x0)*a,x0+(x1-x0)*b
        aspect=self.aspects.get(chart,(x1-x0)/(y1-y0))*(1 if section is None else section[1]-section[0])
        # Largest centered rectangular insert within the convex housing. Keep
        # its physical axes orthogonal and its aspect equal to source artwork;
        # the surrounding tapered area is plain metal, not skewed instruments.
        center=inside.mean(0);u=inside[1]-inside[0];u/=np.linalg.norm(u)
        v=inside[3]-inside[0];v-=u*np.dot(u,v);v/=np.linalg.norm(v)
        corners=np.array([-u*aspect-v,u*aspect-v,u*aspect+v,-u*aspect+v])*.5
        scale=float('inf')
        for i in range(4):
            edge=inside[(i+1)%4]-inside[i];inward=np.cross(n,edge)
            if np.dot(inward,center-inside[i])<0:inward=-inward
            distance=np.dot(inward,center-inside[i]);limit=-(corners@inward).min()
            if limit>1e-12:scale=min(scale,distance/limit)
        instrument=center+corners*scale*.96
        for i in range(4):j=(i+1)%4;self.face([inside[i],inside[j],instrument[j],instrument[i]],'armor',hint=n)
        self.face(instrument,chart,uvs=[(x1,y0),(x0,y0),(x0,y1),(x1,y1)])
        # Tangible screw caps at the four corners (no embossed huge bolts).
        u=p[1]-p[0];u/=np.linalg.norm(u);v=np.cross(n,u)
        for corner in front:
            at=front.mean(0)+(corner-front.mean(0))*.96+n*.001;r=.004
            cap=[at+r*(math.cos(i*math.pi/4)*u+math.sin(i*math.pi/4)*v) for i in range(8)];self.face(cap,'frame',hint=n)
            for i in range(8):j=(i+1)%8;self.face([cap[i],cap[j],cap[j]-n*.003,cap[i]-n*.003],'trim',hint=cap[i]-at)
        self.panels.append(dict(chart=chart,points=p.tolist(),depth=depth,section=section,instrumentPoints=instrument.tolist(),sourceAspect=aspect))
    def fairing(self,a,b,width=.28,height=.15):
        rings=[]
        for c in (np.array(a),np.array(b)):rings.append([c+[x*width,y*height,0] for x,y in [(-.5,-.5),(.5,-.5),(.5,.5),(-.5,.5)]])
        c=np.mean(rings,axis=(0,1))
        for i in range(4):j=(i+1)%4;p=[rings[0][i],rings[1][i],rings[1][j],rings[0][j]];self.face(p,'armor' if i==2 else 'trim',hint=np.mean(p,0)-c)
        self.face(rings[0],hint=[0,0,-1]);self.face(rings[1],hint=[0,0,1])
    def enclosure(self,cfg):
        start=len(self.ix);w=cfg['width'];lip=cfg['lip'];front=cfg['front'];back=cfg['back'];roof=cfg['roof'];floor=-1.15 if cfg['role']=='bomber' else -.98
        rings=[]
        for z,width in [(back,w*1.08),(.15,w*1.03),(front,w)]:rings.append([(-width,lip,z),(-width*.98,floor*.72,z),(-width*.66,floor,z),(width*.66,floor,z),(width*.98,floor*.72,z),(width,lip,z)])
        length=np.r_[0,np.cumsum(np.linalg.norm(np.diff(np.array(rings[0]),axis=0),axis=1))];length/=length[-1];tx0,ty0,tx1,ty1=self.charts['trim']
        def uv(i,z):return (tx0+(tx1-tx0)*length[i],ty0+(ty1-ty0)*(z-back)/(front-back))
        for a,b in zip(rings,rings[1:]):
            for i in range(5):
                points=[a[i],b[i],b[i+1],a[i+1]]
                if cfg['role']=='fighter' and i in (0,4):self.face(points,'armor')
                else:self.face(points,uvs=[uv(i,a[i][2]),uv(i,b[i][2]),uv(i+1,b[i+1][2]),uv(i+1,a[i+1][2])])
        self.face(rings[0]);self.face(rings[-1]);self.face([rings[0][0],rings[0][-1],(w*1.08,roof,back),(-w*1.08,roof,back)])
        self.face([(-w*1.08,roof,back),(w*1.08,roof,back),(w*.63,roof,front*.30),(-w*.63,roof,front*.30)],'armor' if cfg['role']=='fighter' else 'trim')
        # Prove this inner liner has only the single intended canopy opening.
        tris=np.array(self.rows)[:,:3][np.array(self.ix[start:]).reshape(-1,3)];edges=Counter()
        for tri in tris:
            keys=[tuple(np.round(p,6)) for p in tri]
            for i in range(3):edges[tuple(sorted((keys[i],keys[(i+1)%3])))]+=1
        boundary=[e for e,n in edges.items() if n==1];adj={}
        for a,b in boundary:adj.setdefault(a,set()).add(b);adj.setdefault(b,set()).add(a)
        assert max(edges.values())==2 and all(len(v)==2 for v in adj.values());seen=set();todo=[next(iter(adj))]
        while todo:
            p=todo.pop()
            if p not in seen:seen.add(p);todo.extend(adj[p]-seen)
        assert len(seen)==len(adj)
        return dict(triangles=len(tris),boundaryLoops=1,boundaryEdges=len(boundary))
    def part(self):return np.array(self.rows,dtype='<f4'),np.array(self.ix,dtype='<u2')

def geometry(source,skelpath,base,game,root):
    cfg=CONFIG[base];s,w,eye,shell=shared.rig(skelpath,cfg['shell']);native=tank.native_eye(w,eye,game,base,root);origin,R=w[eye.handle];h=__import__('kithardware').hardware(cfg['material'],base,origin,R,cfg['charts'],ART_ASPECT[cfg['faction']]);role=cfg['role'];width=cfg['width'];front=cfg['front'];lip=cfg['lip'];roof=cfg['roof']
    # Different structural silhouettes, not a generic shared canopy.
    if role=='turret':
        rim=[(-.86,-.40,1.10),(.86,-.40,1.10),(.93,.34,.62),(.57,.65,.39),(-.57,.65,.39),(-.93,.34,.62)]
        # Two low independent fire-control stations and a dropped selector bank.
        for sign in (-1,1):
            h.cassette([(sign*.13,-.42,1.04),(sign*.73,-.39,.98),(sign*.71,-.67,.61),(sign*.16,-.69,.66)],'switch' if sign>0 else 'service',.04)
            h.strut([(sign*.91,.32,.63),(sign*1.00,.38,-.64)],.038)
        h.cassette([(-.15,-.71,.64),(.15,-.71,.64),(.13,-.88,.15),(-.13,-.88,.15)],'service',.028)
    elif role=='fighter':
        # The real nose (ROR, VDF class 66) rolls about its own z, which is the
        # eye's z (HoverCraft::UpdateGimbals, all_decompiled.c:193638-193651),
        # and its flat rear bulkhead starts at eye z 1.151. A roll keeps z, so
        # nothing static may reach past that plane less 2.5 cm: the windscreen
        # tip, the side fairings and the bridge used to sit inside the nose.
        rim=[(-.72,-.38,front),(0,-.41,front),(.72,-.38,front),(.81,.16,.66),(.44,.53,.30),(-.44,.53,.30),(-.81,.16,.66)]
        h.cassette([(-.55,-.40,1.04),(.55,-.40,1.04),(.49,-.68,.72),(-.49,-.68,.72)],'console',.032)
        for sign in (-1,1):
            h.cassette([(sign*.54,-.48,.72),(sign*.70,-.46,.12),(sign*.65,-.72,-.09),(sign*.47,-.72,.48)],'switch' if sign>0 else 'service',.022)
            h.strut([(sign*.81,.16,.66),(sign*.82,.24,-.54)],.030)
            # Worn knee armor and foot trays break up the former uninterrupted
            # black liner. Physical ribs/tread retain dark recesses, not glow.
            h.cassette([(sign*.69,-.76,-.38),(sign*.63,-.76,.71),(sign*.47,-.93,.71),(sign*.52,-.93,-.38)],'armor',.014)
            h.cassette([(sign*.08,-.957,-.20),(sign*.40,-.957,-.20),(sign*.40,-.84,.64),(sign*.08,-.84,.64)],'armor',.012)
            for z in (.04,.18,.32,.46):
                y=-.957+(z+.20)*(.117/.84)+.027
                h.beam((sign*.11,y,z),(sign*.37,y,z),.018,'trim')
            h.beam((sign*.72,-.475,-.42),(sign*.695,-.475,.96),.024)
            for z in (-.33,.12,.58):h.beam((sign*.722,-.515,z),(sign*.70,-.69,z),.018)
    elif role=='lighttank':
        rim=[(-.78,-.44,1.34),(0,-.47,1.50),(.78,-.44,1.34),(.89,.29,.78),(.48,.58,.48),(-.48,.58,.48),(-.89,.29,.78)]
        # Characteristic armored asymmetric work stations, no giant X over aim.
        h.cassette([(-.60,-.47,1.29),(.18,-.47,1.29),(.17,-.70,.91),(-.56,-.70,.91)],'console',.045,section=(0,.64))
        h.cassette([(.24,-.48,1.27),(.66,-.43,1.16),(.63,-.76,.78),(.25,-.76,.91)],'switch',.045)
        for sign in (-1,1):
            h.cassette([(sign*.62,-.52,.87),(sign*.79,-.47,.15),(sign*.76,-.77,-.10),(sign*.54,-.79,.60)],'service' if sign>0 else 'switch',.025)
            h.strut([(sign*.89,.29,.78),(sign*.88,.35,-.60)],.038)
    else:
        # Thunderbolt: a tall tapered bomber screen and split side desks keep
        # its angular, open bomb-aiming pit; the scout canopy is not reused.
        rim=[(-.98,-.48,1.37),(0,-.45,1.64),(.98,-.48,1.37),(1.03,.20,.94),(.48,.75,.58),(-.48,.75,.58),(-1.03,.20,.94)]
        # The Black Dog chart places a round dial just beyond the left console.
        left_console=(0,.30) if cfg['faction']=='bdog' else (0,.33)
        for sign in (-1,1):
            h.cassette([(sign*.19,-.49,1.35),(sign*.81,-.47,1.18),(sign*.77,-.79,.73),(sign*.17,-.80,.91)],'console',.035,section=left_console if sign>0 else (.70,1.))
            h.cassette([(sign*.77,-.54,.75),(sign*.94,-.49,-.04),(sign*.88,-.88,-.28),(sign*.64,-.91,.52)],'switch' if sign>0 else 'service',.03)
            h.strut([(sign*1.03,.20,.94),(sign*1.06,.31,-.72)],.036)
            h.strut([(sign*.48,.75,.58),(sign*.60,.82,-.72)],.029)
            h.fairing((sign*.85,-.55,1.27),(sign*1.36,-.66,1.87),.30,.18)
        h.cassette([(-.17,-.84,.90),(.17,-.84,.90),(.14,-1.03,.10),(-.14,-1.03,.10)],'service',.025)
    h.rim(rim,.031 if role!='lighttank' else .041)
    for sign in (-1,1):
        h.strut([(sign*width,lip,front),(sign*width*1.08,lip,cfg['back'])],.043)
        h.strut([(sign*width*.63,roof,front*.30),(sign*width*1.08,roof,cfg['back'])],.031)
    topology=h.enclosure(cfg)
    # Closed bridge behind the selected exterior cut. No sky crack behind nose.
    # The fighter's is only a short sill: its nose rolls just ahead of it.
    if role=='fighter':h.fairing((0,lip-.055,front),(0,lip-.064,front+.05),width*2,.12)
    else:h.fairing((0,lip-.055,front),(0,lip-.18,front+.72),width*2,.12)
    parts={cfg['material']:h.part()}
    # Small warning strips reuse the stock cockpit paint, without duplicating
    # its instruments or stretching a single stripe over a whole pillar.
    hazard=(.166,.20,.313,.94) if cfg['faction'] in ('nsdf','bdog') else ((.008,.025,.180,.96) if cfg['faction']=='cca' else (.006,.01,.130,.96))
    legacy=Hardware(origin,R,{'trim':hazard})
    for sign in (-1,1):
        if role=='bomber':points=[(sign*.963,-.47,1.358),(sign*1.002,-.47,1.358),(sign*1.023,-.16,1.145),(sign*.984,-.16,1.145)]
        # Fighter strips sit on the eye-facing front wall, not on the bridge.
        elif role=='fighter':points=[(sign*(width-.12),lip-.03,front-.006),(sign*(width-.055),lip-.03,front-.006),(sign*(width-.055),lip-.26,front-.006),(sign*(width-.12),lip-.26,front-.006)]
        else:points=[(sign*(width-.12),lip-.018,front+.04),(sign*(width-.055),lip-.018,front+.04),(sign*(width-.055),lip-.080,front+.26),(sign*(width-.12),lip-.080,front+.26)]
        legacy.face(points)
    parts[cfg['stock']]=legacy.part()
    body=shared.read_mesh(source).submesh_list[0];p=shared.values(body.vertex_data,shared.om.VES.POSITION);tri=body.index_array.reshape(-1,3);q=p[tri];pieces=[];exterior=[];indices=[];weights=list(body.bone_assignments())
    skin=[]
    def piece(label,bones,mask,pitch=0,target_top=None,near=None,inboard=0,cap_rear=False,bone=None,offset=(0,0,0),bulkhead=None):
        boneweight=np.zeros(len(p))
        for a in weights:
            if a.bone_index in bones:boneweight[a.vertex_index]+=a.weight
        area2=np.linalg.norm(np.cross(q[:,1]-q[:,0],q[:,2]-q[:,0]),axis=1)
        keep=(boneweight[tri]>.99).all(1)&mask&(area2>1e-9);data,ix,used=tank.source_part(body,keep);assert len(ix)>0,label
        angle=math.radians(pitch);c,ss=math.cos(angle),math.sin(angle);rot=np.array([[1,0,0],[0,c,-ss],[0,ss,c]],float);local=(data[:,:3]-origin)@R;center=np.array([0.,0.,local[:,2].min()]);local=(local-center)@rot.T+center
        delta=np.array([-np.sign(local[:,0].mean())*inboard,0 if target_top is None else target_top-local[:,1].max(),0 if near is None else near-local[:,2].min()])+offset;T=np.eye(4);T[:3,:3]=R@rot@R.T;T[:3,3]=origin+R@(center-rot@center+delta)-T[:3,:3]@origin
        data[:,:3]=data[:,:3]@T[:3,:3].T+T[:3,3];data[:,3:6]=data[:,3:6]@T[:3,:3].T;data[:,8:11]=data[:,8:11]@T[:3,:3].T
        caps=[]
        if cap_rear:
            # Source cannon is open on its normally buried rear mounting plane.
            # Close each real boundary loop, rather than hiding it two-sided.
            edge_counts=Counter();points={}
            for face in data[ix.reshape(-1,3),:3]:
                keys=[tuple(np.rint(v*10000).astype(np.int64)) for v in face]
                points.update(zip(keys,face))
                for i in range(3):edge_counts[tuple(sorted((keys[i],keys[(i+1)%3])))]+=1
            edges={edge for edge,count in edge_counts.items() if count==1};adj={}
            for a,b in edges:adj.setdefault(a,set()).add(b);adj.setdefault(b,set()).add(a)
            assert all(len(neighbors)==2 for neighbors in adj.values()),'rear cap must have simple closed boundary loops'
            while edges:
                a,b=next(iter(edges));loop=[a];previous=a;current=b;edges.remove(tuple(sorted((a,b))))
                while current!=loop[0]:
                    loop.append(current);nxt=next(x for x in adj[current] if x!=previous);edges.remove(tuple(sorted((current,nxt))));previous,current=current,nxt
                polygon=np.array([points[key] for key in loop]);localpoly=(polygon-origin)@R
                assert np.ptp(localpoly[:,2])<1e-4,'only planar rear mount openings are capped'
                h.face(localpoly,'armor',hint=[0,0,-1]);caps.append(localpoly.tolist())
        remapped=0
        if bulkhead is not None:
            # The stock hull buries this piece's rear bulkhead, so its atlas cell
            # is black; from the canopy eye it reads as a black hole. Map the
            # flat rear faces (on their own copied vertices) to a plain panel.
            t=ix.reshape(-1,3).astype(np.int64);loc=(data[:,:3]-origin)@R;n=np.cross(loc[t[:,1]]-loc[t[:,0]],loc[t[:,2]]-loc[t[:,0]]);n/=np.linalg.norm(n,axis=1)[:,None]
            rear=(n[:,2]<-.95)&(loc[t][:,:,2].max(1)<loc[:,2].min()+.01);assert rear.any(),label
            old=np.unique(t[rear]);new=len(data)+np.arange(len(old));t[rear]=new[np.searchsorted(old,t[rear])];copy=data[old].copy()
            lo,hi=loc[old].min(0),loc[old].max(0);u0,v0,u1,v1=bulkhead;f=(loc[old,:2]-lo[:2])/(hi[:2]-lo[:2])
            # Flat panel: face normal (eye -z) and tangent along +u (eye +x), not
            # the smoothed side-wall basis of the old black cell.
            copy[:,6]=u0+f[:,0]*(u1-u0);copy[:,7]=v1-f[:,1]*(v1-v0);copy[:,3:6]=-R[:,2];copy[:,8:11]=R[:,0];data=np.vstack([data,copy]).astype('<f4');ix=t.reshape(-1).astype('<u2');remapped=len(copy)
        start=sum(len(x) for x in exterior);assert start+len(data)<65536,'16-bit exterior indices'
        # bone=None freezes the piece to the shell. A named bone skins the
        # piece to the same-named cockpit bone, which the engine poses from the
        # VDF GEO each frame (hover gimbals, types 66/67). Only a translation is
        # allowed: the piece then swings about the native pivot.
        if bone is not None:assert pitch==0 and target_top is None and near is None and not inboard and np.allclose(T[:3,:3],np.eye(3)),label;skin.append(dict(bone=bone,vertices=[start,start+len(data)]))
        indices.extend((ix+start).tolist());exterior.append(data);pieces.append(dict(label=label,bones=bones,sourceIndices=np.flatnonzero(keep).tolist(),transform=T.tolist(),triangles=len(ix)//3,rearCaps=caps,skin=bone,uvRemapVertices=remapped))
    if role=='turret':
        # Four guns flank the eye: one high and one low on each side. Keep
        # the complete pod geometry at native coordinates, not on the sill.
        for sign,bone in [(1,4),(-1,7)]:piece('native '+str(sign)+' high/low gun pod',[bone],np.ones(len(tri),bool))
    elif role=='fighter':
        # The deck between canopy and nose belongs to the body (SFL11BDA),
        # which is rigid with the eye, so faces turned away from the eye can
        # never be seen. Ogre culls clockwise by default, so visible faces have
        # n.(eye-a) > 0 (rays from outside the stock hull hit those first). Keep only the strip ahead of and wholly below the eye (the canopy spine would block the aim corridor).
        handles={b.name:b.handle for b in s.bones()}
        local=(q-origin)@R;facing=np.einsum('ij,ij->i',np.cross(q[:,1]-q[:,0],q[:,2]-q[:,0]),origin-q[:,0])>0
        deck=facing&(local[:,:,2].min(1)>.3)&(local[:,:,1].max(1)<-.02)
        # Owner review: the stock deck rails (|x| .15-.24 m, z .31-.95) and slats
        # (|x| .24-.49 m, z .92-1.04) read as bars sticking out at the pilot over the
        # front wall, with their low ends as wedges at its corners. Hide them from the
        # cockpit view only; the centre strip and outboard edges stay.
        ax=np.abs(local[:,:,0]);deck&=~((ax.min(1)>.14)&(ax.max(1)<.5))
        # Player report: what is left of this deck (a 20-triangle centre strip) floats as a
        # detached sliver on top of the nose, ahead of the canopy frame. The nose bulkhead
        # and the tub already close that gap, so the strip is dropped unless cfg['deck'] is set.
        if cfg.get('deck',False):piece('native BDA deck ahead of canopy (eye-facing)',[handles['SFL11BDA']],deck)
        # The nose (ROR, VDF class 66) is the hover gimbal and the nacelles
        # (class 67) hang from it, so all three move: keep them whole, at
        # native positions, on their own bones. From the real eye the nose
        # sits low and centred; the nacelles show at the screen edges.
        for name in cfg.get('animated',()):piece('animated '+name,[handles[name]],np.ones(len(tri),bool),bone=name,offset=cfg.get('animatedOffset',(0,0,0)),bulkhead=cfg.get('bulkheadUV',{}).get(name))
    elif role=='lighttank':
        piece('Stoli front glacis',[1],q[:,:,2].min(1)>2.50,-8,-.56,1.55)
        piece('Stoli side cannon, native position',[2],np.ones(len(tri),bool),cap_rear=True)
        # The red gun casing is in the BODY batch, not the cannon bone. Keep
        # its complete source island rather than presenting two bare cylinders
        # on an invented white bracket. Native positions and UVs are unchanged.
        bodyweight=np.zeros(len(p))
        for assignment in weights:
            if assignment.bone_index==1:bodyweight[assignment.vertex_index]+=assignment.weight
        housing=source_island(p,tri,(bodyweight[tri]>.99).all(1),[-1.7,3.039,-1.5])
        piece('Stoli original red gun housing',[1],housing)
    else:piece('Thunderbolt sloped bow',[1],q[:,:,2].min(1)>3.25,-16,-.36,1.62)
    parts['CRV/'+base+'CombatExterior']=(np.concatenate(exterior),np.array(indices,dtype='<u2'))
    mount=None
    if role=='fighter':
        # CR hardpoint mount (Build-HardpointMounts.py): its own atlas, so its
        # own batch. Copied whole, at its native position, on the nose bone it
        # is welded to, so it rolls with the nose exactly as on the exterior.
        sub=next((x for x in shared.read_mesh(source).submesh_list if x.material_name==base+'_hpmount'),None)
        if sub is not None:
            owners={a.bone_index for a in sub.bone_assignments() if a.weight>0};names={b.handle:b.name for b in s.bones()}
            assert len(owners)==1 and all(a.weight>.99 for a in sub.bone_assignments()),'hardpoint mount must be rigid on one bone'
            data,ix,_=tank.source_part(sub);mount=dict(material='CRV/'+base+'CombatHpmount',bone=names[owners.pop()],triangles=len(ix)//3)
            parts[mount['material']]=(data,ix)
    jets=None
    if role=='fighter':
        # CR thruster housings (<unit>_nacjet, Build-NacelleJets.py) hang under the wings, on the
        # wing (class 67) bones. Player report: when strafing lifts a wing the housing shows and
        # the cockpit had none. Copied whole, at native positions and UVs, each vertex on the
        # bone it is skinned to on the exterior, so they swing with the wings. The housing is open
        # only on its top, which is buried in the wing; fan-cap that opening so it is closed.
        sub=next((x for x in shared.read_mesh(source).submesh_list if x.material_name==base+'_nacjet'),None)
        if sub is not None:
            owner={}
            for a in sub.bone_assignments():
                assert a.weight>.99 and owner.setdefault(a.vertex_index,a.bone_index)==a.bone_index,'nacelle jet must be rigid per vertex'
            data,ix,used=tank.source_part(sub);handles=np.array([owner[int(i)] for i in used]);rows=[list(r) for r in data];tris=ix.reshape(-1,3).tolist();ec=Counter();pt={}
            for t in tris:
                ks=[tuple(np.rint(data[i,:3]*10000).astype(np.int64)) for i in t]
                for i in range(3):pt.setdefault(ks[i],t[i]);ec[tuple(sorted((ks[i],ks[(i+1)%3])))]+=1
            adj={}
            for a,b in (e for e,c in ec.items() if c==1):adj.setdefault(a,[]).append(b);adj.setdefault(b,[]).append(a)
            assert all(len(v)==2 for v in adj.values()),'nacelle jet openings must be simple loops'
            seen=set();capped=0;extra=[]
            for start in adj:
                if start in seen:continue
                loop=[start];seen.add(start);cur=start
                while True:
                    nxt=[x for x in adj[cur] if x not in seen]
                    if not nxt:break
                    cur=nxt[0];seen.add(cur);loop.append(cur)
                src=[pt[k] for k in loop];pos=data[src,:3];assert np.ptp(pos[:,1])<.05,'only the buried top opening is capped'
                base0=len(rows);c=pos.mean(0)
                for i in src:rows.append([*data[i,:3],0,1,0,*data[i,6:8],1,0,0]);extra.append(handles[src[0]])
                rows.append([*c,0,1,0,*data[src,6:8].mean(0),1,0,0]);extra.append(handles[src[0]]);ci=len(rows)-1
                for i in range(len(loop)):
                    a,b=base0+i,base0+(i+1)%len(loop);tri=[ci,a,b]
                    if np.cross(np.array(rows[a][:3])-c,np.array(rows[b][:3])-c)[1]<0:tri=[ci,b,a]
                    tris.append(tri);capped+=1
            handles=np.concatenate([handles,np.array(extra,int)]) if extra else handles
            arr=np.array(rows,dtype='<f4');assert len(arr)<65536
            parts['CRV/'+base+'CombatNacjet']=(arr,np.array(tris,dtype='<u2').reshape(-1));jets=dict(material='CRV/'+base+'CombatNacjet',boneRuns=[[int(k),len(list(g))] for k,g in __import__('itertools').groupby(handles.tolist())],triangles=len(tris),capTriangles=capped)
    parts[cfg['material']]=h.part()
    meta=dict(base=base,role=role,pov=eye.name,povPosition=origin.tolist(),povBasis=R.tolist(),shell=shell.name,shellHandle=shell.handle,innerShell=topology,rim=rim,panels=h.panels,exteriorPieces=pieces,exteriorSkin=skin,mountSkin=mount,jetSkin=jets,nativeVdfSha256=__import__('hashlib').sha256(native).hexdigest())
    if skin:
        # The rolling nose keeps its eye z, so the static tub must end short of
        # the nose's rearmost plane (less NOSE_CLEARANCE); glass is clamped to it.
        a,b=skin[0]['vertices'];nose=np.concatenate(exterior)[a:b,:3];meta['noseClearZ']=float(((nose-origin)@R)[:,2].min()-NOSE_CLEARANCE)
        for name in (cfg['material'],cfg['stock']):assert (((parts[name][0][:,:3]-origin)@R)[:,2]<=meta['noseClearZ']).all(),name+' reaches into the rolling nose'
    return parts,s,w,eye,shell,meta

def part_bones(parts,skeleton,shell,meta):
    """Per-vertex skin handles for the exterior batch: shell, except animated pieces."""
    if not meta['exteriorSkin']:return None
    name='CRV/'+meta['base']+'CombatExterior';handles=np.full(len(parts[name][0]),shell.handle);by_name={b.name:b.handle for b in skeleton.bones()}
    for entry in meta['exteriorSkin']:a,b=entry['vertices'];handles[a:b]=by_name[entry['bone']]
    result={name:handles};mount=meta.get('mountSkin')
    if meta.get('jetSkin'):result[meta['jetSkin']['material']]=np.repeat([k for k,n in meta['jetSkin']['boneRuns']],[n for k,n in meta['jetSkin']['boneRuns']])
    if mount:result[mount['material']]=np.full(len(parts[mount['material']][0]),by_name[mount['bone']])
    return result
def glass_parts(parts,meta):
    """Glass fitting set: animated pieces move, so they must not shape the shell glass."""
    if not meta['exteriorSkin']:return None
    name='CRV/'+meta['base']+'CombatExterior';data,index=parts[name];moving=np.zeros(len(data),bool)
    for entry in meta['exteriorSkin']:a,b=entry['vertices'];moving[a:b]=True
    tri=index.reshape(-1,3);fit={**parts,name:(data,tri[~moving[tri].any(1)].reshape(-1))}
    if meta.get('mountSkin'):fit.pop(meta['mountSkin']['material'])
    if meta.get('jetSkin'):fit.pop(meta['jetSkin']['material'])
    return fit
