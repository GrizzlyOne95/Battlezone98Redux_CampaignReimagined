"""Reusable instrument-panel cassette for the tank cockpits.

A cassette is a back plate, a raised front face, an optional recessed scope pit,
a swept bezel rim and eight-sided capped fasteners. `face` is the builder's
face emitter (points, chart, hint, rect, uvs) so the caller chooses the submesh;
`charts` maps chart names to atlas rects for that submesh's material.
"""
import math
import numpy as np
import cockpitframes as frames

def cassette(face,charts,points,chart='switch',rect=None,depth=.012,hole=None):
    p=np.array(points,float);c=p.mean(0);n=np.cross(p[1]-p[0],p[2]-p[0]);n/=np.linalg.norm(n)
    if np.dot(n,-c)<0:n=-n
    back=p+n*.003;front=c+(p-c)*.92+n*depth
    # Instrument art keeps its drawn proportions and covers the whole face.
    # UVs are a flat projection in the face's own plane (u along the top
    # edge, v down), never a corner-to-corner stretch, so a sheared or
    # tapered housing crops the art instead of skewing it. The crop window
    # takes the face's bounding-box aspect (atlases are square, so rect
    # aspect is pixel aspect), growing inside the chart first and cropping
    # the long side only when the chart runs out. Round dials stay round.
    x0,y0,x1,y1=charts[chart] if rect is None else rect;CX0,CY0,CX1,CY1=charts[chart]
    fc=front.mean(0);u=front[0]-front[1];u=u-n*np.dot(u,n);u/=np.linalg.norm(u);v=np.cross(n,u)
    if np.dot(front[2]-front[1],v)<0:v=-v
    st=np.array([((q-fc)@u,(q-fc)@v) for q in front]);(smin,tmin),(smax,tmax)=st.min(0),st.max(0);W,H=smax-smin,tmax-tmin
    F=W/H;lox,hix=sorted((CX0,CX1));loy,hiy=sorted((CY0,CY1))
    sx=1 if x1>=x0 else -1;sy=1 if y1>=y0 else -1;w,h=abs(x1-x0),abs(y1-y0)
    if hole is not None:
        # Centre on the scope opening (fractions of the full chart).
        cx=CX0+(hole[0]+hole[2])/2*(CX1-CX0);cy=CY0+(hole[1]+hole[3])/2*(CY1-CY0)
    else:cx,cy=(x0+x1)/2,(y0+y1)/2
    if F>w/h:w=min(h*F,hix-lox);h=w/F
    else:h=min(w/F,hiy-loy);w=h*F
    cx=min(max(cx,lox+w/2),hix-w/2);cy=min(max(cy,loy+h/2),hiy-h/2)
    x0,x1=cx-sx*w/2,cx+sx*w/2;y0,y1=cy-sy*h/2,cy+sy*h/2
    # Points and UVs from crop fractions (a,b) of the face's bounding box.
    lift=lambda a,b:fc+(smin+a*W)*u+(tmin+b*H)*v
    def frac(q):return (((q-fc)@u-smin)/W,((q-fc)@v-tmin)/H)
    def art(poly):
        pts=[lift(a,b) for a,b in poly];face(pts,chart,hint=n,uvs=[(x0+(x1-x0)*a,y0+(y1-y0)*b) for a,b in poly])
    outline=[frac(q) for q in front]
    if hole is None:art(outline)
    else:
        # Recessed scope: the art is clipped round a real square opening and
        # trim walls step back to the screen; no decal floating on the plate.
        sa,sb=sorted((CX0+f*(CX1-CX0)-x0)/(x1-x0) for f in (hole[0],hole[2]));ta,tb=sorted((CY0+f*(CY1-CY0)-y0)/(y1-y0) for f in (hole[1],hole[3]))
        sa,sb,ta,tb=max(sa,.05),min(sb,.95),max(ta,.05),min(tb,.95)
        side=min((sb-sa)*W,(tb-ta)*H);sm,tm=(sa+sb)/2,(ta+tb)/2;sa,sb,ta,tb=sm-side/W/2,sm+side/W/2,tm-side/H/2,tm+side/H/2
        def clip(poly,k,c,keep):
            out=[]
            for i,P in enumerate(poly):
                Q=poly[(i+1)%len(poly)];ip,iq=keep*(P[k]-c)>=0,keep*(Q[k]-c)>=0
                if ip:out.append(P)
                if ip!=iq:f=(c-P[k])/(Q[k]-P[k]);out.append((P[0]+f*(Q[0]-P[0]),P[1]+f*(Q[1]-P[1])))
            return out
        band=clip(clip(outline,1,ta,1),1,tb,-1)
        for poly in (clip(outline,1,ta,-1),clip(outline,1,tb,1),clip(band,0,sa,-1),clip(band,0,sb,1)):
            if len(poly)>=3:art(poly)
        rim=[lift(sb,ta),lift(sa,ta),lift(sa,tb),lift(sb,tb)];pit=[q-n*.006 for q in rim];mid=np.mean(pit,0)
        for i in range(4):j=(i+1)%4;face([rim[i],rim[j],pit[j],pit[i]],'trim',hint=mid-(rim[i]+rim[j])/2)
        sx0,sy0,sx1,sy1=charts['scope'];face(pit,'scope',hint=n,uvs=[(sx1,sy0),(sx0,sy0),(sx0,sy1),(sx1,sy1)])
    for i in range(4):j=(i+1)%4;face([back[i],back[j],front[j],front[i]],'trim',hint=n)
    frames.sweep(lambda q,c,h,uvs:face(q,c,h,uvs=uvs),charts,list(front),depth*.65,depth*.65,closed=True,pref=n,fillet=.015,frame='frame',body='frame')
    # Real eight-sided, capped fasteners and inset screw slots, not decals
    # floating in the view. These live only on pilot-visible cassettes.
    for corner in front:
        fc=front.mean(0);at=fc+(corner-fc)*.89+n*.001;u=front[1]-front[0];u/=np.linalg.norm(u);v=np.cross(n,u);radius=depth*.25
        ring=[at+radius*(math.cos(i*math.pi/4)*u+math.sin(i*math.pi/4)*v) for i in range(8)]
        face(ring,'frame',hint=n)
        for i in range(8):j=(i+1)%8;face([ring[i],ring[j],ring[j]-n*.002,ring[i]-n*.002],'trim',hint=ring[i]-at)
        face([at-u*radius*.7-v*radius*.12+n*.0002,at+u*radius*.7-v*radius*.12+n*.0002,at+u*radius*.7+v*radius*.12+n*.0002,at-u*radius*.7+v*radius*.12+n*.0002],'trim',hint=n)
    return dict(points=p.tolist(),chart=chart,depth=depth)
