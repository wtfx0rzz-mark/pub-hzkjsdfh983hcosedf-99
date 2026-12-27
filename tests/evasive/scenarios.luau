local passed=0
local function test(name,fn)
    local ok,err=pcall(fn)
    assert(ok,name..": "..tostring(err))
    passed+=1 print("PASS "..name)
end
local function pivotCount(f) return #(f.ch.Pivots or {}) end
local function active(f) return f.C.State.EvasiveMovementActive==true end
local function distanceXZ(a,b) local dx=a.X-b.X local dz=a.Z-b.Z return math.sqrt(dx*dx+dz*dz) end


test("disabled toggle never moves or takes camera",function()
    local f=fixture()
    f.enemy(Vector3.new(10,3.5,0))
    f.advance(1)
    assert(pivotCount(f)==0 and not active(f))
    assert(f.camera.CameraSubject==f.hum)
end)

test("only threats within activation range start evasion",function()
    local f=fixture()
    local _,_,enemyRoot=f.enemy(Vector3.new(81,3.5,0))
    f.enable(true) f.advance(0.5)
    assert(pivotCount(f)==0 and not active(f))
    enemyRoot.CFrame=CFrame.new(20,3.5,0)
    f.advance(0.5)
    assert(pivotCount(f)>0 and active(f))
end)

test("samples stay inside original activation disk without drifting",function()
    local f=fixture()
    local anchor=Vector3.new(120,3.5,-200)
    f.root.CFrame=CFrame.new(anchor)
    f.enemy(anchor+Vector3.new(10,0,0))
    f.enable(true) f.advance(20,0.06)
    assert(pivotCount(f)>100)
    for _,dest in ipairs(f.ch.Pivots) do assert(distanceXZ(dest.Position,anchor)<=20.00001,"activation anchor drifted") end
end)

test("area-uniform disk proposals preserve minimum hop separation",function()
    local f=fixture()
    local anchor=f.root.Position
    f.enemy(anchor)
    f.enable(true) f.advance(300,0.06)
    assert(pivotCount(f)>2000)
    for _,sample in ipairs(f.config.samples) do
        local radius=20*math.sqrt(sample.radiusU)
        local angle=sample.angleU*2*math.pi
        assert(math.abs(sample.origin.X-anchor.X-math.cos(angle)*radius)<1e-6)
        assert(math.abs(sample.origin.Z-anchor.Z-math.sin(angle)*radius)<1e-6)
    end
    local previous=anchor
    for _,dest in ipairs(f.ch.Pivots) do
        assert(distanceXZ(dest.Position,previous)>=6-1e-6)
        previous=dest.Position
    end
end)

test("activation distance follows current player rather than world origin",function()
    local f=fixture()
    f.root.CFrame=CFrame.new(200,3.5,0)
    local _,_,enemyRoot=f.enemy(Vector3.new(0,3.5,0))
    f.enable(true) f.advance(0.5)
    assert(pivotCount(f)==0)
    enemyRoot.CFrame=CFrame.new(250,3.5,0)
    f.advance(0.5)
    assert(pivotCount(f)>0)
    for _,dest in ipairs(f.ch.Pivots) do assert(distanceXZ(dest.Position,Vector3.new(200,3.5,0))<=20.00001) end
end)

test("no threat releases evasion and camera after its grace period",function()
    local f=fixture()
    local _,_,enemyRoot=f.enemy(Vector3.new(10,3.5,0))
    f.enable(true) f.advance(0.5)
    assert(active(f))
    enemyRoot.CFrame=CFrame.new(500,3.5,0)
    f.advance(2)
    assert(not active(f) and f.camera.CameraSubject==f.hum)
    local n=pivotCount(f)
    f.advance(0.5) assert(pivotCount(f)==n)
end)

test("camera subject remains at fixed activation focus during hops",function()
    local f=fixture()
    f.enemy(Vector3.new(10,3.5,0))
    local cameraCF=f.camera.CFrame
    f.enable(true) f.advance(0.2)
    local proxy=f.camera.CameraSubject
    assert(proxy~=f.hum)
    local focus=proxy.Position
    f.advance(2)
    assert(f.camera.CameraSubject==proxy and proxy.Position==focus)
    assert(f.camera.CameraType=="Custom" and f.camera.CFrame==cameraCF)
    assert(f.lp.CameraMode=="Classic" and f.lp.CameraMinZoomDistance==0.5 and f.lp.CameraMaxZoomDistance==128 and f.camera.FieldOfView==70)
    f.enable(false) f.advance(0.5)
    assert(f.camera.CameraSubject==f.hum and not active(f))
end)

test("dead character with attached root stops motion and restores camera",function()
    local f=fixture()
    f.enemy(Vector3.new(10,3.5,0))
    f.enable(true) f.advance(0.5)
    f.hum.Health=0 f.hum.State="Dead" f.hum.Died:Fire()
    local n=pivotCount(f)
    f.advance(1)
    assert(pivotCount(f)==n and not active(f))
    assert(f.camera.CameraSubject==f.hum)
end)

test("floor absence slope water and obstruction all skip unsafe destinations",function()
    for _,mode in ipairs({"missing","steep","water","blocked","rayError","boxError"}) do
        local f=fixture()
        f.enemy(Vector3.new(10,3.5,0))
        if mode=="missing" then f.config.floor=false
        elseif mode=="steep" then f.config.slope=0.1
        elseif mode=="water" then f.config.water=true
        elseif mode=="blocked" then f.config.blocked=true
        else f.config[mode]=true end
        f.enable(true) f.advance(1)
        assert(pivotCount(f)==0,"unsafe destination used: "..mode)
    end
end)

test("external camera takeover is preserved during disable",function()
    local f=fixture()
    f.enemy(Vector3.new(10,3.5,0))
    f.enable(true) f.advance(0.5)
    local external=f.node("Part","CutsceneSubject") external.Parent=f.WS
    f.camera.CameraSubject=external f.camera.CameraType="Scriptable"
    f.advance(0.2)
    f.enable(false) f.advance(0.5)
    assert(f.camera.CameraSubject==external and f.camera.CameraType=="Scriptable")
end)

test("rapid toggles cannot let stale release overwrite current subject",function()
    local f=fixture()
    f.enemy(Vector3.new(10,3.5,0))
    f.enable(true) f.advance(0.3)
    f.enable(false) f.advance(0.1)
    f.enable(true) f.advance(0.8)
    local proxy=f.camera.CameraSubject
    f.advance(1)
    assert(active(f) and proxy~=f.hum and f.camera.CameraSubject==proxy)
    f.enable(false) f.advance(0.5)
    assert(f.camera.CameraSubject==f.hum and not active(f))
end)

test("exact trigger boundary and release hysteresis avoid rapid activation chatter",function()
    local f=fixture()
    local _,_,enemyRoot=f.enemy(Vector3.new(80,3.5,0))
    f.enable(true) f.advance(0.1)
    assert(active(f),"80-stud boundary did not activate")
    for _=1,6 do
        enemyRoot.CFrame=CFrame.new(f.root.Position+Vector3.new(85,0,0))
        f.advance(0.1)
        assert(active(f),"release threshold failed to retain nearby active threat")
    end
    enemyRoot.CFrame=CFrame.new(500,3.5,0)
    f.advance(0.2) assert(active(f),"clear delay was skipped")
    f.advance(1) assert(not active(f))
end)

test("friendly passive dead and player models do not trigger",function()
    for _,kind in ipairs({"Trader","Lost Child","Bunny","Friendly","Tamed","Dead","HealthZero","HumanoidDead","Player","Unknown"}) do
        local f=fixture()
        local names={Trader="Wolf Trader",["Lost Child"]="Lost Child",Bunny="Bunny",Unknown="Friendly Deer Statue"}
        local enemy,hum=f.enemy(Vector3.new(10,3.5,0),names[kind] or "Cultist")
        if kind=="Friendly" or kind=="Tamed" or kind=="Dead" then enemy:SetAttribute(kind,true)
        elseif kind=="HealthZero" then enemy:SetAttribute("Health",0)
        elseif kind=="HumanoidDead" then hum.Health=0 hum.State="Dead"
        elseif kind=="Player" then f.config.otherPlayers[enemy]=true end
        f.enable(true) f.advance(0.8)
        assert(pivotCount(f)==0 and not active(f),"unexpected enemy classification: "..kind)
    end
end)

test("monster trio without humanoid and explicit hostile attributes trigger",function()
    for _,name in ipairs({"Deer","Ram","Owl","UnknownEnemy"}) do
        local f=fixture()
        local enemy,hum=f.enemy(Vector3.new(10,3.5,0),name)
        hum.Parent=nil
        if name=="UnknownEnemy" then enemy:SetAttribute("Hostile",true) end
        f.enable(true) f.advance(0.5)
        assert(active(f) and pivotCount(f)>0,"hostile model ignored: "..name)
    end
end)

test("seated removed and Dead-state players cannot evade",function()
    for _,kind in ipairs({"Sit","SeatPart","Removed","DeadState"}) do
        local f=fixture()
        f.enemy(Vector3.new(10,3.5,0))
        if kind=="Sit" then f.hum.Sit=true
        elseif kind=="SeatPart" then f.hum.SeatPart=f.node("Part","Seat")
        elseif kind=="Removed" then f.lp.CharacterRemoving:Fire(f.ch)
        else f.hum.State="Dead" end
        f.enable(true) f.advance(0.8)
        assert(pivotCount(f)==0 and not active(f),"invalid character moved: "..kind)
    end
end)

test("ceiling large elevation changes and destruction plane are rejected",function()
    for _,kind in ipairs({"ceiling","elevation","destroyPlane"}) do
        local f=fixture()
        f.enemy(Vector3.new(10,3.5,0))
        if kind=="ceiling" then f.config.cameraHit={Position=Vector3.new(0,4,0)}
        elseif kind=="elevation" then f.config.floorHeight=10
        else f.WS.FallenPartsDestroyHeight=-5 end
        f.enable(true) f.advance(1)
        assert(pivotCount(f)==0 and not active(f),"unsafe geometry accepted: "..kind)
        assert(f.camera.CameraSubject==f.hum)
    end
end)

test("unsafe terrain appearing during activity stops and restores camera",function()
    local f=fixture()
    f.enemy(Vector3.new(10,3.5,0))
    f.enable(true) f.advance(0.3)
    local n=pivotCount(f)
    f.config.floor=false f.advance(2)
    assert(pivotCount(f)==n and not active(f) and f.camera.CameraSubject==f.hum)
end)

test("CharacterRemoving blocks old character until a fresh spawn",function()
    local f=fixture()
    local _,_,enemyRoot=f.enemy(Vector3.new(10,3.5,0))
    f.enable(true) f.advance(0.3)
    f.lp.CharacterRemoving:Fire(f.ch)
    local n=pivotCount(f)
    f.advance(0.8)
    assert(not active(f) and pivotCount(f)==n)
    local newCh,newHum,newRoot=f.character(f.WS,Vector3.new(100,3.5,0))
    f.lp.Character=newCh f.camera.CameraSubject=newHum
    enemyRoot.CFrame=CFrame.new(110,3.5,0)
    f.lp.CharacterAdded:Fire(newCh)
    f.advance(1)
    assert(active(f) and #(newCh.Pivots or {})>0 and pivotCount(f)==n)
    for _,dest in ipairs(newCh.Pivots) do assert(distanceXZ(dest.Position,Vector3.new(100,3.5,0))<=20.00001) end
    f.enable(false) f.advance(0.5)
    assert(f.camera.CameraSubject==newHum)
end)

test("same-character revival starts a fresh activation circle",function()
    local f=fixture()
    f.enemy(Vector3.new(10,3.5,0))
    f.enable(true) f.advance(0.3)
    f.hum.Health=0 f.hum.State="Dead" f.hum.Died:Fire()
    f.advance(0.7)
    local n=pivotCount(f)
    f.hum.Health=100 f.hum.State="Running"
    f.advance(0.5)
    assert(active(f) and pivotCount(f)>n)
end)

test("CurrentCamera replacement releases old proxy and restores new camera safely",function()
    local f=fixture()
    f.enemy(Vector3.new(10,3.5,0))
    f.enable(true) f.advance(0.3)
    local oldCamera=f.camera
    local newCamera=f.node("Camera","ReplacementCamera") newCamera.Parent=f.WS
    newCamera.CameraType="Custom" newCamera.CameraSubject=f.hum newCamera.FieldOfView=80
    newCamera.CFrame=CFrame.new(0,20,30) newCamera.Focus=CFrame.new(f.root.Position)
    f.WS.CurrentCamera=newCamera
    assert(oldCamera.CameraSubject==f.hum and not active(f))
    f.advance(0.8)
    assert(active(f) and newCamera.CameraSubject~=f.hum)
    f.enable(false) f.advance(0.5)
    assert(oldCamera.CameraSubject==f.hum and newCamera.CameraSubject==f.hum)
    assert(newCamera.FieldOfView==80 and newCamera.CameraType=="Custom")
end)

test("reload and Destroy leave no stale connections or movement",function()
    local f=fixture()
    f.enemy(Vector3.new(10,3.5,0))
    f.enable(true) f.advance(0.3)
    local old=f.api
    f.api=f.reload()
    f.advance(0.8)
    assert(f.Run.Heartbeat:Count()==1 and f.Run.RenderStepped:Count()==1)
    assert(f.lp.CharacterAdded:Count()==1 and f.lp.CharacterRemoving:Count()==1 and f.hum.Died:Count()==1)
    old.SetEnabled(true)
    f.api.Destroy()
    local n=pivotCount(f)
    f.advance(1)
    assert(pivotCount(f)==n and not active(f) and f.camera.CameraSubject==f.hum)
    assert(f.Run.Heartbeat:Count()==0 and f.Run.RenderStepped:Count()==0)
    assert(f.lp.CharacterAdded:Count()==0 and f.lp.CharacterRemoving:Count()==0 and f.hum.Died:Count()==0)
    assert(f.WS:GetPropertyChangedSignal("CurrentCamera"):Count()==0)
end)

test("footprint corners reject unsupported or unsafe ledges",function()
    for _,mode in ipairs({"missing","height","steep","water"}) do
        local f=fixture()
        f.enemy(Vector3.new(10,3.5,0))
        f.config.supportMode=mode
        f.enable(true) f.advance(1)
        assert(pivotCount(f)==0 and not active(f),"unsafe support accepted: "..mode)
        assert(f.camera.CameraSubject==f.hum)
    end
end)

test("destroyed camera proxy is released without stale teleporting",function()
    local f=fixture()
    f.enemy(Vector3.new(10,3.5,0))
    f.enable(true) f.advance(0.3)
    local proxy=f.camera.CameraSubject
    proxy:Destroy()
    local n=pivotCount(f)
    f.advance(0.1)
    assert(pivotCount(f)==n and not active(f) and f.camera.CameraSubject==f.hum)
    f.advance(0.7)
    assert(active(f) and f.camera.CameraSubject~=proxy)
end)

test("external character movement is not pulled back into the old circle",function()
    local f=fixture()
    f.enemy(Vector3.new(10,3.5,0))
    f.enable(true) f.advance(0.3)
    local n=pivotCount(f)
    f.root.CFrame=CFrame.new(200,3.5,0)
    f.advance(1)
    assert(pivotCount(f)==n and f.root.Position==Vector3.new(200,3.5,0))
    assert(not active(f) and f.camera.CameraSubject==f.hum)
end)

test("movement ownership lasts through release and epochs change only on ownership transitions",function()
    local f=fixture()
    f.enemy(Vector3.new(10,3.5,0))
    local initial=f.C.State.EvasiveMovementEpoch
    f.enable(true) f.advance(0.3)
    assert(active(f) and f.C.State.EvasiveMovementEpoch==initial+1)
    f.enable(false) f.advance(0.1)
    assert(active(f) and f.C.State.EvasiveMovementEpoch==initial+1)
    f.advance(0.3)
    assert(not active(f) and f.C.State.EvasiveMovementEpoch==initial+2)
end)

print(string.format("%d evasive scenarios passed",passed))
