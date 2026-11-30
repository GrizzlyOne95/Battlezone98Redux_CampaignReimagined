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
    if hole is None:face(front,chart,rect=rect)
    else:
        # Recessed scope: the face is four strips round a real opening and
        # trim walls step back to the screen; no decal floating on the plate.
        x0,y0,x1,y1=charts[chart] if rect is None else rect;X0,_,X1,_=charts[chart]
        def at(s,t):return (1-t)*((1-s)*front[1]+s*front[0])+t*((1-s)*front[2]+s*front[3])
        def strip(s0,t0,s1,t1):
            st=((s1,t0),(s0,t0),(s0,t1),(s1,t1));face([at(*q) for q in st],chart,hint=n,uvs=[(x0+(x1-x0)*a,y0+(y1-y0)*b) for a,b in st])
        sa,sb=sorted((X0+h*(X1-X0)-x0)/(x1-x0) for h in (hole[0],hole[2]));ta,tb=hole[1],hole[3]
        strip(0,0,sa,1);strip(sb,0,1,1);strip(sa,0,sb,ta);strip(sa,tb,sb,1)
        rim=[at(sb,ta),at(sa,ta),at(sa,tb),at(sb,tb)];pit=[q-n*.006 for q in rim];mid=np.mean(pit,0)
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
