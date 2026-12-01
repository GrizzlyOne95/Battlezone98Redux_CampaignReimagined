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
    # Instrument art keeps its drawn proportions: it fills the largest inset of
    # the face matching the chart's aspect (atlases are square, so rect aspect
    # is pixel aspect) and plain plate fills the margins, so round dials stay
    # round on any housing. Width runs front[1]->front[0], height down to [2].
    x0,y0,x1,y1=charts[chart] if rect is None else rect;X0,_,X1,_=charts[chart]
    def at(s,t,q=front):return (1-t)*((1-s)*q[1]+s*q[0])+t*((1-s)*q[2]+s*q[3])
    W=(np.linalg.norm(front[0]-front[1])+np.linalg.norm(front[3]-front[2]))/2;H=(np.linalg.norm(front[2]-front[1])+np.linalg.norm(front[3]-front[0]))/2
    F=W/H;CX0,CY0,CX1,CY1=charts[chart]
    if rect is not None and hole is None:
        # A crop of a larger chart first grows towards the face aspect, its
        # window sliding to stay inside the chart (so a crop at a chart edge
        # still grows), so the face shows more art, not plate.
        cx,cy=(x0+x1)/2,(y0+y1)/2;w,h=abs(x1-x0),abs(y1-y0);lox,hix=sorted((CX0,CX1));loy,hiy=sorted((CY0,CY1))
        if F>w/h:w=min(h*F,hix-lox)
        else:h=min(w/F,hiy-loy)
        cx=min(max(cx,lox+w/2),hix-w/2);cy=min(max(cy,loy+h/2),hiy-h/2)
        sx=1 if x1>=x0 else -1;x0,x1=cx-sx*w/2,cx+sx*w/2;y0,y1=cy-h/2,cy+h/2
    A=abs(x1-x0)/abs(y1-y0);fs,ft=(A/F,1.) if F>A else (1.,F/A);i0,i1,j0,j1=(1-fs)/2,(1+fs)/2,(1-ft)/2,(1+ft)/2
    art=[at(i1,j0),at(i0,j0),at(i0,j1),at(i1,j1)]
    px0,py0,px1,py1=charts['plate'];pw=px1-px0;ph=py1-py0;pu,pv=(pw,ph/F) if F>1 else (pw*F,ph)
    def margin(s0,t0,s1,t1):
        if s1-s0<1e-4 or t1-t0<1e-4:return
        st=((s1,t0),(s0,t0),(s0,t1),(s1,t1));face([at(*q) for q in st],'plate',hint=n,uvs=[(px0+pu*a,py0+pv*b) for a,b in st])
    margin(0,0,i0,1);margin(i1,0,1,1);margin(i0,0,i1,j0);margin(i0,j1,i1,1)
    if hole is None:face(art,chart,hint=n,uvs=[(x1,y0),(x0,y0),(x0,y1),(x1,y1)])
    else:
        # Recessed scope: the art is four strips round a real opening and
        # trim walls step back to the screen; no decal floating on the plate.
        # The opening is squared about its centre so the round scope stays round.
        def strip(s0,t0,s1,t1):
            st=((s1,t0),(s0,t0),(s0,t1),(s1,t1));face([at(*q,art) for q in st],chart,hint=n,uvs=[(x0+(x1-x0)*a,y0+(y1-y0)*b) for a,b in st])
        sa,sb=sorted((X0+h*(X1-X0)-x0)/(x1-x0) for h in (hole[0],hole[2]));ta,tb=hole[1],hole[3]
        side=min((sb-sa)*A,tb-ta);sm,tm=(sa+sb)/2,(ta+tb)/2;sa,sb,ta,tb=sm-side/A/2,sm+side/A/2,tm-side/2,tm+side/2
        strip(0,0,sa,1);strip(sb,0,1,1);strip(sa,0,sb,ta);strip(sa,tb,sb,1)
        rim=[at(sb,ta,art),at(sa,ta,art),at(sa,tb,art),at(sb,tb,art)];pit=[q-n*.006 for q in rim];mid=np.mean(pit,0)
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
