local function signal()
    local callbacks = {}
    local s = {}
    function s:Connect(fn)
        local connection = {Connected = true}
        callbacks[connection] = fn
        function connection:Disconnect() self.Connected = false callbacks[self] = nil end
        return connection
    end
    function s:Fire(...)
        local copy = {}
        for c, fn in pairs(callbacks) do copy[#copy+1] = {c,fn} end
        for _, entry in ipairs(copy) do if entry[1].Connected then entry[2](...) end end
    end
    function s:Count() local n=0 for _ in pairs(callbacks) do n+=1 end return n end
    return s
end

local Vector3 = {}
local vmt = {}
function Vector3.new(x,y,z) return setmetatable({X=x or 0,Y=y or 0,Z=z or 0},vmt) end
Vector3.zero=Vector3.new()
Vector3.yAxis=Vector3.new(0,1,0)
Vector3.xAxis=Vector3.new(1,0,0)
Vector3.zAxis=Vector3.new(0,0,1)
vmt.__index=function(v,k)
    if k=="Magnitude" then return math.sqrt(v.X*v.X+v.Y*v.Y+v.Z*v.Z) end
    if k=="Unit" then local m=v.Magnitude return m>0 and v/m or Vector3.zero end
    return Vector3[k]
end
vmt.__add=function(a,b) return Vector3.new(a.X+b.X,a.Y+b.Y,a.Z+b.Z) end
vmt.__sub=function(a,b) return Vector3.new(a.X-b.X,a.Y-b.Y,a.Z-b.Z) end
vmt.__unm=function(a) return Vector3.new(-a.X,-a.Y,-a.Z) end
vmt.__mul=function(a,b) if type(a)=="number" then return Vector3.new(a*b.X,a*b.Y,a*b.Z) end return Vector3.new(a.X*b,a.Y*b,a.Z*b) end
vmt.__div=function(a,b) return Vector3.new(a.X/b,a.Y/b,a.Z/b) end
vmt.__eq=function(a,b) return a.X==b.X and a.Y==b.Y and a.Z==b.Z end
function Vector3:Dot(b) return self.X*b.X+self.Y*b.Y+self.Z*b.Z end
function Vector3:Cross(b) return Vector3.new(self.Y*b.Z-self.Z*b.Y,self.Z*b.X-self.X*b.Z,self.X*b.Y-self.Y*b.X) end
function Vector3:Lerp(b,a) return self+(b-self)*a end

local CFrame = {}
local cmt = {}
local function cf(pos,look) return setmetatable({Position=pos,LookVector=look or Vector3.new(0,0,-1),UpVector=Vector3.yAxis,RightVector=Vector3.xAxis},cmt) end
function CFrame.new(a,b,c)
    if type(a)=="table" then return cf(a,b and (b-a).Unit or nil) end
    return cf(Vector3.new(a,b,c))
end
function CFrame.lookAt(a,b) return cf(a,(b-a).Unit) end
function CFrame.Angles() return cf(Vector3.zero) end
cmt.__index=function(c,k) if k=="Rotation" then return cf(Vector3.zero,c.LookVector) end return CFrame[k] end
cmt.__mul=function(a,b) if getmetatable(b)==vmt then return a.Position+b end return cf(a.Position+b.Position,b.LookVector) end
cmt.__add=function(a,b) return cf(a.Position+b,a.LookVector) end
cmt.__sub=function(a,b) return cf(a.Position-b,a.LookVector) end
function CFrame:Lerp(b,t) return cf(self.Position:Lerp(b.Position,t),self.LookVector:Lerp(b.LookVector,t)) end
function CFrame:VectorToWorldSpace(v) return v end
function CFrame:PointToWorldSpace(v) return self.Position+v end
function CFrame:ToObjectSpace(v) return cf(v.Position-self.Position,v.LookVector) end

local function node(class,name)
    local n={_props={ClassName=class,Name=name or class},_children={},_signals={},_attributes={}}
    local methods={}
    function methods:IsA(c) return c==class or c=="Instance" or (c=="BasePart" and (class=="Part" or class=="MeshPart")) end
    function methods:GetChildren() local out={} for _,v in ipairs(self._children) do if v.Parent==self then out[#out+1]=v end end return out end
    function methods:GetDescendants() local out={} local function walk(o) for _,v in ipairs(o:GetChildren()) do out[#out+1]=v walk(v) end end walk(self) return out end
    function methods:FindFirstChild(name,recursive)
        for _,v in ipairs(self:GetChildren()) do if v.Name==name then return v end end
        if recursive then for _,v in ipairs(self:GetDescendants()) do if v.Name==name then return v end end end
    end
    function methods:FindFirstChildOfClass(c) for _,v in ipairs(self:GetChildren()) do if v.ClassName==c then return v end end end
    function methods:FindFirstChildWhichIsA(c,recursive) for _,v in ipairs(recursive and self:GetDescendants() or self:GetChildren()) do if v:IsA(c) then return v end end end
    function methods:IsDescendantOf(parent) local p=self.Parent while p do if p==parent then return true end p=p.Parent end return false end
    function methods:GetAttribute(k) return self._attributes[k] end
    function methods:SetAttribute(k,v) self._attributes[k]=v end
    function methods:GetPropertyChangedSignal(k) if not self._signals[k] then self._signals[k]=signal() end return self._signals[k] end
    function methods:GetState() return self.State or "Running" end
    function methods:GetPivot() return self.PrimaryPart and self.PrimaryPart.CFrame or CFrame.new() end
    function methods:GetBoundingBox() return self:GetPivot(),Vector3.new(2,5,2) end
    function methods:PivotTo(value)
        self.Pivots=self.Pivots or {}
        self.Pivots[#self.Pivots+1]=value
        if self.PrimaryPart then self.PrimaryPart.CFrame=value end
    end
    function methods:Destroy() self.Parent=nil self.Destroyed=true end
    local mt={}
    mt.__index=function(o,k) return methods[k] or o._props[k] end
    mt.__newindex=function(o,k,v)
        local old=o._props[k]
        o._props[k]=v
        if k=="CFrame" then o._props.Position=v.Position end
        if k=="Parent" and v and old~=v then
            v._children[#v._children+1]=o
            if v.ChildAdded then v.ChildAdded:Fire(o) end
        end
        if o._signals[k] then o._signals[k]:Fire() end
    end
    setmetatable(n,mt)
    n.ChildAdded=signal() n.ChildRemoved=signal() n.AncestryChanged=signal()
    if class=="Part" or class=="MeshPart" then
        n.CFrame=CFrame.new() n.Size=Vector3.new(2,2,1) n.CanCollide=true
        n.AssemblyLinearVelocity=Vector3.zero n.AssemblyAngularVelocity=Vector3.zero
    elseif class=="Humanoid" then
        n.Health=100 n.HipHeight=2 n.Died=signal() n.HealthChanged=signal() n.StateChanged=signal()
    end
    return n
end

local function character(parent,pos,name)
    local ch=node("Model",name or "PlayerCharacter")
    ch.Parent=parent
    local root=node("Part","HumanoidRootPart") root.CFrame=CFrame.new(pos) root.Parent=ch
    local hum=node("Humanoid","Humanoid") hum.Parent=ch
    ch.PrimaryPart=root
    return ch,hum,root
end
