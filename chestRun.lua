-- chestRun.lua

return function(C, R, UI)
    C  = C  or _G.C
    UI = UI or _G.UI
    assert(C and UI and UI.Tabs and UI.Tabs.ChestRun, "chestRun.lua: missing context or ChestRun tab")

    local Players = game:GetService("Players")
    local RS = game:GetService("ReplicatedStorage")
    local WS = game:GetService("Workspace")
    local PPS = game:GetService("ProximityPromptService")
    local RunService = game:GetService("RunService")

    local lp = C.LocalPlayer or Players.LocalPlayer
    local ChestRunTab = UI.Tabs.ChestRun

    C.State = C.State or { Toggles = {} }
    C.State.Toggles = C.State.Toggles or {}

    if C.State.Toggles.ChestTrack == nil then
        C.State.Toggles.ChestTrack = true
    end
    if C.State.Toggles.ChestRun == nil then
        C.State.Toggles.ChestRun = false
    end

    if not tonumber(C.State.ChestCaptureRadius) then
        C.State.ChestCaptureRadius = 22.00
    end
    if not tonumber(C.State.ChestSpawnRadius) then
        C.State.ChestSpawnRadius = 10.00
    end

    if _G.__ChestRunModule and type(_G.__ChestRunModule.Destroy) == "function" then
        pcall(function() _G.__ChestRunModule.Destroy() end)
    end

    local alive = true
    local conns = {}
    local function bind(conn)
        conns[#conns + 1] = conn
        return conn
    end

    local trackOn = false
    local runOn = false
    local runEpoch = 0
    local characterEpoch = 0
    local invalidCharacters = setmetatable({}, { __mode = "k" })
    local removedCharacters = setmetatable({}, { __mode = "k" })
    local suspendCaptured
    local resumeCaptured
    local pendingAttempt = nil

    local function hrp()
        local ch = lp.Character
        if not (ch and ch.Parent) or invalidCharacters[ch] then return nil end
        local hum = ch:FindFirstChildOfClass("Humanoid")
        local root = ch:FindFirstChild("HumanoidRootPart")
        if not (hum and hum.Health > 0 and root and root.Parent) then return nil end
        if hum:GetState() == Enum.HumanoidStateType.Dead then return nil end
        return root
    end

    local function newOperation()
        if C.State.EvasiveMovementActive or not (alive and runOn and trackOn and hrp()) then return nil end
        return {
            character = lp.Character, characterEpoch = characterEpoch, runEpoch = runEpoch,
            movementEpoch = C.State.EvasiveMovementEpoch or 0,
        }
    end

    local function operationValid(op)
        return op ~= nil and alive and runOn and trackOn and not C.State.EvasiveMovementActive
            and op.character == lp.Character
            and op.characterEpoch == characterEpoch and op.runEpoch == runEpoch
            and op.movementEpoch == (C.State.EvasiveMovementEpoch or 0)
            and hrp() ~= nil
    end

    local function waitOperation(op, duration)
        local deadline = os.clock() + math.max(duration, 0)
        while operationValid(op) and os.clock() < deadline do
            task.wait(math.min(0.05, deadline - os.clock()))
        end
        return operationValid(op)
    end

    local characterConns = {}
    local function disconnectCharacter()
        for _, conn in ipairs(characterConns) do conn:Disconnect() end
        table.clear(characterConns)
    end

    local function invalidateCharacter(ch, removing)
        if ch ~= lp.Character then return end
        if removing then removedCharacters[ch] = true end
        invalidCharacters[ch] = true
        characterEpoch += 1
        if suspendCaptured then suspendCaptured() end
    end

    local function watchCharacter(ch)
        disconnectCharacter()
        removedCharacters[ch] = nil
        characterEpoch += 1
        if suspendCaptured then suspendCaptured() end
        local watchedHumanoid
        local function watchHumanoid()
            local hum = ch:FindFirstChildOfClass("Humanoid")
            if not hum or hum == watchedHumanoid then return end
            watchedHumanoid = hum
            local function refreshLife()
                if not alive or ch ~= lp.Character or ch:FindFirstChildOfClass("Humanoid") ~= hum then return end
                if hum.Health <= 0 or hum:GetState() == Enum.HumanoidStateType.Dead then
                    if not invalidCharacters[ch] then invalidateCharacter(ch) end
                elseif invalidCharacters[ch] and not removedCharacters[ch] and ch.Parent then
                    -- Revival may reuse the same character. A new epoch permits
                    -- fresh work without making any pre-death operation valid.
                    invalidCharacters[ch] = nil
                    characterEpoch += 1
                    if resumeCaptured then resumeCaptured() end
                end
            end
            characterConns[#characterConns + 1] = hum.Died:Connect(function()
                if ch:FindFirstChildOfClass("Humanoid") == hum then invalidateCharacter(ch) end
            end)
            characterConns[#characterConns + 1] = hum.HealthChanged:Connect(refreshLife)
            characterConns[#characterConns + 1] = hum.StateChanged:Connect(refreshLife)
            refreshLife()
        end
        characterConns[#characterConns + 1] = ch.ChildAdded:Connect(watchHumanoid)
        watchHumanoid()
    end

    bind(lp.CharacterRemoving:Connect(function(ch)
        invalidateCharacter(ch, true)
    end))
    bind(lp.CharacterAdded:Connect(watchCharacter))
    if lp.Character then watchCharacter(lp.Character) end

    local function mainPart(obj)
        if not obj or not obj.Parent then return nil end
        if obj:IsA("BasePart") then return obj end
        if obj:IsA("Model") then
            if obj.PrimaryPart then return obj.PrimaryPart end
            return obj:FindFirstChildWhichIsA("BasePart", true)
        end
        return nil
    end

    local function pivotAny(inst, cf)
        if not (inst and inst.Parent) then return end
        if inst:IsA("Model") then
            pcall(function() inst:PivotTo(cf) end)
            return
        end
        local p = mainPart(inst)
        if p then
            pcall(function() p.CFrame = cf end)
        end
    end

    local function modelWorldPos(m)
        if not (m and m.Parent) then return nil end
        local mp = mainPart(m)
        if mp then return mp.Position end
        local ok, cf = pcall(function() return m:GetPivot() end)
        return ok and cf.Position or nil
    end

    local function itemsFolder()
        local items = WS:FindFirstChild("Items")
        if items then return items end

        local ugc = game:FindFirstChild("Ugc") or WS:FindFirstChild("Ugc")
        if ugc and ugc.Parent then
            local wroot = ugc:FindFirstChild("Workspace")
            if wroot and wroot.Parent then
                local it = wroot:FindFirstChild("Items")
                if it then return it end
            end
            local it2 = ugc:FindFirstChild("Items")
            if it2 then return it2 end
        end

        return nil
    end

    local function isUnderItems(inst, itemsRoot)
        if not (inst and inst.Parent and itemsRoot and itemsRoot.Parent) then return false end
        return inst == itemsRoot or inst:IsDescendantOf(itemsRoot)
    end

    local function isChestName(n)
        if type(n) ~= "string" then return false end
        return n:match("Chest%d*$") ~= nil or n:match("Chest$") ~= nil
    end

    local function isSnowChestName(n)
        if type(n) ~= "string" then return false end
        return (n == "Snow Chest") or (n:match("^Snow Chest%d+$") ~= nil)
    end

    local function isHalloweenChestName(n)
        return false
    end

    local function getRemote(...)
        local f = RS:FindFirstChild("RemoteEvents")
        if not f then return nil end
        for i = 1, select("#", ...) do
            local n = select(i, ...)
            local x = f:FindFirstChild(n)
            if x then return x end
        end
        return nil
    end

    local CHEST_WAIT_AFTER_TELEPORT_BEFORE_OPEN = 0.2
    local CHEST_OPEN_CONFIRM_TIMEOUT_SECONDS = 4.0
    local CHEST_DELAY_AFTER_COLLECTION_BEFORE_NEXT = 0.05
    local CHEST_RETRY_WAIT_SECONDS = 2.0
    local CHEST_CONFIRM_POLL_INTERVAL = 0.10
    local AUTO_STOP_IF_EMPTY_SECONDS = 8.0
    local CHEST_COLLECT_WINDOW_SECONDS = 1.0
    local CHEST_COLLECT_POLL_INTERVAL = 0.08
    local CHEST_FAST_POLL_INTERVAL = 0.03
    local CHEST_FAST_POLL_DURATION = 0.60
    local CHEST_QUIET_GRACE_SECONDS = 0.35
    local CHEST_MAX_COLLECT_WINDOW_SECONDS = 3.0
    local CHEST_CAPTURE_MAX_PER_POLL = 180

    C.State.ChestWaitAfterTeleportBeforeOpen = CHEST_WAIT_AFTER_TELEPORT_BEFORE_OPEN
    C.State.ChestOpenConfirmTimeoutSeconds = CHEST_OPEN_CONFIRM_TIMEOUT_SECONDS
    C.State.ChestDelayAfterCollectionBeforeNext = CHEST_DELAY_AFTER_COLLECTION_BEFORE_NEXT
    C.State.ChestRetryWaitSeconds = CHEST_RETRY_WAIT_SECONDS

    local UID_OPEN_KEY = tostring(lp.UserId) .. "Opened"

    local function chestOpened(chestModel)
        if not chestModel then return false end
        local ok, v = pcall(function() return chestModel:GetAttribute(UID_OPEN_KEY) end)
        return ok and v == true
    end

    local EXCLUDE_NAMES = {
        ["Stronghold Diamond Chest"] = true,
        ["Mossy Chest"] = true,
    }

    local STRONGHOLD_EXCLUDE_RADIUS = 15.0
    local FRONT_DIST = 4.0
    local STAND_UP = 2.5
    local CHEST_FLOOR_RAY_DEPTH = 80.0
    local CHEST_LOOT_RAY_UP_DISTANCE = 38.0
    local CHEST_LOOT_RAY_START_PAD = 0.40
    local CHEST_LOOT_RAY_OFF = 1.05
    local CHEST_LOOT_RAY_OFFSETS = {
        Vector3.new(0, 0, 0),
        Vector3.new( CHEST_LOOT_RAY_OFF, 0, 0),
        Vector3.new(-CHEST_LOOT_RAY_OFF, 0, 0),
        Vector3.new(0, 0,  CHEST_LOOT_RAY_OFF),
        Vector3.new(0, 0, -CHEST_LOOT_RAY_OFF),
        Vector3.new( CHEST_LOOT_RAY_OFF, 0,  CHEST_LOOT_RAY_OFF),
        Vector3.new( CHEST_LOOT_RAY_OFF, 0, -CHEST_LOOT_RAY_OFF),
        Vector3.new(-CHEST_LOOT_RAY_OFF, 0,  CHEST_LOOT_RAY_OFF),
        Vector3.new(-CHEST_LOOT_RAY_OFF, 0, -CHEST_LOOT_RAY_OFF),
    }

    local CHEST_FWD_WALL_RAY_DISTANCE = 42.0
    local CHEST_FWD_WALL_COLS = 9
    local CHEST_FWD_WALL_ROWS = 7
    local CHEST_FWD_WALL_HALF_WIDTH = 8.0
    local CHEST_FWD_WALL_HALF_HEIGHT = 5.0
    local CHEST_FWD_WALL_START_AHEAD = 1.25
    local CHEST_FWD_WALL_START_UP = 2.0
    local CHEST_FWD_WALL_MAX_RAYS = 90

    local function makeChestRayParams(extras)
        local params = RaycastParams.new()
        params.FilterType = Enum.RaycastFilterType.Exclude
        params.IgnoreWater = true

        local ex = { lp.Character }
        local items = WS:FindFirstChild("Items")
        if items then table.insert(ex, items) end

        local map = WS:FindFirstChild("Map")
        if map then
            local fol = map:FindFirstChild("Foliage")
            if fol then table.insert(ex, fol) end
        end

        if extras then
            for i = 1, #extras do
                local v = extras[i]
                if v then table.insert(ex, v) end
            end
        end

        params.FilterDescendantsInstances = ex
        return params
    end

    local function makeLootRayParams(extras)
        local params = RaycastParams.new()
        params.FilterType = Enum.RaycastFilterType.Exclude
        params.IgnoreWater = true

        local ex = { lp.Character }
        local map = WS:FindFirstChild("Map")
        if map then table.insert(ex, map) end

        if extras then
            for i = 1, #extras do
                local v = extras[i]
                if v then table.insert(ex, v) end
            end
        end

        params.FilterDescendantsInstances = ex
        return params
    end

    local function floorAtFromChestTop(chestModel, chestTopY, xz)
        local params = makeChestRayParams({ chestModel })
        local start = Vector3.new(xz.X, chestTopY + 2.0, xz.Z)
        local hit = WS:Raycast(start, Vector3.new(0, -CHEST_FLOOR_RAY_DEPTH, 0), params)
        return hit and hit.Position or nil
    end

    local function hasLineOfSightToChest(standPos, chestModel, chestCenter)
        local params = makeChestRayParams({ chestModel })
        local from = standPos + Vector3.new(0, 1.0, 0)
        local to = chestCenter + Vector3.new(0, 0.8, 0)
        local dir = (to - from)
        if dir.Magnitude < 0.05 then return true end
        local hit = WS:Raycast(from, dir, params)
        if not hit then return true end
        if hit.Instance and hit.Instance:IsDescendantOf(chestModel) then return true end
        return false
    end

    local function hingeBackCenter(m)
        local pts = {}
        for _, d in ipairs(m:GetDescendants()) do
            if d.Name == "Hinge" then
                if d:IsA("BasePart") then
                    pts[#pts + 1] = d.Position
                elseif d:IsA("Model") then
                    local mp = mainPart(d)
                    if mp then pts[#pts + 1] = mp.Position end
                end
            end
        end
        if #pts == 0 then return nil end
        local sum = Vector3.new(0, 0, 0)
        for _, p in ipairs(pts) do sum += p end
        return sum / #pts
    end

    local function teleportToCF(cf)
        if C.State.EvasiveMovementActive then return false end
        local root = hrp()
        if not root then return false end
        local ch = lp.Character
        if ch then pcall(function() ch:PivotTo(cf) end) end
        return pcall(function() root.CFrame = cf end)
    end

    local function teleportNearChest(m)
        if not (m and m.Parent and m:IsA("Model")) then return false end
        if EXCLUDE_NAMES[m.Name] or isSnowChestName(m.Name) or isHalloweenChestName(m.Name) then
            return false
        end

        local mp = mainPart(m)
        if not mp then return false end

        local chestCenter = mp.Position
        local chestTopY = mp.Position.Y + (mp.Size.Y * 0.5)
        local hingePos = hingeBackCenter(m)
        local root = hrp()

        local dirs = {}
        local function addDir(v)
            if not v then return end
            if v.Magnitude < 1e-3 then return end
            dirs[#dirs + 1] = v.Unit
        end

        if hingePos then
            local v = (chestCenter - hingePos)
            if v.Magnitude < 1e-3 then v = -mp.CFrame.LookVector end
            addDir(v)
        end

        if root then addDir(root.Position - chestCenter) end
        addDir(mp.CFrame.LookVector)
        addDir(-mp.CFrame.LookVector)
        addDir(mp.CFrame.RightVector)
        addDir(-mp.CFrame.RightVector)
        addDir((mp.CFrame.LookVector + mp.CFrame.RightVector))
        addDir((mp.CFrame.LookVector - mp.CFrame.RightVector))
        addDir((-mp.CFrame.LookVector + mp.CFrame.RightVector))
        addDir((-mp.CFrame.LookVector - mp.CFrame.RightVector))

        local bestCF = nil
        for i = 1, #dirs do
            local dir = dirs[i]
            local desired = chestCenter + dir * FRONT_DIST
            local floorPos = floorAtFromChestTop(m, chestTopY, desired)
            local standY = floorPos and (floorPos.Y + STAND_UP) or (chestCenter.Y + STAND_UP)
            local standPos = Vector3.new(desired.X, standY, desired.Z)
            if hasLineOfSightToChest(standPos, m, chestCenter) then
                bestCF = CFrame.new(standPos, chestCenter)
                break
            end
        end

        if not bestCF then
            local fallbackPos = chestCenter + (-mp.CFrame.LookVector) * FRONT_DIST
            local floorPos = floorAtFromChestTop(m, chestTopY, fallbackPos) or Vector3.new(fallbackPos.X, chestCenter.Y, fallbackPos.Z)
            local standPos = Vector3.new(fallbackPos.X, floorPos.Y + STAND_UP, fallbackPos.Z)
            bestCF = CFrame.new(standPos, chestCenter)
        end

        return teleportToCF(bestCF)
    end

    local function collectChestsSnapshot()
        local items = itemsFolder()
        if not items then return {} end
        local list = {}
        for _, m in ipairs(items:GetChildren()) do
            if m:IsA("Model") and isChestName(m.Name) then
                if not (EXCLUDE_NAMES[m.Name] or isSnowChestName(m.Name) or isHalloweenChestName(m.Name)) then
                    list[#list + 1] = m
                end
            end
        end
        return list
    end

    local function applyStrongholdExclusion(chests)
        local diamond = nil
        local dpos = nil
        for i = 1, #chests do
            if chests[i] and chests[i].Parent and chests[i].Name == "Stronghold Diamond Chest" then
                diamond = chests[i]
                dpos = modelWorldPos(diamond)
                break
            end
        end
        if not (diamond and dpos) then return end
        for i = 1, #chests do
            local m = chests[i]
            if m and m.Parent and m ~= diamond then
                local p = modelWorldPos(m)
                if p and (p - dpos).Magnitude <= STRONGHOLD_EXCLUDE_RADIUS then
                    pcall(function() m:SetAttribute(UID_OPEN_KEY, true) end)
                end
            end
        end
    end

    local function findChestPromptPreferred(chestModel)
        if not (chestModel and chestModel.Parent) then return nil end
        local main = chestModel:FindFirstChild("Main", true)
        if main and main.Parent then
            local proxAtt = main:FindFirstChild("ProximityAttachment")
            if proxAtt and proxAtt.Parent then
                local p = proxAtt:FindFirstChildWhichIsA("ProximityPrompt", true)
                if p then return p end
                local maybe = proxAtt:FindFirstChild("ProximityInteraction")
                if maybe and maybe:IsA("ProximityPrompt") then return maybe end
            end
        end
        return chestModel:FindFirstChildWhichIsA("ProximityPrompt", true)
    end

    local firePromptLastAt = setmetatable({}, { __mode = "k" })
    local FIRE_PROMPT_COOLDOWN = 0.25

    local function triggerPrompt(prompt, op)
        if not operationValid(op) or not (prompt and prompt.Parent and prompt.Enabled) then return false end

        local t = firePromptLastAt[prompt]
        if t and (os.clock() - t) < FIRE_PROMPT_COOLDOWN then return false end
        firePromptLastAt[prompt] = os.clock()

        pcall(function() prompt.RequiresLineOfSight = false end)
        pcall(function()
            if typeof(prompt.HoldDuration) == "number" and prompt.HoldDuration > 0.12 then
                prompt.HoldDuration = 0.12
            end
        end)

        RunService.Heartbeat:Wait()
        if not operationValid(op) then return false end

        local ok = pcall(function()
            PPS:TriggerPrompt(prompt)
        end)
        if ok then return true end
        if not operationValid(op) then return false end

        local ok2 = pcall(function()
            PPS:TriggerPrompt(prompt, lp)
        end)
        if ok2 then return true end
        if not operationValid(op) then return false end

        local hold = 0
        pcall(function() hold = tonumber(prompt.HoldDuration) or 0 end)

        local ok3 = pcall(function() prompt:InputHoldBegin() end)
        if not ok3 then return false end

        task.delay(math.max(0.03, hold + 0.03), function()
            if prompt and prompt.Parent then
                pcall(function() prompt:InputHoldEnd() end)
            end
        end)

        return true
    end

    local refreshDragRemotes
    local RF_Start = nil
    local RF_Stop = nil
    refreshDragRemotes = function()
        RF_Start = getRemote("RequestStartDraggingItem", "StartDraggingItem")
        RF_Stop  = getRemote("RequestStopDraggingItem", "StopDraggingItem", "StopDraggingItemRemote")
    end
    refreshDragRemotes()

    local function snapshotInst(inst)
        local snap = {}
        if inst:IsA("BasePart") then
            snap[inst] = {
                CanCollide = inst.CanCollide,
                CanQuery   = inst.CanQuery,
                CanTouch   = inst.CanTouch,
                Massless   = inst.Massless,
            }
        else
            for _, d in ipairs(inst:GetDescendants()) do
                if d:IsA("BasePart") then
                    snap[d] = {
                        CanCollide = d.CanCollide,
                        CanQuery   = d.CanQuery,
                        CanTouch   = d.CanTouch,
                        Massless   = d.Massless,
                    }
                end
            end
        end
        return snap
    end

    local function setNoCollideAny(inst, on, snap)
        if not (inst and inst.Parent) then return end
        if inst:IsA("BasePart") then
            if on then
                inst.CanCollide = false
                inst.CanQuery   = false
                inst.CanTouch   = false
                inst.Massless   = true
                inst.AssemblyLinearVelocity  = Vector3.new()
                inst.AssemblyAngularVelocity = Vector3.new()
            else
                if snap and snap[inst] then
                    inst.CanCollide = snap[inst].CanCollide
                    inst.CanQuery   = snap[inst].CanQuery
                    inst.CanTouch   = snap[inst].CanTouch
                    inst.Massless   = snap[inst].Massless
                else
                    inst.CanCollide = true
                    inst.CanQuery   = true
                    inst.CanTouch   = true
                    inst.Massless   = false
                end
                inst.AssemblyLinearVelocity  = Vector3.new()
                inst.AssemblyAngularVelocity = Vector3.new()
            end
            return
        end
        for _, d in ipairs(inst:GetDescendants()) do
            if d:IsA("BasePart") then
                if on then
                    d.CanCollide = false
                    d.CanQuery   = false
                    d.CanTouch   = false
                    d.Massless   = true
                    d.AssemblyLinearVelocity  = Vector3.new()
                    d.AssemblyAngularVelocity = Vector3.new()
                else
                    if snap and snap[d] then
                        d.CanCollide = snap[d].CanCollide
                        d.CanQuery   = snap[d].CanQuery
                        d.CanTouch   = snap[d].CanTouch
                        d.Massless   = snap[d].Massless
                    else
                        d.CanCollide = true
                        d.CanQuery   = true
                        d.CanTouch   = true
                        d.Massless   = false
                    end
                    d.AssemblyLinearVelocity  = Vector3.new()
                    d.AssemblyAngularVelocity = Vector3.new()
                end
            end
        end
    end

    local function setAnchoredAny(inst, on)
        if not (inst and inst.Parent) then return end
        if inst:IsA("BasePart") then
            inst.Anchored = on
            return
        end
        for _, d in ipairs(inst:GetDescendants()) do
            if d:IsA("BasePart") then d.Anchored = on end
        end
    end

    local DRAG_TTL = 60.0
    local DragActive = {}

    local function safeStopDrag(m)
        if not (m and RF_Stop) then return false end
        return pcall(function() RF_Stop:FireServer(m) end)
    end

    local function finallyStopDrag(m)
        task.delay(0.05, function() pcall(safeStopDrag, m) end)
        task.delay(0.20, function() pcall(safeStopDrag, m) end)
        task.delay(0.45, function() pcall(safeStopDrag, m) end)
    end

    local function dragUntrack(m)
        local rec = DragActive[m]
        if not rec then return end
        DragActive[m] = nil
        for _, c in ipairs(rec.conns) do pcall(function() c:Disconnect() end) end
    end

    local function dragTrackRelease(m)
        local rec = DragActive[m]
        if not rec then return end
        DragActive[m] = nil
        for _, c in ipairs(rec.conns) do pcall(function() c:Disconnect() end) end
        safeStopDrag(m)
    end

    local function dragStart(m)
        if not (m and m.Parent and RF_Start) then return false end
        if DragActive[m] then
            DragActive[m].t0 = os.clock()
            return true
        end
        local ok = pcall(function() RF_Start:FireServer(m) end)
        if not ok then return false end
        local c = {}
        c[#c + 1] = m.AncestryChanged:Connect(function(_, parent)
            if not parent then dragTrackRelease(m) end
        end)
        c[#c + 1] = m:GetPropertyChangedSignal("Parent"):Connect(function()
            if not m.Parent then dragTrackRelease(m) end
        end)
        DragActive[m] = { t0 = os.clock(), conns = c }
        return true
    end

    local function dragKeepAlive(m)
        local rec = DragActive[m]
        if rec then rec.t0 = os.clock() end
    end

    bind(RunService.Heartbeat:Connect(function()
        local now = os.clock()
        for m, rec in pairs(DragActive) do
            if (not m) or (not m.Parent) or (now - rec.t0) > DRAG_TTL then
                dragTrackRelease(m)
            end
        end
    end))

    local overlapParams = OverlapParams.new()
    overlapParams.MaxParts = 1000

    local function refreshOverlapFilter()
        local items = itemsFolder()
        if items and items.Parent then
            overlapParams.FilterType = Enum.RaycastFilterType.Include
            overlapParams.FilterDescendantsInstances = { items }
        else
            overlapParams.FilterType = Enum.RaycastFilterType.Include
            overlapParams.FilterDescendantsInstances = {}
        end
    end
    refreshOverlapFilter()

    local function topModelUnderItems(part, itemsRoot)
        local cur = part
        local lastModel = nil
        while cur and cur ~= WS and cur ~= itemsRoot do
            if cur:IsA("Model") then lastModel = cur end
            cur = cur.Parent
        end
        if lastModel and itemsRoot and lastModel.Parent == itemsRoot then return lastModel end
        return lastModel
    end

    local function itemKey(inst)
        return inst
    end

    local function isChestInst(inst)
        return inst and inst.Parent and inst:IsA("Model") and isChestName(inst.Name)
    end

    local CapturedSet = {}
    local CapturedList = {}
    local CapturedSnaps = {}

    local HOLD_OFFSET_Y = 10
    local HOLD_FORWARD = 1.5
    local HOLD_CLUSTER_RADIUS_MIN = 0.75
    local HOLD_CLUSTER_RADIUS_STEP = 0.08
    local HOLD_CLUSTER_RADIUS_MAX = 2.35
    local HOLD_WAVE_AMPLITUDE = 0.25
    local HOLD_WAVE_FREQUENCY = 1.35
    local HOLD_GOLDEN_ANGLE = 2.399963229728653

    local hoverConn = nil
    local function hoverFollow()
        local root = hrp()
        local items = itemsFolder()
        if not root or not (items and items.Parent) then return end
        local forward = root.CFrame.LookVector
        local right = root.CFrame.RightVector
        local basePos = root.Position + Vector3.new(0, HOLD_OFFSET_Y, 0) + forward * HOLD_FORWARD

        for i = #CapturedList, 1, -1 do
            local m = CapturedList[i]
            if m and m.Parent and isUnderItems(m, items) then
                if not dragStart(m) then continue end
                setNoCollideAny(m, true, nil)
                dragKeepAlive(m)
                setAnchoredAny(m, true)

                local idx = i
                local a = idx * HOLD_GOLDEN_ANGLE
                local r = math.min(HOLD_CLUSTER_RADIUS_MIN + HOLD_CLUSTER_RADIUS_STEP * (idx - 1), HOLD_CLUSTER_RADIUS_MAX)
                local waveY = math.sin((os.clock() * HOLD_WAVE_FREQUENCY) + idx) * HOLD_WAVE_AMPLITUDE
                local off = (right * math.cos(a) + forward * math.sin(a)) * r + Vector3.new(0, waveY, 0)

                local pos = basePos + off
                local cf = CFrame.lookAt(pos, pos + forward)
                pivotAny(m, cf)
            else
                if m and m.Parent then
                    setAnchoredAny(m, false)
                    setNoCollideAny(m, false, CapturedSnaps[m])
                end
                dragTrackRelease(m)
                CapturedSet[m] = nil
                CapturedSnaps[m] = nil
                table.remove(CapturedList, i)
            end
        end

        if #CapturedList == 0 then
            if hoverConn then pcall(function() hoverConn:Disconnect() end) end
            hoverConn = nil
        end
    end

    local function ensureHoverOn()
        if hoverConn then return end
        hoverConn = RunService.RenderStepped:Connect(hoverFollow)
    end

    local function ensureHoverOff()
        if hoverConn then pcall(function() hoverConn:Disconnect() end) end
        hoverConn = nil
    end

    local function addCaptured(m, snap)
        if CapturedSet[m] then return end
        CapturedSet[m] = true
        CapturedSnaps[m] = snap or {}
        CapturedList[#CapturedList + 1] = m
        ensureHoverOn()
    end

    local function releaseAllCaptured()
        ensureHoverOff()
        for i = #CapturedList, 1, -1 do
            local m = CapturedList[i]
            if m and m.Parent then
                local snap = CapturedSnaps[m]
                setAnchoredAny(m, false)
                setNoCollideAny(m, false, snap)
                finallyStopDrag(m)
                dragUntrack(m)
            end
            CapturedSet[m] = nil
            CapturedSnaps[m] = nil
            table.remove(CapturedList, i)
        end
        table.clear(CapturedList)
        for k, _ in pairs(CapturedSet) do CapturedSet[k] = nil end
        for k, _ in pairs(CapturedSnaps) do CapturedSnaps[k] = nil end
    end

    suspendCaptured = function()
        ensureHoverOff()
        for _, m in ipairs(CapturedList) do
            if m and m.Parent then
                setAnchoredAny(m, false)
                setNoCollideAny(m, false, CapturedSnaps[m])
            end
        end
        for m in pairs(DragActive) do dragTrackRelease(m) end
    end

    resumeCaptured = function()
        if alive and hrp() and #CapturedList > 0 then ensureHoverOn() end
    end

    local function captureInst(inst, op)
        if not operationValid(op) then return false end
        if not (inst and inst.Parent) then return false end

        local itemsRoot = itemsFolder()
        if not (itemsRoot and isUnderItems(inst, itemsRoot)) then return false end

        if CapturedSet[inst] then return false end
        if isChestInst(inst) then return false end

        refreshDragRemotes()
        if not dragStart(inst) then return false end
        local drag = DragActive[inst]
        if not waitOperation(op, 0.06) then
            if DragActive[inst] == drag then dragTrackRelease(inst) end
            return false
        end
        if not inst.Parent then return false end
        local snap = snapshotInst(inst)
        setNoCollideAny(inst, true, nil)
        setAnchoredAny(inst, true)
        addCaptured(inst, snap)
        return true
    end

    local function getCandidatesNear(pos, rad)
        local items = itemsFolder()
        if not (items and pos and rad) then return {} end
        refreshOverlapFilter()
        local ok, parts = pcall(function()
            return WS:GetPartBoundsInRadius(pos, rad, overlapParams)
        end)
        local out = {}
        local seen = {}

        local function push(inst)
            if not (inst and inst.Parent) then return end
            if not isUnderItems(inst, items) then return end
            if isChestInst(inst) then return end
            if isSnowChestName(inst.Name) or isHalloweenChestName(inst.Name) then return end
            if seen[inst] then return end
            seen[inst] = true
            out[#out + 1] = inst
        end

        if ok and type(parts) == "table" then
            for _, p in ipairs(parts) do
                if p and p.Parent and p:IsDescendantOf(items) then
                    local m = topModelUnderItems(p, items) or p
                    if m and m.Parent and (m:IsA("Model") or m:IsA("BasePart")) then
                        push(m)
                    end
                end
            end
        end

        if #out == 0 then
            for _, ch in ipairs(items:GetChildren()) do
                if (ch:IsA("Model") or ch:IsA("BasePart")) and ch.Parent then
                    local mp = mainPart(ch)
                    if mp then
                        if (mp.Position - pos).Magnitude <= rad then
                            push(ch)
                        end
                    end
                end
            end
        end

        return out
    end

    local function snapshotNearChest(chestPos, rad)
        local set = {}
        local list = getCandidatesNear(chestPos, rad)
        for i = 1, #list do
            set[itemKey(list[i])] = true
        end
        return set
    end

    local function lootRaycastCandidates(chest)
        if not (chest and chest.Parent and chest:IsA("Model")) then return {} end
        local mp = mainPart(chest)
        if not mp then return {} end

        local itemsRoot = itemsFolder()
        if not (itemsRoot and itemsRoot.Parent) then return {} end

        local chestCenter = mp.Position
        local chestTopY = mp.Position.Y + (mp.Size.Y * 0.5)
        local params = makeLootRayParams({ chest })
        local out = {}
        local seen = {}

        for i = 1, #CHEST_LOOT_RAY_OFFSETS do
            local off = CHEST_LOOT_RAY_OFFSETS[i]
            local start = Vector3.new(chestCenter.X + off.X, chestTopY + CHEST_LOOT_RAY_START_PAD, chestCenter.Z + off.Z)
            local hit = WS:Raycast(start, Vector3.new(0, CHEST_LOOT_RAY_UP_DISTANCE, 0), params)
            if hit and hit.Instance and hit.Instance.Parent and hit.Instance:IsDescendantOf(itemsRoot) then
                local part = hit.Instance
                local cand = topModelUnderItems(part, itemsRoot) or part
                if cand and cand.Parent and (not seen[cand]) and isUnderItems(cand, itemsRoot) then
                    if not isChestInst(cand) then
                        seen[cand] = true
                        out[#out + 1] = cand
                    end
                end
            end
        end

        return out
    end

    local function forwardWallRaycastCandidates(chest)
        local root = hrp()
        if not root then return {} end

        local itemsRoot = itemsFolder()
        if not (itemsRoot and itemsRoot.Parent) then return {} end

        local params = makeLootRayParams({ chest })
        local out = {}
        local seen = {}

        local chestPos = (chest and chest.Parent) and modelWorldPos(chest) or nil
        local capRad = math.max(tonumber(C.State.ChestCaptureRadius) or 22.0, (tonumber(C.State.ChestSpawnRadius) or 10.0) + 12.0)

        local forward = root.CFrame.LookVector
        local right = root.CFrame.RightVector
        local up = root.CFrame.UpVector
        local base = root.Position + forward * CHEST_FWD_WALL_START_AHEAD + Vector3.new(0, CHEST_FWD_WALL_START_UP, 0)

        local cols = math.max(1, tonumber(CHEST_FWD_WALL_COLS) or 1)
        local rows = math.max(1, tonumber(CHEST_FWD_WALL_ROWS) or 1)
        local dx = (cols > 1) and ((CHEST_FWD_WALL_HALF_WIDTH * 2) / (cols - 1)) or 0
        local dy = (rows > 1) and ((CHEST_FWD_WALL_HALF_HEIGHT * 2) / (rows - 1)) or 0

        local rayCount = 0
        for r = 0, rows - 1 do
            local y = -CHEST_FWD_WALL_HALF_HEIGHT + (dy * r)
            for c = 0, cols - 1 do
                rayCount += 1
                if rayCount > CHEST_FWD_WALL_MAX_RAYS then break end

                local x = -CHEST_FWD_WALL_HALF_WIDTH + (dx * c)
                local start = base + right * x + up * y
                local hit = WS:Raycast(start, forward * CHEST_FWD_WALL_RAY_DISTANCE, params)

                if hit and hit.Instance and hit.Instance.Parent and hit.Instance:IsDescendantOf(itemsRoot) then
                    local part = hit.Instance
                    local cand = topModelUnderItems(part, itemsRoot) or part

                    if cand and cand.Parent and (not seen[cand]) and isUnderItems(cand, itemsRoot) and (not isChestInst(cand)) then
                        local candPos = nil
                        if cand:IsA("BasePart") then
                            candPos = cand.Position
                        else
                            candPos = modelWorldPos(cand)
                        end

                        local okNear = true
                        if candPos and chestPos then
                            okNear = ((candPos - chestPos).Magnitude <= capRad)
                        elseif candPos then
                            okNear = ((candPos - root.Position).Magnitude <= capRad)
                        end

                        if okNear then
                            seen[cand] = true
                            out[#out + 1] = cand
                        end
                    end
                end
            end
            if rayCount > CHEST_FWD_WALL_MAX_RAYS then break end
        end

        return out
    end

    local function processNewCandidates(cands, preSet, maxCount, op)
        local didAny = 0
        for i = 1, #cands do
            if not operationValid(op) then break end
            local inst = cands[i]
            if inst and inst.Parent and (not isChestInst(inst)) then
                local k = itemKey(inst)
                if not (preSet and preSet[k]) then
                    local did = false
                    if not CapturedSet[inst] then
                        if captureInst(inst, op) then
                            did = true
                        end
                    end
                    if did then
                        if preSet then preSet[k] = true end
                        didAny += 1
                        if maxCount and didAny >= maxCount then break end
                    end
                end
            end
        end
        return didAny
    end

    local function processRaycastNewLoot(chest, preSet, maxCount, op)
        local cands = lootRaycastCandidates(chest)

        local wall = forwardWallRaycastCandidates(chest)
        if #wall > 0 then
            local seen = {}
            for i = 1, #cands do
                local v = cands[i]
                if v then seen[v] = true end
            end
            for i = 1, #wall do
                local inst = wall[i]
                if inst and (not seen[inst]) then
                    cands[#cands + 1] = inst
                    seen[inst] = true
                end
            end
        end

        return processNewCandidates(cands, preSet, maxCount, op)
    end

    local function processNewSinceSnapshot(pos, rad, preSet, maxCount, op)
        local cands = getCandidatesNear(pos, rad)
        return processNewCandidates(cands, preSet, maxCount, op)
    end

    -- The attempt survives character replacement independently of the unopened
    -- chest list: native opening may remove that chest from tracking immediately.
    local function openChestOnce(attempt, op)
        if not operationValid(op) then return false end
        local chest = attempt.chest
        local pos = modelWorldPos(chest) or attempt.pos
        if not pos then return false end
        attempt.pos = pos
        local preSet = attempt.preSet
        if not preSet then
            local snapRad = math.max(math.max(tonumber(C.State.ChestCaptureRadius) or 22.0, tonumber(C.State.ChestSpawnRadius) or 10.0) + 16.0, 18.0)
            preSet = snapshotNearChest(pos, snapRad)
            attempt.preSet = preSet
        end

        if not attempt.opened then
            if not (chest and chest.Parent) then return false end
            if chestOpened(chest) then
                attempt.opened = true
            else
                local prompt = findChestPromptPreferred(chest)
                if not prompt then
                    if attempt.triggered then attempt.opened = true else return false end
                else
                    -- The saved snapshot survives a death while the prompt
                    -- request or its confirmation is in progress.
                    if not triggerPrompt(prompt, op) then return false end
                    attempt.triggered = true
                end
            end
        end

        local gotAny = false
        local spawnRadius = math.max(tonumber(C.State.ChestSpawnRadius) or 10.0, 2.0)
        local captureRadius = math.max(tonumber(C.State.ChestCaptureRadius) or 22.0, spawnRadius + 12.0)
        local tConfirmEnd = os.clock() + math.max(CHEST_OPEN_CONFIRM_TIMEOUT_SECONDS, 0.5)
        while not attempt.opened and operationValid(op) and os.clock() <= tConfirmEnd do
            local cap = processNewSinceSnapshot(pos, captureRadius, preSet, CHEST_CAPTURE_MAX_PER_POLL, op)
            if cap > 0 then attempt.opened = true gotAny = true end
            if not operationValid(op) then return false end
            local rayCap = processRaycastNewLoot(chest, preSet, CHEST_CAPTURE_MAX_PER_POLL, op)
            if rayCap > 0 then attempt.opened = true gotAny = true end
            if not operationValid(op) then return false end
            if cap > 0 or rayCap > 0 then
                gotAny = true
                attempt.opened = true
            elseif chestOpened(chest) or not findChestPromptPreferred(chest) then
                attempt.opened = true
            elseif not waitOperation(op, CHEST_CONFIRM_POLL_INTERVAL) then
                return false
            end
        end
        if not operationValid(op) or not attempt.opened then return false end

        local tOpen = os.clock()
        local tMinEnd = tOpen + math.max(CHEST_COLLECT_WINDOW_SECONDS, 0.05)
        local tMaxEnd = tOpen + math.max(CHEST_MAX_COLLECT_WINDOW_SECONDS, CHEST_COLLECT_WINDOW_SECONDS)
        local lastNewAt = tOpen
        while operationValid(op) and os.clock() <= tMaxEnd do
            local cap = processNewSinceSnapshot(pos, captureRadius, preSet, CHEST_CAPTURE_MAX_PER_POLL, op)
            if not operationValid(op) then return false end
            local rayCap = processRaycastNewLoot(chest, preSet, CHEST_CAPTURE_MAX_PER_POLL, op)
            if not operationValid(op) then return false end
            if cap > 0 or rayCap > 0 then
                gotAny = true
                lastNewAt = os.clock()
            end
            local now = os.clock()
            if now >= tMinEnd and (now - lastNewAt) >= CHEST_QUIET_GRACE_SECONDS then break end
            local waitT = (now - tOpen <= CHEST_FAST_POLL_DURATION) and CHEST_FAST_POLL_INTERVAL or CHEST_COLLECT_POLL_INTERVAL
            if not waitOperation(op, waitT) then return false end
        end
        if not operationValid(op) then return false end
        if chest and chest.Parent then
            pcall(function() chest:SetAttribute(UID_OPEN_KEY, true) end)
        end
        return true, gotAny
    end

    local attemptedAt = setmetatable({}, { __mode = "k" })
    local function recentlyAttempted(chest, windowSec)
        local t = attemptedAt[chest]
        if not t then return false end
        return (os.clock() - t) <= windowSec
    end

    local Tracked = {}
    local TrackedSet = {}
    local trackLoop = nil
    local runner = nil
    local currentRunChest = nil
    local emptySince = 0

    local function clearTracked()
        table.clear(Tracked)
        for k, _ in pairs(TrackedSet) do TrackedSet[k] = nil end
    end

    local function pruneTracked()
        for i = #Tracked, 1, -1 do
            local rec = Tracked[i]
            local m = rec and rec.model or nil
            if (not m) or (not m.Parent) or chestOpened(m) then
                if m then TrackedSet[m] = nil end
                table.remove(Tracked, i)
            end
        end
    end

    local function trackOnce()
        local items = itemsFolder()
        if not items then return end

        local chests = collectChestsSnapshot()
        if #chests > 0 then
            applyStrongholdExclusion(chests)
        end

        for i = 1, #chests do
            local m = chests[i]
            if m and m.Parent and (not chestOpened(m)) and (not TrackedSet[m]) then
                local pos = modelWorldPos(m)
                if pos then
                    TrackedSet[m] = true
                    Tracked[#Tracked + 1] = { model = m, pos = pos }
                end
            end
        end

        for i = 1, #Tracked do
            local rec = Tracked[i]
            local m = rec and rec.model or nil
            if m and m.Parent then
                local p = modelWorldPos(m)
                if p then rec.pos = p end
            end
        end

        pruneTracked()

        local root = hrp()
        if root then
            local rpos = root.Position
            table.sort(Tracked, function(a, b)
                local ap = a and a.pos
                local bp = b and b.pos
                if not ap then return false end
                if not bp then return true end
                return (ap - rpos).Magnitude < (bp - rpos).Magnitude
            end)
        end
    end

    local function startTracking()
        if trackOn then return end
        trackOn = true
        clearTracked()
        trackOnce()
        if trackLoop then return end
        trackLoop = task.spawn(function()
            while alive and trackOn do
                pcall(trackOnce)
                task.wait(0.60)
            end
            trackLoop = nil
        end)
    end

    local function stopTracking()
        runEpoch += 1
        trackOn = false
        runOn = false
        clearTracked()
    end

    local function nextChestFromTracked()
        local root = hrp()
        if not root then return nil end
        pruneTracked()
        if #Tracked == 0 then return nil end

        local best, bestD = nil, math.huge
        local skipWindow = math.max(CHEST_RETRY_WAIT_SECONDS, 1.0)
        local rpos = root.Position

        for i = 1, #Tracked do
            local rec = Tracked[i]
            local m = rec and rec.model or nil
            if m and m.Parent and (not chestOpened(m)) then
                if not recentlyAttempted(m, skipWindow) then
                    local p = rec.pos or modelWorldPos(m)
                    if p then
                        local d = (p - rpos).Magnitude
                        if d < bestD then
                            bestD = d
                            best = m
                        end
                    end
                end
            end
        end

        return best
    end

    local function removeTrackedChest(chest)
        if not chest then return end
        TrackedSet[chest] = nil
        for i = #Tracked, 1, -1 do
            local rec = Tracked[i]
            if rec and rec.model == chest then
                table.remove(Tracked, i)
                return
            end
        end
    end

    local skipGui = nil
    local skipBtn = nil

    local function ensureSkipGui()
        if skipGui and skipGui.Parent then return end
        local pg = lp:FindFirstChild("PlayerGui")
        if not pg then return end

        local sg = Instance.new("ScreenGui")
        sg.Name = "__SkipChestGui"
        sg.ResetOnSpawn = false
        sg.IgnoreGuiInset = true
        sg.Parent = pg

        local btn = Instance.new("TextButton")
        btn.Name = "SkipChestButton"
        btn.Parent = sg
        btn.Size = UDim2.new(0, 160, 0, 44)
        btn.Position = UDim2.new(1, -180, 1, -110)
        btn.AnchorPoint = Vector2.new(0, 0)
        btn.Text = "Skip Chest"
        btn.TextScaled = true
        btn.BackgroundColor3 = Color3.fromRGB(25, 25, 25)
        btn.BorderSizePixel = 1
        btn.TextColor3 = Color3.fromRGB(255, 255, 255)
        btn.AutoButtonColor = true
        btn.Visible = false

        skipGui = sg
        skipBtn = btn
    end

    local function setSkipGuiVisible(on)
        ensureSkipGui()
        if skipBtn and skipBtn.Parent then
            skipBtn.Visible = on and true or false
        end
    end

    local chestRunToggleObj = nil
    local _settingChestRunToggle = false

    local function setChestRunToggleUI(v)
        if not chestRunToggleObj then return false end
        _settingChestRunToggle = true
        local ok = pcall(function()
            if chestRunToggleObj.SetValue then
                chestRunToggleObj:SetValue(v)
            elseif chestRunToggleObj.Set then
                chestRunToggleObj:Set(v)
            elseif chestRunToggleObj.SetState then
                chestRunToggleObj:SetState(v)
            elseif chestRunToggleObj.Update then
                chestRunToggleObj:Update(v)
            end
        end)
        _settingChestRunToggle = false
        return ok
    end

    local SKIP_CHEST_RADIUS = 20.0
    local function skipActiveOrClosestChest()
        if not (alive and runOn and trackOn) then return false end

        local active = currentRunChest or (pendingAttempt and pendingAttempt.chest)
        if active or pendingAttempt then
            runEpoch += 1
            pendingAttempt = nil
            if active then
                if active.Parent then
                    pcall(function() active:SetAttribute(UID_OPEN_KEY, true) end)
                end
                attemptedAt[active] = os.clock()
                removeTrackedChest(active)
            end
            currentRunChest = nil
            if #Tracked == 0 then
                if AUTO_STOP_IF_EMPTY_SECONDS and AUTO_STOP_IF_EMPTY_SECONDS > 0 then
                    runOn = false
                    C.State.Toggles.ChestRun = false
                    setSkipGuiVisible(false)
                    setChestRunToggleUI(false)
                end
            end
            return true
        end

        local root = hrp()
        if not root then return false end

        local items = itemsFolder()
        if not (items and items.Parent) then return false end

        local best, bestD = nil, SKIP_CHEST_RADIUS
        local rpos = root.Position

        for _, m in ipairs(items:GetChildren()) do
            if m and m.Parent and m:IsA("Model") and isChestName(m.Name) then
                if not (EXCLUDE_NAMES[m.Name] or isSnowChestName(m.Name) or isHalloweenChestName(m.Name)) then
                    if not chestOpened(m) then
                        local p = modelWorldPos(m)
                        if p then
                            local d = (p - rpos).Magnitude
                            if d <= bestD then
                                bestD = d
                                best = m
                            end
                        end
                    end
                end
            end
        end

        if not (best and best.Parent) then return false end

        pcall(function() best:SetAttribute(UID_OPEN_KEY, true) end)
        attemptedAt[best] = os.clock()
        removeTrackedChest(best)
        runEpoch += 1
        pendingAttempt = nil
        currentRunChest = nil
        return true
    end

    local function wireSkipButton()
        ensureSkipGui()
        if not (skipBtn and skipBtn.Parent) then return end
        skipBtn.MouseButton1Click:Connect(function()
            pcall(skipActiveOrClosestChest)
        end)
    end
    wireSkipButton()

    local function startRun()
        if runOn or not trackOn then return end
        runOn = true
        runEpoch += 1
        C.State.Toggles.ChestRun = true
        setSkipGuiVisible(true)
        emptySince = 0
        if runner then return end

        -- Claim the worker before task.spawn can yield or complete synchronously.
        runner = true
        task.spawn(function()
            while alive and trackOn and runOn do
                local op = newOperation()
                if not op then
                    emptySince = 0
                    task.wait(0.10)
                    continue
                end
                if #CapturedList > 0 then ensureHoverOn() end

                if not pendingAttempt and #Tracked == 0 then
                    if AUTO_STOP_IF_EMPTY_SECONDS and AUTO_STOP_IF_EMPTY_SECONDS > 0 then
                        if emptySince == 0 then emptySince = os.clock() end
                        if (os.clock() - emptySince) >= AUTO_STOP_IF_EMPTY_SECONDS then
                            runOn = false
                            C.State.Toggles.ChestRun = false
                            setSkipGuiVisible(false)
                            setChestRunToggleUI(false)
                            break
                        end
                    end
                    waitOperation(op, 0.30)
                    continue
                end
                emptySince = 0

                if not pendingAttempt then
                    local chest = nextChestFromTracked()
                    if not chest then waitOperation(op, 0.25) continue end
                    pendingAttempt = { chest = chest, pos = modelWorldPos(chest) }
                    attemptedAt[chest] = os.clock()
                end
                local attempt = pendingAttempt
                local chest = attempt.chest
                currentRunChest = chest
                local okTp
                if chest and chest.Parent then
                    okTp = teleportNearChest(chest)
                elseif attempt.pos then
                    okTp = teleportToCF(CFrame.new(attempt.pos + Vector3.new(0, STAND_UP, 0)))
                    -- A streamed-out unopened chest must be resolved again before
                    -- prompting. An opened chest can finish collecting by position.
                    if not attempt.opened then
                        local deadline = os.clock() + 3
                        while operationValid(op) and os.clock() < deadline do
                            for _, m in ipairs(collectChestsSnapshot()) do
                                local p = modelWorldPos(m)
                                if p and (p - attempt.pos).Magnitude < 4 then
                                    attempt.chest = m
                                    chest = m
                                    break
                                end
                            end
                            if chest and chest.Parent then break end
                            if not waitOperation(op, 0.15) then break end
                        end
                    end
                end
                if not operationValid(op) then continue end
                if not okTp then waitOperation(op, 0.20) continue end

                local settle = tonumber(C.State.ChestWaitAfterTeleportBeforeOpen) or CHEST_WAIT_AFTER_TELEPORT_BEFORE_OPEN
                if not waitOperation(op, settle) then continue end
                local completed = openChestOnce(attempt, op)
                if not operationValid(op) then continue end

                if completed then
                    removeTrackedChest(attempt.chest)
                    if pendingAttempt == attempt then pendingAttempt = nil end
                    currentRunChest = nil
                    waitOperation(op, tonumber(C.State.ChestDelayAfterCollectionBeforeNext) or CHEST_DELAY_AFTER_COLLECTION_BEFORE_NEXT)
                else
                    -- Only interrupted work retains the original snapshot.
                    -- Ordinary failures remain eligible for the normal retry queue.
                    if pendingAttempt == attempt then pendingAttempt = nil end
                    waitOperation(op, tonumber(C.State.ChestRetryWaitSeconds) or CHEST_RETRY_WAIT_SECONDS)
                end
            end
            runner = nil
            currentRunChest = nil
        end)
    end

    local function stopRun()
        runEpoch += 1
        runOn = false
        C.State.Toggles.ChestRun = false
        setSkipGuiVisible(false)
        currentRunChest = nil
        emptySince = 0
    end

    ChestRunTab:Section({ Title = "Chest Run" })

    ChestRunTab:Toggle({
        Title = "Track Chests",
        Value = C.State.Toggles.ChestTrack,
        Callback = function(on)
            C.State.Toggles.ChestTrack = on
            if on then
                startTracking()
            else
                stopRun()
                stopTracking()
            end
        end
    })

    chestRunToggleObj = ChestRunTab:Toggle({
        Title = "Chest Run",
        Value = C.State.Toggles.ChestRun,
        Callback = function(on)
            if _settingChestRunToggle then
                C.State.Toggles.ChestRun = on
                return
            end
            C.State.Toggles.ChestRun = on
            if on then
                startRun()
            else
                stopRun()
            end
        end
    })

    ChestRunTab:Button({
        Title = "Drop Captured Loot",
        Callback = function()
            releaseAllCaptured()
        end
    })

    bind(lp.CharacterAdded:Connect(function(ch)
        while alive and lp.Character == ch and not invalidCharacters[ch] and not hrp() do
            task.wait(0.10)
        end
        if not alive or lp.Character ~= ch or not hrp() then return end
        refreshOverlapFilter()
        if #CapturedList > 0 and hrp() then
            ensureHoverOn()
        else
            ensureHoverOff()
        end
        if runOn then
            setSkipGuiVisible(true)
        else
            setSkipGuiVisible(false)
        end
    end))

    local api = {}
    function api.Destroy()
        alive = false
        characterEpoch += 1
        disconnectCharacter()
        pendingAttempt = nil
        stopRun()
        stopTracking()
        releaseAllCaptured()
        for i = 1, #conns do
            local c = conns[i]
            if c and c.Disconnect then pcall(function() c:Disconnect() end) end
        end
        conns = {}
        ensureHoverOff()
        if skipGui and skipGui.Parent then pcall(function() skipGui:Destroy() end) end
        skipGui = nil
        skipBtn = nil
        currentRunChest = nil
        emptySince = 0
    end
    _G.__ChestRunModule = api

    if C.State.Toggles.ChestTrack then
        startTracking()
        if C.State.Toggles.ChestRun then
            startRun()
        else
            setSkipGuiVisible(false)
        end
    else
        setSkipGuiVisible(false)
    end
end
