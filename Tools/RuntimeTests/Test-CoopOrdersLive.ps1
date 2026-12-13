# Run via OpenShim Run-BZRCoopMission.ps1 -Mission misn03 -Scenario <this file>
# with -ContentOverride from this branch. Guest orders on host units (F4-F7
# through CRCoopComms.Order, the same call the keys make), the host policy
# rows, HOSTINFO, shared production and the overlay banner, on real clients.
# Physical F-keys and the target-box look are checked from the step shots.
param([int]$HostClient = 0, [int]$GuestClient = 1)
$H, $G = $HostClient, $GuestClient
$script:CRFlowSkipParity = $true # Local hint renames deliberately differ.
function Assert-Order($Value, [string]$Message) {
    if (-not (Test-CRFlowTruthy $Value)) { throw $Message }
}
# Guest-side lookup of a host unit by ODF (handles are shared across peers).
$find = 'function findUnit(odf) for h in AllObjects() do if IsValid(h) and GetTeamNum(h)==1 and GetOdf(h):lower():gsub("%.odf$","")==odf then return h end end end'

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
    Assert-Order (Invoke-CRFlow $G 'SetUserTarget(tank); local ok,why=ct.Order(1); return ok==false and why:find("orders off",1,true)~=nil') 'Orders-off refusal missing'
}
Invoke-CRFlowStep 'host allows orders; guest target box lists them' {
    Assert-Order (Invoke-CRFlow $H 'return ct.SetGuestOrders(true)==true') 'Host toggle failed'
    Wait-CRFlow $G 'return ct.GuestOrdersOn()' -TimeoutSeconds 6 | Out-Null
    Wait-CRFlow $G 'SetUserTarget(tank); return GetObjectiveName(tank):find("F4: follow you",1,true)~=nil' -TimeoutSeconds 4 | Out-Null
    Assert-Order (Invoke-CRFlow $H 'return GetObjectiveName(tank):find("F4",1,true)==nil') 'Hint leaked to the host'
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
Invoke-CRFlowStep 'F7 scavenger scavenges' {
    Start-Sleep -Seconds 3
    Assert-Order (Invoke-CRFlow $G 'SetUserTarget(scav); return ct.Order(4)==true') 'Scavenge order refused'
    Wait-CRFlow $H 'return GetCurrentCommand(scav)==AiCommand["SCAVENGE"]' -TimeoutSeconds 6 | Out-Null
}
Invoke-CRFlowStep 'F7 turret deploys' {
    Start-Sleep -Seconds 3
    Assert-Order (Invoke-CRFlow $G 'SetUserTarget(turr); return ct.Order(4)==true') 'Deploy order refused'
    Wait-CRFlow $H 'return IsDeployed(turr)' -TimeoutSeconds 20 | Out-Null
}
Invoke-CRFlowStep 'untargeted unit gets its name back' {
    Wait-CRFlow $G 'SetUserTarget(nil); return GetObjectiveName(tank):find("F4",1,true)==nil' -TimeoutSeconds 4 | Out-Null
}
Invoke-CRFlowStep 'F6 pick-up dispatches the host rescue for a guest on foot' {
    Start-Sleep -Seconds 3
    Invoke-CRFlow $G 'HopOut(me()); return true' | Out-Null
    Wait-CRFlow $G 'return IsPerson(me())' -TimeoutSeconds 8 | Out-Null
    Assert-Order (Invoke-CRFlow $G 'SetUserTarget(tank); return ct.Order(3)==true') 'Pick-up order refused'
    Wait-CRFlow $H 'return GetCurrentCommand(tank)==AiCommand["RESCUE"]' -TimeoutSeconds 6 | Out-Null
}
Invoke-CRFlowStep 'guest production shares the host scrap' {
    Assert-Order (Invoke-CRFlow $H 'SetScrap(1,37); return ct.SetGuestProduction(true)==true') 'Production toggle failed'
    Wait-CRFlow $G 'return ct.GuestProductionOn() and ct.GetHostInfo().scrap==37' -TimeoutSeconds 6 | Out-Null
    Wait-CRFlow $G 'return GetScrap(GetTeamNum(me()))==GetScrap(1)' -TimeoutSeconds 6 | Out-Null
}
Invoke-CRFlowStep 'overlay banner shows on the guest' {
    Assert-Order (Invoke-CRFlow $G 'return pc.CoopBanner.Show("LAST LIFE","The next death fails the mission for everyone.","danger",8)==true and pc.CoopBanner.Current()~=nil') 'Banner did not build'
    Start-Sleep -Seconds 1
}
