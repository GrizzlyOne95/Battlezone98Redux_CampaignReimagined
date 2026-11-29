-- The real ring-streamed plant streamer; no craft AI setters are available here.
assert(_VERSION=="Lua 5.1")
local checks=0
local function check(v,s) assert(v,s);checks=checks+1 end

-- Sites sit on the +x axis at a given distance from a player at the origin.
-- 1 preplaced (in ring), 2-10 in ring, 11 inside BUILD_MIN, 12 beyond BUILD_MAX, 13 far.
local dists={400,400,400,400,400,400,400,400,400,400,200,500,700}
local sites={}
for i,d in ipairs(dists) do sites[i]={odf="c17tree1",position={d,2,0},label="tree"..i,preplaced=i==1 and 1 or 0} end

local function world()
    local w={now=0,builds=0,removes=0,authority=true,reject=false,players={{x=0,z=0}},
        labels={},alive={},nextHandle=0,
        m={cr17={},openingcindone=true}}
    local env=setmetatable({
        require=function(name) assert(name=="CRJungle17Sites");return {trees=sites} end,
        GetTime=function() return w.now end,
        SetVector=function(x,y,z) return {x=x,y=y,z=z} end,
        BuildObject=function(odf,team,p)
            check(odf=="c17tree1" and team==0,"plants remain neutral")
            check(type(p)=="table" and p.y==2,"plant is built at its site")
            if w.reject then return 0 end
            w.builds=w.builds+1;w.nextHandle=w.nextHandle+1
            w.alive[w.nextHandle]=true;return w.nextHandle
        end,
        IsValid=function(h) return h~=nil and w.alive[h]==true end,
        SetLabel=function(h,label)
            check(not w.labels[label],"live plant never created twice")
            w.labels[label]=h
        end,
        GetHandle=function(label) return w.labels[label] end,
        GetLabel=function(h) for l,v in pairs(w.labels) do if v==h then return l end end end,
        AllObjects=function() return function() return nil end end,
        RemoveObject=function(h)
            check(w.alive[h],"only live plants are removed")
            w.alive[h]=nil;w.removes=w.removes+1
            for l,v in pairs(w.labels) do if v==h then w.labels[l]=nil end end
        end,
    },{__index=_G})
    local module=setfenv(assert(loadfile("Scripts/CRJungleTrees17.lua")),env)()
    w.api={state=function() return w.m end,authority=function() return w.authority end,
        players=function() return w.players end}
    w.new=function() w.T=module.Create(w.api) end
    w.new()
    -- Advance past the cadence and update once.
    w.step=function() w.now=w.now+.1;w.T.Update() end
    return w
end

-- Suppression: guests, intro, mine film, win, fail, shared result.
do
    local w=world();w.now=1
    w.authority=false;w.T.Update();check(w.builds==0,"guests never create gameplay plants")
    w.authority=true;w.m.openingcindone=false;w.T.Update();check(w.builds==0,"intro camera suppresses streaming")
    w.m.openingcindone=true;w.m.minecinstart=true;w.T.Update();check(w.builds==0,"mine film suppresses streaming")
    w.m.minecinstart=false
    for _,k in ipairs{"missionwon","missionfail","coopResult"} do
        w.m[k]=k=="coopResult" and "FailMission" or true
        w.T.Update();check(w.builds==0,k.." suppresses streaming")
        w.m[k]=nil
    end
    check(w.m.cr17.treeStream==nil,"suppressed updates leave no stream state")
    w.T.Update();check(w.builds==3,"streaming starts once nothing suppresses it")
end

-- No players: nothing builds.
do
    local w=world();w.now=1;w.players={}
    w.T.Update();check(w.builds==0,"no players, no plants")
end

-- Ring bounds, per-update cap and cadence.
do
    local w=world();w.now=1
    w.T.Update();check(w.builds==3,"one update builds at most 3 plants")
    w.T.Update();check(w.builds==3,"cadence prevents repeated same-time creation")
    w.now=1.05;w.T.Update();check(w.builds==3,"cadence holds inside 0.08 s")
    for _=1,10 do w.step() end
    check(w.builds==9 and w.m.cr17.treeStream.built==9,"exactly the nine in-ring sites are built")
    check(not w.labels.tree1,"preplaced plant excluded from creation")
    check(not w.labels.tree11,"site inside BUILD_MIN is not built")
    check(not w.labels.tree12,"site beyond BUILD_MAX is not built")
    check(not w.labels.tree13,"far site is not built")
    -- Every player must be beyond BUILD_MIN: a second player 100 m away blocks building.
    local v=world();v.now=1;v.players={{x=0,z=0},{x=300,z=0}}
    v.T.Update();check(not v.labels.tree2 and not v.labels.tree10,"any player inside BUILD_MIN blocks building")
    -- (only tree13, 400 m from the second player, is legitimately in its ring)
    local pre=v.builds
    -- One player in range is enough, a far one does not matter.
    v.players={{x=0,z=0},{x=-5000,z=0}};v.step();check(v.builds==pre+3,"one player within BUILD_MAX is enough")
    -- A failed BuildObject is not recorded, so it is retried.
    local r=world();r.now=1;r.reject=true;r.T.Update()
    check(r.m.cr17.treeStream.built==0 and next(r.m.cr17.treeStream.live)==nil,"rejected build is not recorded")
    r.reject=false;r.step();check(r.builds==3,"rejected build is retried")
end

-- Removal beyond DROP, capped at 4 per update; removed trees may return, dead ones never.
do
    local w=world();w.now=1
    w.T.Update();for _=1,10 do w.step() end
    check(w.builds==9,"setup built nine plants")
    w.players={{x=-400,z=0}}            -- 800 m from the ring sites
    w.step();check(w.removes==4,"one update removes at most 4 plants")
    for _=1,5 do w.step() end
    check(w.removes==9 and w.m.cr17.treeStream.removed==9,"all plants beyond DROP are removed")
    check(w.builds==9,"nothing is built while the player is far")
    -- A plant between BUILD_MAX and DROP stays: player 520 m from the sites.
    local v=world();v.now=1;v.T.Update();for _=1,10 do v.step() end
    v.players={{x=-120,z=0}}            -- 520 m
    for _=1,5 do v.step() end
    check(v.removes==0,"plants inside DROP are kept")
    v.players={{x=-400,z=0},{x=400,z=0}} -- one player still on top of the sites
    for _=1,5 do v.step() end
    check(v.removes==0,"any player within DROP keeps the plant")
    -- Returning rebuilds removed plants; killing one marks it gone for good.
    w.players={{x=0,z=0}};for _=1,10 do w.step() end
    check(w.builds==18,"removed plants are rebuilt when a player returns")
    w.alive[w.labels.tree5]=nil          -- tree5 is destroyed in play
    w.step();w.step()
    check(w.m.cr17.treeStream.gone[5],"destroyed plant is marked gone")
    w.players={{x=-400,z=0}};for _=1,6 do w.step() end
    w.players={{x=0,z=0}};local before=w.builds
    for _=1,10 do w.step() end
    check(w.builds==before+8,"every plant except the dead one returns")
    check(not w.alive[w.labels.tree5],"a dead plant is never rebuilt")
end

-- Save/restore never duplicates a plant.
do
    local w=world();w.now=1
    w.T.Update();for _=1,10 do w.step() end
    check(w.builds==9,"setup built nine plants")
    w.new();w.now=w.now+1;w.T.Update();for _=1,5 do w.step() end
    check(w.builds==9,"runtime reconstruction cannot duplicate plants")
    local saved=w.m.cr17.treeStream
    w.m={cr17={treeStream=saved},openingcindone=true};w.new()
    for _=1,5 do w.step() end
    check(w.builds==9,"restored mission state cannot duplicate plants")
    -- A saved live site whose object vanished across the reload is marked gone.
    w.alive[w.labels.tree3]=nil;w.labels.tree3=nil
    for _=1,5 do w.step() end
    check(w.builds==9 and saved.gone[3],"a plant missing after restore is not rebuilt")
end

-- Legacy saves recorded built sites in `done`; they migrate into `live`.
do
    local w=world();w.now=1
    for _,i in ipairs{2,3} do
        w.nextHandle=w.nextHandle+1;w.alive[w.nextHandle]=true;w.labels["tree"..i]=w.nextHandle
    end
    w.m.cr17.treeStream={cursor=1,done={[2]=true,[3]=true},built=2,nextBuild=0}
    w.T.Update()
    local s=w.m.cr17.treeStream
    check(s.done==nil,"legacy done table is dropped")
    check(type(s.live)=="table" and s.live[2] and s.live[3],"legacy done entries become live")
    check(type(s.gone)=="table" and s.removed==0,"migration seeds gone and removed")
    for _=1,6 do w.step() end
    check(w.builds==7,"migrated sites are not built again")
end

print("misn17 trees: "..checks.." checks passed")
