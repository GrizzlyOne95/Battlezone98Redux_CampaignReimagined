"""Continuous cockpit frame members shared by the cockpit builders.

The older builders made each frame edge an independent capped prism, so the
ends of adjacent pieces crossed each other at every corner. `sweep` builds one
continuous octagonal tube along a polyline or closed loop: corners are filleted
and mitred, closed loops wrap without caps, and UVs run along the arc length
(mirror-tiled, with rings at every tile boundary so nothing stretches).
`collar` is a welded node block where a post meets a loop, hiding the post's
end cap the way a real machined frame joint does.

Builders pass their own `face(points, chart, hint, uvs)` callable and chart
rectangles, so their depth remaps and winding rules still apply.
"""
import numpy as np

SECTION=[(-.3,-.5),(.3,-.5),(.5,-.3),(.5,.3),(.3,.5),(-.3,.5),(-.5,.3),(-.5,-.3)]


def _unit(v):
    v=np.asarray(v,float);n=np.linalg.norm(v)
    return v/n if n>1e-12 else v


def loop_normal(points):
    """Newell normal of a (possibly non-planar) closed loop."""
    P=np.asarray(points,float);n=np.zeros(3)
    for a,b in zip(P,np.roll(P,-1,0)):n+=np.cross(a,b)
    return _unit(n)


def node_axis(points,i,closed=True):
    """Bisector tangent of a polyline at vertex i (the direction a collar should run)."""
    P=np.asarray(points,float);n=len(P)
    a=_unit(P[i]-P[(i-1)%n]) if closed or i>0 else None;b=_unit(P[(i+1)%n]-P[i]) if closed or i<n-1 else None
    return _unit((a if a is not None else 0)+(b if b is not None else 0))


def fillet_path(points,closed=False,radius=.08,steps=4):
    """Replace each corner by a quadratic Bezier of at most `radius` (35% of the shorter leg)."""
    P=[np.asarray(p,float) for p in points];n=len(P);out=[]
    for i in range(n):
        if not closed and i in (0,n-1):out.append(P[i]);continue
        a=P[(i-1)%n];b=P[i];c=P[(i+1)%n];la=np.linalg.norm(b-a);lc=np.linalg.norm(c-b)
        din=(b-a)/la;dout=(c-b)/lc
        if radius<=0 or np.dot(din,dout)>.999:out.append(b);continue
        r=min(radius,.35*la,.35*lc);A=b-din*r;B=b+dout*r
        for t in np.linspace(0,1,steps+1):out.append((1-t)**2*A+2*(1-t)*t*b+t*t*B)
    return out


def corner(points,i,closed=True,radius=.08):
    """Where a filleted path actually passes vertex i (the Bezier midpoint).

    Posts and collars must land here, not on the sharp corner, or their ends
    poke outside the rounded member."""
    P=[np.asarray(p,float) for p in points];n=len(P);b=P[i]
    if radius<=0 or (not closed and i in (0,n-1)):return b
    a=P[(i-1)%n];c=P[(i+1)%n];la=np.linalg.norm(b-a);lc=np.linalg.norm(c-b)
    din=(b-a)/la;dout=(c-b)/lc
    if np.dot(din,dout)>.999:return b
    r=min(radius,.35*la,.35*lc)
    return .25*(b-din*r)+.5*b+.25*(b+dout*r)


def inset(start,toward,d=.03):
    """Pull a post's end `d` back along the post so its end cap sits inside a collar."""
    a=np.asarray(start,float);return tuple(a+_unit(np.asarray(toward,float)-a)*d)


def _with_tile_breaks(P,closed,tile):
    """Insert points at every tile boundary so mirrored UVs stay linear inside each face."""
    segs=list(zip(P,P[1:]+([P[0]] if closed else [])));total=sum(np.linalg.norm(b-a) for a,b in segs)
    if closed:
        tile=total/max(2,2*round(total/(2*tile)))  # even tile count: the wrap is seamless
    out=[];s=0.
    for a,b in segs:
        out.append(a);L=np.linalg.norm(b-a);k=np.floor(s/tile+1e-9)+1
        while k*tile<s+L-1e-4:
            if k*tile>s+1e-4:out.append(a+(b-a)*(k*tile-s)/L)
            k+=1
        s+=L
    if not closed:out.append(P[-1])
    return out,tile


def _mirror(x):
    x=x%2.
    return x if x<=1 else 2-x


def sweep(face,charts,points,width,depth,closed=False,pref=None,fillet=.08,steps=4,
          tile=.30,scale=None,eye=(0,0,0),frame='frame',body='armor',cap='trim',caps=True):
    """One continuous octagonal frame member.

    width runs across the member (radially in a loop's plane), depth along `pref`
    (a closed loop's normal by default, else +Y). The side that faces the eye
    most gets the full `frame` strip; the other sides wrap `body` in bands.
    `scale` (one factor per input point, unfilleted paths only) tapers the tube.
    """
    P=[np.asarray(p,float) for p in points]
    if scale is not None:assert fillet<=0 and len(scale)==len(P)
    if pref is None:pref=loop_normal(P) if closed else np.array([0.,1,0])
    pref=_unit(pref)
    if fillet>0:P=fillet_path(P,closed,fillet,steps);S=[1.]*len(P)
    else:S=list(scale) if scale is not None else [1.]*len(P)
    if scale is None:P,tile=_with_tile_breaks(P,closed,tile);S=[1.]*len(P)
    n=len(P);idx=range(n)
    seg=lambda i:_unit(P[(i+1)%n]-P[i])
    rings=[];arc=[0.];axes=[]
    for i in idx:
        ain=seg((i-1)%n) if closed or i>0 else None;aout=seg(i) if closed or i<n-1 else None
        m=_unit((ain if ain is not None else 0)+(aout if aout is not None else 0))
        v=pref-m*np.dot(pref,m)
        if np.linalg.norm(v)<1e-3:v=np.cross(m,[1.,0,0])
        v=_unit(v);u=np.cross(m,v)
        offsets=[(u*x*width+v*y*depth)*S[i] for x,y in SECTION]
        if ain is not None and aout is not None and np.dot(ain,aout)<.9999:
            # Mitre: stretch the bend direction so the section stays true on both legs.
            b=_unit((aout-ain)-m*np.dot(aout-ain,m));stretch=1/max(np.dot(ain,m),.2)-1
            offsets=[o+stretch*np.dot(o,b)*b for o in offsets]
        rings.append([P[i]+o for o in offsets]);axes.append(m)
        if i:arc.append(arc[-1]+np.linalg.norm(P[i]-P[i-1]))
    if closed:arc.append(arc[-1]+np.linalg.norm(P[0]-P[-1]))
    pairs=[(k,(k+1)%n) for k in range(n if closed else n-1)]
    eye=np.asarray(eye,float);facing=np.zeros(8)
    for k,l in pairs:
        c=(np.mean(rings[k],0)+np.mean(rings[l],0))/2
        for i in range(8):
            j=(i+1)%8;q=(rings[k][i]+rings[l][i]+rings[k][j]+rings[l][j])/4
            facing[i]+=np.dot(_unit(q-c),_unit(eye-q))
    front=int(np.argmax(facing))
    for e,(k,l) in enumerate(pairs):
        c=(np.mean(rings[k],0)+np.mean(rings[l],0))/2;u0=_mirror(arc[e]/tile);u1=_mirror(arc[e+1]/tile)
        for i in range(8):
            j=(i+1)%8;q=[rings[k][i],rings[l][i],rings[l][j],rings[k][j]]
            if i==front:x0,y0,x1,y1=charts[frame];va,vb=y1,y0
            else:x0,y0,x1,y1=charts[body];band=(i-front)%8;va=y0+(y1-y0)*band/8;vb=y0+(y1-y0)*(band+1)/8
            ua=x0+(x1-x0)*u0;ub=x0+(x1-x0)*u1
            face(q,frame if i==front else body,np.mean(q,0)-c,[(ua,va),(ub,va),(ub,vb),(ua,vb)])
    if caps and not closed:
        face(rings[0],cap,-axes[0]);face(rings[-1],cap,axes[-1])
    return dict(rings=len(rings),arc=arc[-1],front=front,tile=tile)


def collar(face,charts,center,axis,width,depth,pref,length=.13,grow=1.5,**kw):
    """Welded node block centred on a loop vertex: a short chamfered sleeve over the member."""
    kw.setdefault('frame','trim');kw.setdefault('body','trim')  # machined nodes contrast the rims
    c=np.asarray(center,float);a=_unit(axis);h=length/2
    pts=[c-a*h,c-a*h*.55,c+a*h*.55,c+a*h]
    return sweep(face,charts,pts,width*grow,depth*grow,pref=pref,fillet=0,scale=[.82,1,1,.82],tile=length,**kw)
