# Run via OpenShim Run-BZRCoopMission.ps1 -Mission misn03 -Scenario <this file>
# with -ContentOverride from this branch. Guest orders on host units (F4-F7
# through CRCoopComms.Order, the same call the keys make), the host policy
# rows, HOSTINFO, shared production and the overlay banner, on real clients.
# Physical F-keys and the target-box look are checked from the step shots.
param([int]$HostClient = 0, [int]$GuestClient = 1)
$H, $G = $HostClient, $GuestClient
function Assert-Order($Value, [string]$Message) {
    if (-not (Test-CRFlowTruthy $Value)) { throw $Message }
}
# Guest-side lookup of a host unit by ODF (handles are shared across peers).
# Skips player craft: the host flies an avtank itself.
$find = 'function findUnit(odf) local pl={} for _,p in pairs(CRCoop.GetPlayers()) do if p.handle then pl[p.handle]=true end end for h in AllObjects() do if IsValid(h) and not pl[h] and GetTeamNum(h)==1 and GetOdf(h):lower():gsub("%.odf$","")==odf then return h end end end'

Invoke-CRFlowStep 'co-op services ready; guest orders off by default' {
    foreach ($client in Get-CRFlowClientIndices) {
        Wait-CRFlowEvent $client attach -TimeoutSeconds 120 | Out-Null
        Wait-CRFlow $client 'return CRCoop.IsSessionReady() and CRCoop.GetComms().IsActive()' -TimeoutSeconds 90 | Out-Null
        Assert-Order (Invoke-CRFlow $client @"
ct=CRCoop.GetComms(); pc=require("PersistentConfig")
$find
every("orders-heal",0.25,function() if IsValid(me()) then heal(me()) end end)
assert(type(ct.Order)=="function" and type(ct.SetGuestOrders)=="function")
assert(not ct.GuestOrdersOn() and not ct.GuestProductionOn())
return true
"@) 'Guest-order services unavailable'
    }
    # Keep the story alive while testing interaction only.
    Invoke-CRFlow $H 'every("orders-objectives",0.25,function() for h in AllObjects() do if IsValid(h) and IsLocal(h) and GetTeamNum(h)==1 then SetCurHealth(h,GetMaxHealth(h)) end end end); return true' | Out-Null
}
Invoke-CRFlowStep 'host units spawn by the guest; guest sees HOSTINFO' {
    Assert-Order (Invoke-CRFlow $H @'
local guest
for id,p in pairs(CRCoop.GetPlayers()) do if p.team~=1 and IsValid(p.handle) then guest=p.handle end end
assert(guest, "no guest handle")
guestCraft=guest
local p=GetPosition(guest)
tank=BuildObject("avtank",1,SetVector(p.x+30,p.y,p.z))
scav=BuildObject("avscav",1,SetVector(p.x-30,p.y,p.z))
turr=BuildObject("avturr",1,SetVector(p.x,p.y,p.z+30))
return IsValid(tank) and IsValid(scav) and IsValid(turr)
'@) 'Host could not spawn units'
    Wait-CRFlow $G 'tank=findUnit("avtank"); scav=findUnit("avscav"); turr=findUnit("avturr"); return tank and scav and turr and ct.GetHostInfo()~=nil' -TimeoutSeconds 10 | Out-Null
}
Invoke-CRFlowStep 'orders off is explained to the guest' {
    Wait-CRFlow $G 'SetUserTarget(tank); return GetUserTarget()==tank' -TimeoutSeconds 3 | Out-Null
    $r = Invoke-CRFlow $G 'local ok,why=ct.Order(1); if ok==false and tostring(why):find("orders off",1,true) then return "ok" end; local u={}; for i=1,60 do local n,v=debug.getupvalue(ct.Order,i); if not n then break end; u[n]=v end; local t={tostring(ok),tostring(why)}; local function add(k,f) local s,a,b=pcall(f); t[#t+1]=k.."="..tostring(s and a)..(b and ("/"..tostring(b)) or "") end; add("active",function() return ct.IsActive() end); add("auth",function() return u.d and u.d.authority() end); add("ut",function() return u.call and u.call("userTarget")==tank end); add("orderable",function() return u.orderable and u.orderable(tank) end); add("ready",function() return u.d and u.d.ready() end); add("plan",function() local p,w=u.orderPlan(tank,1,u.d.localId()); return p~=nil,w end); add("isCraft",function() return u.call("isCraft",tank) end); add("leader",function() return u.d.leaderTeam() end); add("dteam",function() return u.call("team",tank) end); local o={}; for i=1,20 do local n,v=debug.getupvalue(u.orderable,i); if not n then break end; o[n]=v end; add("ovalid",function() return o.valid(tank) end); add("oplayer",function() return o.isPlayerHandle(tank) end); add("dvalid",function() return u.d.valid(tank) end); add("isvalid",function() return type(IsValid(tank))..":"..tostring(IsValid(tank)) end); add("players",function() local n,hs=0,"" for id,p in pairs(u.d.players()) do n=n+1; hs=hs..tostring(id).."="..tostring(p.handle).."," end return n..":"..hs.." tank="..tostring(tank) end); return table.concat(t," ")'
    if ([string]$r -ne 'ok') { throw "Orders-off refusal missing: $r" }
}
Invoke-CRFlowStep 'host allows orders; guest target box lists them' {
    Assert-Order (Invoke-CRFlow $H 'return ct.SetGuestOrders(true)==true') 'Host toggle failed'
    Wait-CRFlow $G 'return ct.GuestOrdersOn()' -TimeoutSeconds 6 | Out-Null
    Wait-CRFlow $G 'SetUserTarget(tank); local c=pc.CoopHint.Current(); return c~=nil and c.title:find("F4 follow you",1,true)~=nil' -TimeoutSeconds 4 | Out-Null
    Assert-Order (Invoke-CRFlow $G 'return GetObjectiveName(tank):find("F4",1,true)==nil') 'Hint renamed the unit'
    Assert-Order (Invoke-CRFlow $H 'return pc.CoopHint.Current()==nil') 'Hint shown on the host'
}
Invoke-CRFlowStep 'F4 follow runs on the host' {
    Assert-Order (Invoke-CRFlow $G 'return ct.Order(1)==true') 'Follow order refused'
    Wait-CRFlow $H 'return GetCurrentCommand(tank)==AiCommand["FOLLOW"] and GetCurrentWho(tank)==guestCraft' -TimeoutSeconds 6 | Out-Null
}
Invoke-CRFlowStep 'F5 return puts the tank in formation on the host' {
    Start-Sleep -Seconds 3
    Assert-Order (Invoke-CRFlow $G 'return ct.Order(2)==true') 'Return order refused'
    Wait-CRFlow $H 'return GetCurrentCommand(tank)==AiCommand["FORMATION"] and GetCurrentWho(tank)==me()' -TimeoutSeconds 6 | Out-Null
}
Invoke-CRFlowStep 'F7 scavenge order reaches the host' {
    # The host runs SCAVENGE (as BZP); a scavenger's own AI keeps reporting
    # command 0, so only the host's handling is checked here.
    Start-Sleep -Seconds 3
    Wait-CRFlow $G 'SetUserTarget(scav); return GetUserTarget()==scav' -TimeoutSeconds 3 | Out-Null
    Assert-Order (Invoke-CRFlow $G 'return ct.Order(4)==true') 'Scavenge order refused'
    $hostLog = "C:\BZRCoop\instances\Instance$H\Battlezone 98 Redux\logs\BZLogger.txt"
    $deadline = (Get-Date).AddSeconds(6)
    while (-not (Select-String -LiteralPath $hostLog -SimpleMatch 'ordered your Scavenger to scavenge' -Quiet)) {
        if ((Get-Date) -gt $deadline) { throw 'Host never ran the scavenge order' }
        Start-Sleep -Milliseconds 500
    }
}
Invoke-CRFlowStep 'F7 turret deploys' {
    Start-Sleep -Seconds 3
    Wait-CRFlow $G 'SetUserTarget(turr); return GetUserTarget()==turr' -TimeoutSeconds 3 | Out-Null
    Assert-Order (Invoke-CRFlow $G 'return ct.Order(4)==true') 'Deploy order refused'
    Wait-CRFlow $H 'return IsDeployed(turr)' -TimeoutSeconds 20 | Out-Null
}
Invoke-CRFlowStep 'hint line clears when nothing is targeted' {
    Wait-CRFlow $G 'SetUserTarget(nil); return pc.CoopHint.Current()==nil' -TimeoutSeconds 4 | Out-Null
}
Invoke-CRFlowStep 'F6 pick-up dispatches the host rescue for a guest on foot' {
    Start-Sleep -Seconds 3
    Invoke-CRFlow $G 'HopOut(me()); return true' | Out-Null
    Wait-CRFlow $G 'return IsPerson(me())' -TimeoutSeconds 8 | Out-Null
    Wait-CRFlow $G 'SetUserTarget(tank); return GetUserTarget()==tank' -TimeoutSeconds 3 | Out-Null
    Assert-Order (Invoke-CRFlow $G 'return ct.Order(3)==true') 'Pick-up order refused'
    Wait-CRFlow $H 'return GetCurrentCommand(tank)==AiCommand["RESCUE"]' -TimeoutSeconds 6 | Out-Null
}
Invoke-CRFlowStep 'guest production: host scrap on the PDA, native opt-in accepted' {
    $scrap = Invoke-CRFlow $H 'SetScrap(1,math.min(17,GetMaxScrap(1))); ct.SetGuestProduction(true); return GetScrap(1)'
    Wait-CRFlow $G 'return ct.GuestProductionOn()' -TimeoutSeconds 6 | Out-Null
    Wait-CRFlow $G "local i=ct.GetHostInfo(); return i~=nil and i.scrap==$scrap" -TimeoutSeconds 6 | Out-Null
    Assert-Order (Invoke-CRFlow $G 'return exu.AllowCoopProductionSharing(true)==true') 'Guest native production opt-in refused'
    Start-Sleep -Seconds 2
    # Evidence only: OpenShim's native mirror (#1054) is outside this change.
    $mirror = Invoke-CRFlow $G "return 'team1='..tostring(GetScrap(1))..' own='..tostring(GetScrap(GetTeamNum(me())))"
    Write-Host "[orders] host scrap $scrap; guest native view $mirror"
}
Invoke-CRFlowStep 'overlay banner shows on the guest' {
    Assert-Order (Invoke-CRFlow $G 'return pc.CoopBanner.Show("LAST LIFE","The next death fails the mission for everyone.","danger",8)==true and pc.CoopBanner.Current()~=nil') 'Banner did not build'
    Start-Sleep -Seconds 1
}
