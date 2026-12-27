local function fixture(options)
    options=options or {}
    local now=0
    local scheduled={}
    local task={}
    local function enqueue(thread,at,args) scheduled[#scheduled+1]={thread=thread,at=at,args=args or {}} end
    local function resume(entry)
        if coroutine.status(entry.thread)=="dead" then return end
        local ok,delay=coroutine.resume(entry.thread,table.unpack(entry.args))
        assert(ok,delay)
        if coroutine.status(entry.thread)~="dead" then enqueue(entry.thread,now+(tonumber(delay) or 0.01)) end
    end
    function task.wait(delay) return coroutine.yield(delay or 0.01) end
    function task.spawn(fn,...) local co=coroutine.create(fn) resume({thread=co,args={...}}) return co end
    function task.defer(fn,...) local co=coroutine.create(fn) enqueue(co,now,{...}) return co end
    function task.delay(delay,fn,...) local co=coroutine.create(fn) enqueue(co,now+delay,{...}) return co end
    function task.cancel(co) coroutine.close(co) end
    local os={clock=function() return now end}
    local _G={}
    local config={floor=true,floorHeight=0,slope=1,water=false,blocked=false,rayError=false,boxError=false,samples={},rng={},otherPlayers={}}
    local WS=node("Workspace","Workspace") WS.FallenPartsDestroyHeight=-500
    local ground=node("Part","Ground") ground.Parent=WS
    local chars=node("Folder","Characters") chars.Parent=WS
    local ch,hum,root=character(WS,Vector3.new(0,3.5,0))
    local lp=node("Player","LocalPlayer")
    lp.Parent=node("Players","Players")
    lp.Character=ch lp.CharacterAdded=signal() lp.CharacterRemoving=signal()
    lp.CameraMode="Classic" lp.CameraMinZoomDistance=0.5 lp.CameraMaxZoomDistance=128
    local Players=lp.Parent Players.LocalPlayer=lp
    function Players:GetPlayers() return {lp} end
    function Players:GetPlayerFromCharacter(c) return c==lp.Character and lp or (config.otherPlayers[c] and {} or nil) end
    local camera=node("Camera","Camera") camera.Parent=WS
    camera.CameraType="Custom" camera.CameraSubject=hum camera.FieldOfView=70
    camera.CFrame=CFrame.new(Vector3.new(0,12,18),root.Position)
    camera.Focus=CFrame.new(root.Position)
    WS.CurrentCamera=camera
    local Run={Heartbeat=signal(),RenderStepped=signal(),bound={}}
    function Run:BindToRenderStep(name,priority,fn) assert(not self.bound[name],"duplicate render binding") self.bound[name]=fn end
    function Run:UnbindFromRenderStep(name) self.bound[name]=nil end
    function WS:Raycast(origin,direction,params)
        if config.rayError then error("ray unavailable") end
        if math.abs(direction.X)<0.0001 and math.abs(direction.Z)<0.0001 and direction.Y<0 then
            if direction.Y < -10 then config.samples[#config.samples+1]={origin=origin,radiusU=config.rng[#config.rng-1],angleU=config.rng[#config.rng]} end
            if not config.floor then return nil end
            if direction.Y > -10 and config.supportMode then
                if config.supportMode=="missing" then return nil end
                return {Position=Vector3.new(origin.X,config.supportMode=="height" and config.floorHeight-2 or config.floorHeight,origin.Z),
                    Normal=Vector3.new(0,config.supportMode=="steep" and 0.1 or 1,0),Instance=ground,
                    Material=config.supportMode=="water" and "Water" or "Grass"}
            end
            return {Position=Vector3.new(origin.X,config.floorHeight,origin.Z),Normal=Vector3.new(0,config.slope,0),Instance=ground,Material=config.water and "Water" or "Grass"}
        end
        return config.cameraHit
    end
    function WS:GetPartBoundsInBox(cf,size,params)
        if config.boxError then error("box unavailable") end
        return config.blocked and {ground} or {}
    end
    function WS:GetPartBoundsInRadius(...) return {} end
    local services={Players=Players,Workspace=WS,RunService=Run,UserInputService={InputChanged=signal(),InputBegan=signal(),InputEnded=signal(),MouseBehavior="Default",TouchEnabled=false}}
    local game={}
    function game:GetService(name) assert(services[name],"missing mock service "..name) return services[name] end
    local workspace=WS
    local Enum={CameraType={Custom="Custom",Scriptable="Scriptable"},CameraMode={Classic="Classic",LockFirstPerson="LockFirstPerson"},
        HumanoidStateType={Dead="Dead"},RaycastFilterType={Exclude="Exclude",Include="Include"},Material={Water="Water"},
        RenderPriority={Camera={Value=200}},MouseBehavior={Default="Default",LockCenter="LockCenter"},
        UserInputType={MouseMovement="MouseMovement",MouseButton2="MouseButton2",Touch="Touch",Gamepad1="Gamepad1"},KeyCode={Thumbstick2="Thumbstick2"}}
    local RaycastParams={new=function() return {} end}
    local OverlapParams={new=function() return {} end}
    local Instance={new=function(class) return node(class) end}
    local Random={}
    function Random.new()
        local seed=12345
        return {NextNumber=function(self,a,b)
            seed=(seed*16807)%2147483647
            local u=seed/2147483647
            config.rng[#config.rng+1]=u
            if a~=nil then return a+(b-a)*u end
            return u
        end}
    end
    local function typeof(value)
        if getmetatable(value)==vmt then return "Vector3" end
        if getmetatable(value)==cmt then return "CFrame" end
        if type(value)=="table" and value._props then return "Instance" end
        return type(value)
    end
    local warnings={}
    local function warn(...) warnings[#warnings+1]={...} end
    local toggles={}
    local tab={}
    function tab:Toggle(spec)
        toggles[spec.Title]=spec
        return {Set=function(self,value) spec.Value=value end,SetValue=function(self,value) spec.Value=value end}
    end
    function tab:Section(...) end
    function tab:Paragraph(...) end
    local UI={Tabs={Player=tab}}
    local C={LocalPlayer=lp,Services={Players=Players,WS=WS,Workspace=WS,Run=Run,RunService=Run},State={Toggles={}},Config={}}
    local initialize=(function()
__SOURCE__
    end)()
    local api=initialize(C,nil,UI)
    local function advance(seconds,dt)
        dt=dt or 0.1
        local finish=now+seconds
        while now<finish-1e-8 do
            local step=math.min(dt,finish-now)
            now+=step
            local ready={}
            for i=#scheduled,1,-1 do if scheduled[i].at<=now then ready[#ready+1]=table.remove(scheduled,i) end end
            for i=#ready,1,-1 do resume(ready[i]) end
            Run.Heartbeat:Fire(step)
            Run.RenderStepped:Fire(step)
            local callbacks={} for _,fn in pairs(Run.bound) do callbacks[#callbacks+1]=fn end
            for _,fn in ipairs(callbacks) do fn(step) end
        end
    end
    local function enable(value)
        local n=0
        for _,spec in pairs(toggles) do spec.Callback(value) n+=1 end
        assert(n==1,"expected a single Evasive toggle")
    end
    local function enemy(pos,name)
        return character(chars,pos,name or "Cultist")
    end
    return {api=api,C=C,UI=UI,lp=lp,WS=WS,Run=Run,ch=ch,hum=hum,root=root,camera=camera,config=config,
        enable=enable,advance=advance,enemy=enemy,character=character,node=node,now=function() return now end,
        warnings=warnings,reload=function() return initialize(C,nil,UI) end}
end
