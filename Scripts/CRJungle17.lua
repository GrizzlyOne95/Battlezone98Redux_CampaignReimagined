-- Achilles jungle weather director. Every peer renders the same authored sites;
-- only the campaign leader reads mission state, picks a storm level and
-- announces lightning. Builds no gameplay objects and never changes AI or
-- mission objectives.
--
-- Levels follow the mission, not a clock:
--   0 clearing   a result has latched
--   1 rain       opening approach
--   2 downpour   towers falling (deepens with each loss)
--   3 storm      all towers or the mine field gone; lightning
--   4 tempest    converter overload or the factory falls; frequent lightning
local okDamage,Damage=pcall(require,"CRFloraDamage")
if not okDamage then Damage=nil end
local Jungle={}
local LEVELS=4
function Jungle.Create(api)
    local x=api.exu
    local Weather=require("CRWeather")
    local Presets=require("CRWeatherPresets")
    local Sites=require("CRJungle17Sites")
    -- Ground cover batches: one StaticGeometry per mesh and 1024 m cell (one region each), not one
    -- per generator tile. Draw calls, not triangles, set the cost: crbench measured the same plants
    -- at +2.3 ms/frame in 192 m regions and +0.6 ms in 1024 m ones. A cell keeps damage rebuilds small.
    local GROUP_ORIGIN,GROUP_CELL={x=2048,y=0,z=99328},2048
    local Groups={}
    do
        local byKey={}
        for _,layer in ipairs(Sites.layers or {}) do
            local distance=layer.distance or 260
            for _,p in ipairs(layer.instances) do
                local cx=math.floor((p[1]-GROUP_ORIGIN.x)/GROUP_CELL)
                local cz=math.floor((p[3]-GROUP_ORIGIN.z)/GROUP_CELL)
                local key=layer.mesh.."|"..distance.."|"..cx.."|"..cz
                local g=byKey[key]
                if not g then
                    g={name="CR17/Jungle/"..(#Groups+1),mesh=layer.mesh,distance=distance,instances={}}
                    byKey[key]=g;Groups[#Groups+1]=g
                end
                g.instances[#g.instances+1]=p
            end
        end
    end
    local Splash=require("CRSplash")
    local Glass=require("CRWetGlass")
    local Templates=require("CRParticleTemplates")
    local E=require("Environment")
    local Foliage=require("CRFoliageWind")
    local Wake=require("CRWake")
    local WadeStep=require("CRWadeStep")
    local J={Initialized=false,Enabled=true}
    local state,level,intensity,windSpeed,bearing,nextLayer,groups,waters,mist,error
    local flash,flashAt,flashPower,thunder,thunderAt,fallVolume,nextRain,nextFalls
    local floraNames={}
    local clouds,baseSky,nextSync
    local skyStorm,skyRain,boltDir -- the CR_achillessky dome's eased weather (J.SkyState)
    local boltsSeen=0 -- bolts applied on this peer, for diagnostics
    local function copy(v)
        if type(v)~="table" then return v end
        local t={};for k,a in pairs(v) do t[k]=copy(a) end;return t
    end
    local SPEED={2,4,7,11,15}
    local mistSource=Presets.Presets.VenusDenseAtmosphere and Presets.Presets.VenusDenseAtmosphere.precipitation[1]
    for i=0,LEVELS do
        local f=i/LEVELS
        local p=copy(Presets.Presets.AcidRainVisual)
        p.name="AchillesJungle"..i;p.sky=nil;p.lightning=nil
        p.wind={x=.04+.2*f,y=-1,z=.03+.12*f};p.windSpeed=SPEED[i+1]
        p.gusts={period=14-6*f,depth=.1+.35*f}
        p.fog={r=.20-.06*f,g=.31-.07*f,b=.44-.05*f,fogStart=30-15*f,fogEnd=320-170*f}
        p.ambient={r=.24-.08*f,g=.36-.08*f,b=.52-.08*f}
        p.diffuse={r=.50-.24*f,g=.66-.24*f,b=.85-.24*f};p.sunPowerScale=.9-.6*f
        local rain=p.precipitation[1].emitters[0]
        rain.rate=60+420*f
        local a=.3+.2*f
        rain.color={start={r=.8,g=.8,b=.8,a=a},finish={r=.65,g=.65,b=.65,a=a/3}}
        -- Ground mist pools in hollows; one system name lets every level retarget it.
        if mistSource then
            local m=copy(mistSource)
            m.system="cr17_wx_basin_mist"
            local alpha=string.format("%.2f",.12+.28*f)
            m.affectors[0]={
                colour0="0.60 0.75 0.90 0.00",
                colour1={"0.60 0.75 0.90 0.00","0.60 0.75 0.90 "..alpha},
                colour2={"0.54 0.68 0.84 0.00","0.54 0.68 0.84 "..string.format("%.2f",(.12+.28*f)*.7)},
                colour3="0.52 0.64 0.80 0.00",
            }
            p.precipitation[#p.precipitation+1]=m
        end
        Presets.Presets[p.name]=p
    end
    local function call(name,...)
        if type(x[name])~="function" then return nil end
        return x[name](...)
    end
    local function safe(name,...)
        if type(x[name])~="function" then return nil end
        local ok,r=pcall(x[name],...)
        if ok then return r end
    end
    -- StartSound returns nothing and takes a handle, not a place: stop by file
    -- name, and turn the pilot's distance into the volume.
    local function stopSound(file) if type(StopSound)=="function" then pcall(StopSound,file) end end
    local function volumeAt(px,pz,range)
        local me=type(GetPlayerHandle)=="function" and GetPlayerHandle()
        if not me or not IsValid or not IsValid(me) then return 0 end
        local here=GetPosition(me)
        if not here then return 0 end
        local dx,dz=here.x-px,here.z-pz
        local near=1-math.min(1,math.sqrt(dx*dx+dz*dz)/range)
        return math.floor(100*near*near+.5)
    end
    local FALL_RANGE,BLAST_RANGE,QUAKE_RANGE=400,600,1200
    local function soundAt(file,px,pz,range)
        local volume=volumeAt(px,pz,range)
        if volume>0 and type(StartSound)=="function" then StartSound(file,nil,50,false,volume) end
    end
    local WATERS={{"CR17/River","water"},{"CR17/Streams","streams"},{"CR17/Pools","pools"},{"CR17/Fall","fall"}}

    -- Core vents. Each converter part taps the planet's core; where one falls,
    -- its pit erupts in fire. The leader announces fallen parts as a bit mask
    -- (a vent never closes); every peer builds the fire locally on the stock
    -- partNgeizer path, beside the stock geyser. No gameplay objects. Each vent
    -- also lights its surroundings with an EXU point light (not saved; relit
    -- with the vent after a load); an older EXU without point lights falls
    -- back to tinting the ambient near the pilot.
    local VENT_FX={"VentPool","VentFlame","VentLick","VentSmoke","VentSpatter"}
    local vents,ventGlow,ventRetry={},0,{}
    local function ventName(i,fx) return "CR17/Core"..i.."/"..fx end
    local VENT_LIGHT={r=1,g=.42,b=.1}
    local VENT_RANGE,VENT_LIFT=80,8
    local function hasVent(mask,i) return math.floor((tonumber(mask) or 0)/2^(i-1))%2==1 end
    local function lightVent(i)
        if vents[i] or GetTime()<(ventRetry[i] or 0) then return end
        ventRetry[i]=GetTime()+5
        if type(x.CreateParticleSystem)~="function" or not Templates.EnsureExtra("cr17_jungle") then return end
        local ok,p=pcall(GetPosition,"part"..i.."geizer")
        if not ok or p==nil or not p.x then return end
        for _,fx in ipairs(VENT_FX) do
            local name=ventName(i,fx)
            if x.CreateParticleSystem(name,"CR17/"..fx,SetVector(p.x,p.y,p.z))==true then
                safe("SetParticleSystemNonVisibleUpdateTimeout",name,3)
            end
        end
        local light=false
        if type(x.CreatePointLight)=="function" then
            local name=ventName(i,"Light")
            safe("DestroyPointLight",name)
            light=safe("CreatePointLight",name,SetVector(p.x,p.y+VENT_LIFT,p.z),VENT_LIGHT,VENT_RANGE)==true
        end
        vents[i]={x=p.x,y=p.y,z=p.z,surge=0,nextSurge=GetTime()+1.5,light=light}
        soundAt("gquak00.wav",p.x,p.z,QUAKE_RANGE)
    end
    local function closeVents()
        for i in pairs(vents) do
            for _,fx in ipairs(VENT_FX) do call("DestroyParticleSystem",ventName(i,fx)) end
            safe("DestroyPointLight",ventName(i,"Light"))
        end
        vents,ventGlow,ventRetry={},0,{}
    end
    -- Surges: the column roars higher and throws lava every few seconds, and
    -- the fire lights the air around a pilot standing near it.
    local function updateVents(dt)
        if not next(vents) then ventGlow=0;return end
        local now=GetTime()
        local r=math.rad(bearing or 210)
        local lean=(windSpeed or 0)*.35
        local me=type(GetPlayerHandle)=="function" and GetPlayerHandle()
        local here=me and IsValid and IsValid(me) and GetPosition(me)
        local glow=0
        for i,v in pairs(vents) do
            if now>=v.nextSurge then
                v.surge=1;v.nextSurge=now+3+math.random()*5
                soundAt("r_exp3.wav",v.x,v.z,BLAST_RANGE)
            end
            v.surge=math.max(0,v.surge-1.6*dt)
            local flicker=.85+.15*math.sin(now*7.3+i*2.1)
            safe("SetParticleEmitterEmissionRate",ventName(i,"VentFlame"),0,(70+90*v.surge)*flicker)
            safe("SetParticleEmitterEmissionRate",ventName(i,"VentLick"),0,30+50*v.surge)
            safe("SetParticleEmitterEmissionRate",ventName(i,"VentSpatter"),0,6+80*v.surge)
            safe("SetParticleAffectorParameter",ventName(i,"VentSmoke"),2,"force_vector",
                string.format("%.3f 0 %.3f",math.sin(r)*lean,math.cos(r)*lean))
            if v.light then
                safe("SetPointLightPowerScale",ventName(i,"Light"),(1.4+1.6*v.surge)*flicker)
            elseif here then
                local dx,dz=here.x-v.x,here.z-v.z
                local near=1-math.min(1,math.sqrt(dx*dx+dz*dz)/240)
                glow=glow+near*near*flicker*(1+.6*v.surge)
            end
        end
        ventGlow=math.min(1,glow)
    end

    -- Storm cloud deck: the map's own cloud art on a scrolling sky plane, via
    -- cr17_cloud.material. A clone of ACLOUD2.MAP would keep its Effect
    -- programs, which read vertex colour the sky plane lacks, so D3D11 throws
    -- on every draw. Never replaces a sky system the map already enabled, and
    -- stays down while the CR Achilles dome draws the storm itself (it takes
    -- J.SkyState through Environment.BindWeatherSensors).
    local CLOUD="CR17/StormCloud"
    local function setClouds(on)
        if type(x.SetSkyPlane)~="function" or type(x.SetSkyPlaneEnabled)~="function" then
            clouds=on and "unsupported" or clouds;return
        end
        if not on then
            if clouds=="on" then safe("SetSkyPlaneEnabled",false);clouds="off" end
            return
        end
        if baseSky then clouds="skipped";return end
        if E.ArtSkyOwned and E.SkyWeatherSource==J then clouds="dome";return end
        if clouds~="on" then
            if safe("MaterialExists",CLOUD,"General")==false then clouds="missing";return end
            local mat=CLOUD
            local r=safe("SetSkyPlane",mat,{normal=SetVector(0,-1,0),d=1450},2400,2.2,true,0,8,8,"General")
            if r==false then clouds="failed";return end
            safe("SetSkyPlaneEnabled",true)
            clouds="on";J.cloudMaterial=mat
        end
        safe("SetMaterialTextureScrollAnimation",J.cloudMaterial or CLOUD,.0008+.00009*(windSpeed or 0),.0002,0,0,0,"General")
    end

    -- Vehicle wakes (render only, shared CRWake module). Water is the river
    -- corridor from the authored route plus the generated stream/pool mask;
    -- everything else is grass, thinned
    -- where no ground cover stands within a cell. api.vehicleWakes=false turns it off.
    local RIVER_HALF,CELL=7.5,12
    local cover
    local function cellKey(ix,iz) return ix*20000+iz end
    local function buildCover()
        cover={}
        for _,layer in ipairs(Groups) do
            for pi,p in ipairs(layer.instances) do
                if not Damage or not Damage.IsRemoved(layer.name,pi) then
                local k=cellKey(math.floor(p[1]/CELL),math.floor(p[3]/CELL))
                cover[k]=(cover[k] or 0)+1
                end
            end
        end
    end
    local function segDist2(px,pz,ax,az,bx,bz)
        local dx,dz=bx-ax,bz-az
        local l2=dx*dx+dz*dz
        local t=l2>0 and ((px-ax)*dx+(pz-az)*dz)/l2 or 0
        t=t<0 and 0 or (t>1 and 1 or t)
        local ex,ez=px-(ax+dx*t),pz-(az+dz*t)
        return ex*ex+ez*ez
    end
    -- Stream and pool water: the generated run-length mask of the cells the baked
    -- meshes cover (Tools/Export-Misn17WaterMask.py). rows[i] = {startCol,length,...}
    -- for grid row firstRow+i-1; cells are centred on col*cell, row*cell+originZ.
    local MASK_LIFT=.8 -- the surface sits between the carved bed and ~2 m above it
    local function inMask(px,pz)
        local m=Sites.watermask
        if not m then return false end
        local row=m.rows[math.floor((pz-m.originZ)/m.cell+.5)-m.firstRow+1]
        if not row then return false end
        local col=math.floor((px-m.originX)/m.cell+.5)
        for i=1,#row-1,2 do
            local start=row[i]
            if col<start then return false end
            if col<start+row[i+1] then return true end
        end
        return false
    end
    J.WakeInWaterMask=inMask
    -- resolver(x,z) -> surface, rate scale, lift (the water plane sits above the cut bed)
    function J.WakeSurface(px,pz)
        local r=Sites.river
        if r then
            for i=1,#r-1 do
                if segDist2(px,pz,r[i][1],r[i][2],r[i+1][1],r[i+1][2])<=RIVER_HALF*RIVER_HALF then
                    return "water",1,1.1
                end
            end
        end
        if inMask(px,pz) then return "water",1,MASK_LIFT end
        if not cover then buildCover() end
        local ix,iz=math.floor(px/CELL),math.floor(pz/CELL)
        local n=0
        for dx=-1,1 do for dz=-1,1 do n=n+(cover[cellKey(ix+dx,iz+dz)] or 0) end end
        if n>0 then return "grass",math.min(1,.6+.05*n),0 end
        return "grass",.4,0
    end

    function J.Stop()
        Wake.Stop()
        pcall(WadeStep.Stop)
        if Damage then for _,name in ipairs(floraNames) do Damage.Unregister(name) end end
        floraNames={}
        J.Initialized=false
        for _,name in ipairs(groups or {}) do call("DestroyStaticGeometry",name) end
        for _,w in ipairs(WATERS) do
            call("DestroyStaticGeometry",w[1])
            call("DestroyStaticGeometry",w[1].."/Depth")
        end
        call("DestroyParticleSystem","CR17/CascadeMist")
        if Sites.fall then call("DestroyParticleSystem","CR17/FallMist") end
        closeVents()
        if clouds=="on" then setClouds(false) end
        stopSound("erain01.wav");stopSound("c17falls.wav")
        fallVolume=nil
        Weather.ClearWindOverride();Weather.Shutdown();Splash.Stop();Glass.Stop()
        groups={};waters={};mist=false;flash=nil;thunder=nil;clouds=nil
    end
    function J.Reset(saved)
        if state then J.Stop() end
        state=saved or {}
        state.age=tonumber(state.age) or 0
        state.nextBolt=tonumber(state.nextBolt) or 0
        state.vents=tonumber(state.vents) or 0 -- relit by Update; the leader also resyncs it
        state.sentVents=nil
        state.level=nil -- the leader re-announces after load
        level,intensity,windSpeed,bearing=nil,0,0,210
        skyStorm,skyRain,boltDir=nil,nil,nil
        nextLayer=1;groups={};waters={};mist=false;error=nil;clouds="off";cover=nil
        nextRain,nextFalls,nextSync=0,0,0
        baseSky=safe("GetSkyPlaneEnabled")==true or (safe("GetSkyDomeEnabled")==true and not E.ArtSkyOwned) or safe("GetSkyBoxEnabled")==true
        Weather.Init()
        -- Canopies, their shadow casters and the StaticGeometry ground cover sway
        -- with CRWeather's wind (meshes baked by Tools/Bake-FoliageSway.py); the
        -- ground cover also sheds leaves near the camera. Weather.Shutdown in
        -- J.Stop stills them again.
        -- The pack forest's canopies (Tools/Build-Misn17Forest.py) sway the same way.
        -- So do the flower cards (Tools/Build-Misn17Flowers.py); they shed no litter.
        for _,m in ipairs({"CR17/LeavesWind","CR17/GroundWind","CR17/GroundWindCold","CR17/CutoutCaster/FoliageWind",
            "CR17/ForestBranch1Wind","CR17/ForestBranch2Wind",
            "CR17/CutoutCaster/ForestBranch1Wind","CR17/CutoutCaster/ForestBranch2Wind",
            "CR17/FlowerWind","CR17/FlowerTallWind","CR17/CutoutCaster/FlowerTallWind"}) do
            Foliage.Register(m,{slot="emissive"})
        end
        local points={}
        for _,layer in ipairs(Sites.layers) do
            if not layer.mesh:find("^cr17_fl_") then
                for _,p in ipairs(layer.instances) do points[#points+1]=p end
            end
        end
        Foliage.EnableLitter(points,{rate=45,saturation=50,minSpeed=3})
        state.flora=type(state.flora)=="table" and state.flora or {}
        -- Saves from before the 1024 m cell batches hold one entry per generator tile; keep only
        -- live group names (their fingerprints already reject the old membership).
        do
            local live={}
            for _,g in ipairs(Groups) do live[g.name]=true end
            for k in pairs(state.flora) do if not live[k] then state.flora[k]=nil end end
        end
        if Damage then
            for _,layer in ipairs(Groups) do
                if layer.mesh:find("^cr17_mire_") or layer.mesh:find("^cr17_fl_") then
                    local name=layer.name
                    floraNames[#floraNames+1]=name
                    local sheds=layer.mesh:find("^cr17_mire_")~=nil
                    state.flora[name]=Damage.Register(name,{mesh=layer.mesh,points=layer.instances,
                        material=sheds and "CR17/GroundWindCold" or nil,
                        options={origin=GROUP_ORIGIN,regionDimensions={x=GROUP_CELL,y=GROUP_CELL,z=GROUP_CELL},
                            renderingDistance=layer.distance,castShadows=false,visible=true},
                        onRemove=function(p)
                            if sheds and Foliage.RemoveLitterSource then Foliage.RemoveLitterSource(p) end
                            if cover then
                                local k=cellKey(math.floor(p[1]/CELL),math.floor(p[3]/CELL))
                                cover[k]=math.max(0,(cover[k] or 0)-1)
                            end
                        end},state.flora[name])
                    if sheds and Foliage.RemoveLitterSource then
                        for pi,p in ipairs(layer.instances) do
                            if Damage.IsRemoved(name,pi) then Foliage.RemoveLitterSource(p) end
                        end
                    end
                end
            end
        end
        if api.vehicleWakes~=false then
            pcall(Wake.Init,{surface=J.WakeSurface,surfaces={"water","grass"}})
        end
        if api.footSplashes~=false then
            pcall(WadeStep.Init,{water=function(x,z,ground)
                local surface,_,lift=J.WakeSurface(x,z)
                if surface=="water" then return ground+(lift or 0) end
            end,colour={0.80,0.88,0.90,0.8}})
        end
        J.Initialized=true
        E.RegisterEnvironmentModifier("CR17Lightning",function(frame)
            if flash and GetTime()-flashAt<.2 then
                local k=flashPower or 1
                frame.ambient.r=math.min(1,frame.ambient.r+.35*k)
                frame.ambient.g=math.min(1,frame.ambient.g+.35*k)
                frame.ambient.b=math.min(1,frame.ambient.b+.40*k)
            end
            if ventGlow>.001 and frame.ambient then
                frame.ambient.r=math.min(1,frame.ambient.r+.34*ventGlow)
                frame.ambient.g=math.min(1,frame.ambient.g+.13*ventGlow)
                frame.ambient.b=math.min(1,frame.ambient.b+.02*ventGlow)
            end
        end)
    end

    local function applyLevel(l,pct,deg,speed)
        l=math.max(0,math.min(LEVELS,math.floor(l)))
        local changed=l~=level
        level=l
        intensity=math.max(0,math.min(1,(tonumber(pct) or 100)/100))
        bearing=tonumber(deg) or bearing
        windSpeed=tonumber(speed) or SPEED[l+1]
        if changed then Weather.SetPreset("AchillesJungle"..l,10) end
        -- The dome starts where the weather is (a load, a late join) and eases after.
        if skyStorm==nil then skyStorm,skyRain=l/LEVELS,l>0 and intensity or 0 end
        local r=math.rad(bearing)
        local lean=windSpeed/30
        Weather.SetWindOverride({x=math.sin(r)*lean,y=-1,z=math.cos(r)*lean},windSpeed)
        Weather.SetIntensity(intensity)
        if type(Splash.SetWind)=="function" then Splash.SetWind(math.sin(r),math.cos(r),windSpeed) end
        setClouds(l>=2)
    end
    function J.Apply(kind,a,b,c,d)
        if kind=="level" and type(a)=="number" and a>=0 and a<=LEVELS then
            applyLevel(a,b,c,d)
        elseif kind=="phase" and type(a)=="number" and a>=1 and a<=3 then
            -- Saves and peers from the timer prototype: 1/2/3 -> rain/downpour/storm.
            applyLevel(a,({35,60,85})[math.floor(a)])
        elseif kind=="bolt" then
            flash=true;flashAt=GetTime();thunder=true;boltsSeen=boltsSeen+1
            -- The strike's bearing on the dome comes from the shared bolt age,
            -- so every peer sees it in the same part of the sky.
            local h=math.rad(((tonumber(a) or 0)*97.31)%360);local e=math.rad(18)
            boltDir={x=math.sin(h)*math.cos(e),y=math.sin(e),z=-math.cos(h)*math.cos(e)}
            flashPower=level==4 and 1.3 or 1
            thunderAt=GetTime()+(level==4 and 1.2 or 2.2)
        elseif kind=="vents" and state and type(a)=="number" and a>=0 and a<8 then
            -- Vents only ever open: merge, so a stale resync cannot close one.
            for i=1,3 do
                if hasVent(a,i) and not hasVent(state.vents,i) then state.vents=state.vents+2^(i-1) end
            end
        end
    end

    -- Leader only: mission flags -> level and intensity percent.
    function J.Target()
        local m=type(api.state)=="function" and api.state() or nil
        if type(m)~="table" then return 1,35 end
        if m.missionwon or m.missionfail or m.coopResult then return 0,15 end
        local crystal=m.cr17Crystals
        if (crystal and crystal.phase=="overload") or m.factorydestroyed then return 4,100 end
        -- A converter falling (the stock win route) also tips the storm over.
        if m.towersdestroyed and type(IsAlive)=="function" then
            for i=1,3 do
                local h=m["factorypart"..i]
                if h and h~=0 and not IsAlive(h) then return 4,100 end
            end
        end
        if m.towersdestroyed or m.minesdestroyed then return 3,85 end
        local dead=0
        for i=1,7 do if m["tower"..i.."dead"] then dead=dead+1 end end
        if dead>0 then return 2,math.min(80,45+8*dead) end
        return 1,35
    end

    -- Leader only: which converter parts have fallen, from the stock latches.
    function J.VentMask()
        local m=type(api.state)=="function" and api.state() or nil
        if type(m)~="table" then return 0 end
        local mask=0
        for i=1,3 do if m["factorypart"..i.."dead"]==true then mask=mask+2^(i-1) end end
        return mask
    end

    local function geometry()
        if type(x.CreateStaticGeometry)~="function" then error="EXU StaticGeometry unavailable";return end
        for _,w in ipairs(WATERS) do
            local site=Sites[w[2]]
            if site and not waters[w[2]] then
                local p=site.position
                local dist=({pools=360,fall=900})[w[2]] or 300
                local inst={{position={x=p[1],y=p[2],z=p[3]},scale=1}}
                local info,reason=x.CreateStaticGeometry(w[1],site.mesh,nil,inst,
                    {origin={x=2048,y=0,z=99328},regionDimensions={x=128,y=256,z=128},renderingDistance=dist,castShadows=false,visible=true,renderQueueGroup=45})
                if info then
                    waters[w[2]]=true
                    if type(info)=="table" and info.renderQueueGroup==45 and call("MaterialExists","CR/WaterDepthOnly")==true then
                        x.CreateStaticGeometry(w[1].."/Depth",site.mesh,"CR/WaterDepthOnly",inst,
                            {origin={x=2048,y=0,z=99328},regionDimensions={x=128,y=256,z=128},renderingDistance=dist,castShadows=false,visible=true,renderQueueGroup=55})
                    end
                else error=tostring(reason);return end
            end
        end
        local layer=Groups[nextLayer]
        if layer then
            local name=layer.name
            local instances=Damage and Damage.Has(name) and Damage.Instances(name) or nil
            if not instances then
                instances={}
                for _,p in ipairs(layer.instances) do
                    instances[#instances+1]={position={x=p[1],y=p[2],z=p[3]},yaw=p[4],scale=p[5]}
                end
            end
            if #instances==0 then nextLayer=nextLayer+1;return end
            -- The Mire ground cover (shared with misn18) is cooled for Achilles here.
            local material=layer.mesh:find("^cr17_mire_") and "CR17/GroundWindCold" or nil
            local info,reason=x.CreateStaticGeometry(name,layer.mesh,material,instances,
                {origin=GROUP_ORIGIN,regionDimensions={x=GROUP_CELL,y=GROUP_CELL,z=GROUP_CELL},renderingDistance=layer.distance,castShadows=false,visible=true})
            if info then
                if Damage then Damage.Resident(name,true) end
                groups[#groups+1]=name;nextLayer=nextLayer+1
            else error=tostring(reason) end
        end
        if not mist and type(x.CreateParticleSystem)=="function" and Templates.EnsureExtra("cr17_jungle") then
            local p=Sites.cascade
            mist=x.CreateParticleSystem("CR17/CascadeMist","CR17/CascadeMist",SetVector(p[1],p[2]-1,p[3]))==true
            p=Sites.fall and Sites.fall.foot
            if p then x.CreateParticleSystem("CR17/FallMist","CR17/CascadeMist",SetVector(p[1],p[2]+1,p[3])) end
        end
    end
    local function watersReady()
        for _,w in ipairs(WATERS) do if Sites[w[2]] and not waters[w[2]] then return false end end
        return true
    end
    function J.Update(dt,authority,send)
        if not state then J.Reset() end
        state.age=state.age+math.max(0,tonumber(dt) or 0)
        if authority then
            local l,pct=J.Target()
            local deg=math.floor(210+40*math.sin(state.age/90)+.5)
            local speed=math.floor(SPEED[l+1]*(.9+.2*math.sin(state.age/37))*10+.5)/10
            -- Resend periodically so late joiners and drifting wind stay in step.
            local resync=state.age>=nextSync
            local mask=J.VentMask()
            if mask~=(state.sentVents or 0) or (resync and mask>0) then
                state.sentVents=mask
                send("vents",mask)
            end
            if l~=state.level or pct~=state.pct or resync then
                -- Entering the storm waits a beat; escalating to the tempest strikes sooner.
                if l~=state.level and l>=3 then
                    if (state.level or 0)<3 then state.nextBolt=math.max(state.nextBolt,state.age+4)
                    else state.nextBolt=math.min(state.nextBolt,state.age+2) end
                end
                state.level=l;state.pct=pct;nextSync=state.age+15
                send("level",l,pct,deg,speed)
            end
            if l>=3 and state.age>=state.nextBolt then
                state.nextBolt=state.age+(l==4 and 6 or 13)
                send("bolt",state.age)
            end
        end
        if level then
            local step=math.max(0,tonumber(dt) or 0)
            skyStorm=skyStorm+(level/LEVELS-skyStorm)*(1-math.exp(-step/8))
            skyRain=skyRain+((level>0 and intensity or 0)-skyRain)*(1-math.exp(-step/5))
        end
        geometry()
        if Damage then Damage.Update() end
        for i=1,3 do if hasVent(state.vents,i) then lightVent(i) end end
        updateVents(math.max(0,tonumber(dt) or 0))
        if watersReady() and nextLayer>#Groups and mist then error=nil end
        Weather.Update(dt)
        local splash=level and intensity or 0
        Splash.Set("rain",splash);Splash.Update();Glass.Update(splash)
        Wake.Update(tonumber(dt) or 0)
        if api.footSplashes~=false then pcall(WadeStep.Update,tonumber(dt) or 0) end
        if thunder and GetTime()>=thunderAt then
            thunder=false
            if type(StartSound)=="function" then StartSound("thunder.wav") end
        end
        if type(StartSound)=="function" and (level or 0)>=1 and GetTime()>=nextRain then
            stopSound("erain01.wav");StartSound("erain01.wav");nextRain=GetTime()+12
        end
        if type(StartSound)=="function" and GetTime()>=nextFalls then
            -- One loop at the nearer fall's volume. A playing loop keeps the
            -- volume it started with, so restart it when that moved enough.
            local p=Sites.cascade
            local volume=volumeAt(p[1],p[3],FALL_RANGE)
            p=Sites.fall and Sites.fall.foot
            if p then volume=math.max(volume,volumeAt(p[1],p[3],FALL_RANGE)) end
            -- The first check also stops a loop an earlier Lua state left.
            if not fallVolume or math.abs(volume-fallVolume)>=12 or (volume==0 and fallVolume>0) then
                stopSound("c17falls.wav")
                if volume>0 then StartSound("c17falls.wav",nil,50,true,volume) end
                fallVolume=volume
            end
            nextFalls=GetTime()+.5
        end
    end
    -- Environment owns sensor writes; severity uses the shared level, never local
    -- particle quality, geometry readiness or camera position.
    function J.GetSeverity() return level and level/LEVELS or 0 end
    -- The CR_achillessky dome's weather, read by Environment: storm closes the
    -- cumulus into a deck (and from the storm level lights its base red), bank
    -- is the rain murk, and a bolt lights the cloud round the strike, twice in
    -- quick succession like a real return stroke.
    function J.SkyState()
        if not J.Initialized or J.Enabled==false or not level then return nil end
        local s={storm=skyStorm,bank=skyRain}
        if flashAt and boltDir then
            local age=GetTime()-flashAt
            if age>=0 and age<.8 then
                local k=math.exp(-age/.09)+(age>.16 and .75*math.exp(-(age-.16)/.12) or 0)
                s.flash=math.min(1,k*.85*(flashPower or 1));s.flashDir=boltDir
            end
        end
        return s
    end
    function J.Save() return copy(state) end
    function J.Describe() return {level=level,phase=level,intensity=intensity,wind=windSpeed,bearing=bearing,
        flora=Damage and Damage.Describe() or nil,clouds=clouds,batches=#groups,totalBatches=#Groups,river=waters and waters.water or false,
        streams=waters and waters.streams or false,pools=waters and waters.pools or false,
        mist=mist,error=error,age=state and state.age or 0,bolts=boltsSeen,sky=skyStorm and {storm=skyStorm,rain=skyRain} or nil,foliage=Foliage.Describe(),
        vents=state and state.vents or 0,ventsLit=(function() local n=0;for _ in pairs(vents) do n=n+1 end;return n end)(),
        ventLights=(function() local n=0;for _,v in pairs(vents) do if v.light then n=n+1 end end;return n end)(),
        ventGlow=ventGlow} end
    return J
end
return Jungle
