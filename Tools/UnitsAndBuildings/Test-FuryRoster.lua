assert(_VERSION=="Lua 5.1")
package.path="Scripts/?.lua;"..package.path
local R=require("CRFuryRoster")
local n=0
local function check(ok,why) assert(ok,why);n=n+1 end
-- Missions 17 and 18 spawn through CRMisn17/CRMisn18.Spawn; Test-Misn17Coop.lua and Test-Misn18Coop.lua cover them.
for _,mission in ipairs({17,18}) do
    local state={}
    check(R.Select("boltmine2",state)=="crfmine" and not state.crFuryIndex,"Fury mines use their own definition without consuming a craft slot")
    local fighters,heavies=0,0
    for i=1,12 do
        local old=i%2==0 and "hvsat" or "hvsav"
        local odf=R.Select(old,state)
        if odf=="crfraz" then fighters=fighters+1 else heavies=heavies+1;check(odf==old,"heavy slot preserves original Fury type") end
    end
    check(fighters==8 and heavies==4,"mission "..mission.." has two-thirds light fighters without extra craft")
    local loaded={crFuryIndex=state.crFuryIndex}
    check(R.Select("hvsav",loaded)==R.Select("hvsav",state),"saved counter resumes the same roster")
    local runtime=assert(io.open("Scripts/CRMisn"..mission..".lua","rb")):read("*a")
    check(runtime:find("roster.Select(odf,M)",1,true)~=nil,"mission "..mission.." co-op spawner selects through the roster")
    check(runtime:find("roster.Heavy(",1,true)~=nil,"mission "..mission.." co-op spawner intersperses walker/turret heavies")
    check(runtime:find("roster.DigIn(",1,true)~=nil,"mission "..mission.." co-op runtime digs in idle Fury turrets")
end

-- Heavy interspersal (Missions 17/18): every second kept heavy becomes hvwalk (moving) or hvturr (holding).
do
    local state={}
    check(R.Heavy("crfraz",state,false)=="crfraz" and not state.crFuryHeavyIndex,"light fighters do not consume a heavy slot")
    check(R.Heavy("hvsav",state,false)=="hvsav","1st heavy keeps stock SAV")
    check(R.Heavy("hvsav",state,false)=="hvwalk","2nd moving heavy becomes Fury Walker")
    check(R.Heavy("hvsat",state,true)=="hvsat","3rd heavy keeps stock SAT")
    check(R.Heavy("hvsat",state,true)=="hvturr","4th hold-ground heavy becomes Fury Turret")
    local loaded={crFuryHeavyIndex=state.crFuryHeavyIndex}
    check(R.Heavy("hvsav",loaded,false)==R.Heavy("hvsav",state,false),"saved heavy counter resumes the same cadence")
end

-- Wave support (Mission 14): hvwalk on even waves >= 2; odd waves do not send turrets in mobile waves.
check(R.Support(1)==nil,"wave 1 adds no extra heavy support")
check(R.Support(2)=="hvwalk","wave 2 adds a Fury Walker")
check(R.Support(3)==nil,"odd waves do not add turrets to mobile attack waves")
check(R.Support(4)=="hvwalk","wave 4 adds a Fury Walker")

-- DigIn deploys idle undeployed Fury turrets on a 3 s cadence and prunes dead ones.
do
    local now,deployed,busy,alive,calls=0,{},{},{t1=true,t2=true,t3=false},{}
    local env={
        GetTime=function() return now end,
        IsValid=function(h) return alive[h]~=nil end,
        IsAlive=function(h) return alive[h]==true end,
        IsDeployed=function(h) return deployed[h]==true end,
        IsBusy=function(h) return busy[h]==true end,
        Deploy=function(h) calls[#calls+1]=h;deployed[h]=true end,
        BuildObject=function(odf,team,where)
            assert(odf=="hvturr" and team==6,"PlaceTurret builds hvturr on Fury team")
            alive.t0=true
            return "t0"
        end,
    }
    setmetatable(env,{__index=_G})
    local isolated=setfenv(assert(loadfile("Scripts/CRFuryRoster.lua")),env)()
    local state={}
    local placed=isolated.PlaceTurret(state,6,"post")
    check(placed=="t0" and deployed.t0 and #calls==1,"PlaceTurret builds, tracks, and immediately deploys a defensive turret")
    busy.t2=true
    isolated.Track(state,"w1","hvwalk")
    check(#state.crFuryTurrets==1,"non-turrets are not tracked for DigIn")
    isolated.Track(state,"t1","hvturr")
    isolated.Track(state,"t2","hvturr")
    isolated.Track(state,"t3","hvturr")
    isolated.DigIn(state)
    check(#calls==2 and calls[2]=="t1","idle turret deploys; already deployed, busy, and dead turrets do not")
    check(#state.crFuryTurrets==3,"dead turret is pruned")
    busy.t2=false
    now=1.0;isolated.DigIn(state)
    check(#calls==2,"DigIn respects the 3 s check interval")
    now=3.1;isolated.DigIn(state)
    check(#calls==3 and calls[3]=="t2","newly idle turret deploys on next interval; already deployed turrets are skipped")
end

for _,script in ipairs({"Scripts/misn14cr.lua","Scripts/CRMisn15.lua","Scripts/CRMisn16.lua"}) do
    local src=assert(io.open(script,"rb")):read("*a")
    check(src:find("CRFuryRoster",1,true)~=nil,script.." wires CRFuryRoster")
end
print("Fury roster: "..n.." checks passed")
