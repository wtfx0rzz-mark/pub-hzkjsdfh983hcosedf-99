-- auto.lua

return function(C, R, UI)
    local function run()
        local Players  = (C and C.Services and C.Services.Players)  or game:GetService("Players")
        local RS       = (C and C.Services and C.Services.RS)       or game:GetService("ReplicatedStorage")
        local WS       = (C and C.Services and C.Services.WS)       or game:GetService("Workspace")
        local PPS      = game:GetService("ProximityPromptService")
        local Run      = (C and C.Services and C.Services.Run)      or game:GetService("RunService")
        local Lighting = (C and C.Services and C.Services.Lighting) or game:GetService("Lighting")
        local VIM      = game:GetService("VirtualInputManager")

        local lp = Players.LocalPlayer
        local Tabs = (UI and UI.Tabs) or {}
        local tab  = Tabs.Auto
        if not tab then return end

        local function movementToken()
            local state = C and C.State
            return { character = lp.Character, epoch = state and state.EvasiveMovementEpoch or 0 }
        end

        local function movementAllowed(token)
            local state = C and C.State
            return not (state and state.EvasiveMovementActive)
                and (not token or (token.character == lp.Character
                    and token.epoch == (state and state.EvasiveMovementEpoch or 0)))
        end

        local function hrp()
            local ch = lp.Character or lp.CharacterAdded:Wait()
            return ch and ch:FindFirstChild("HumanoidRootPart")
        end
        local function hum()
            local ch = lp.Character
            return ch and ch:FindFirstChildOfClass("Humanoid")
        end
        local function mainPart(m)
            if not m then return nil end
            if m:IsA("BasePart") then return m end
            if m:IsA("Model") then
                if m.PrimaryPart then return m.PrimaryPart end
                return m:FindFirstChildWhichIsA("BasePart")
            end
            return nil
        end
        local function getRemote(name)
            local f = RS:FindFirstChild("RemoteEvents")
            return f and f:FindFirstChild(name) or nil
        end

        local DUMMY_MODEL = Instance.new("Model")
        DUMMY_MODEL.Name = "__cg_dummy__"

        local function zeroAssembly(root)
            if not root then return end
            root.AssemblyLinearVelocity  = Vector3.new()
            root.AssemblyAngularVelocity = Vector3.new()
        end

        local STICK_DURATION    = 0.35
        local STICK_EXTRA_FR    = 2
        local STICK_CLEAR_VEL   = true
        local TELEPORT_UP_NUDGE = 0.05
        local SAFE_DROP_UP      = 4.0

        local STREAM_TIMEOUT = 6.0
        local function requestStreamAt(pos, timeout, movement)
            if movement and not movementAllowed(movement) then return false end
            local p = typeof(pos) == "CFrame" and pos.Position or pos
            local ok = pcall(function()
                WS:RequestStreamAroundAsync(p, timeout or STREAM_TIMEOUT)
            end)
            return ok
        end
        local function prefetchRing(cf, r, movement)
            local base = typeof(cf) == "CFrame" and cf.Position or cf
            r = r or 80
            local o = {
                Vector3.new( 0,0, 0),
                Vector3.new( r,0, 0), Vector3.new(-r,0, 0),
                Vector3.new( 0,0, r), Vector3.new( 0,0,-r),
                Vector3.new( r,0, r), Vector3.new( r,0,-r),
                Vector3.new(-r,0, r), Vector3.new(-r,0,-r),
            }
            for i = 1, #o do
                if movement and not movementAllowed(movement) then return end
                requestStreamAt(base + o[i], nil, movement)
            end
        end
        local function waitGameplayResumed(timeout, movement)
            local t0 = os.clock()
            while lp and lp.GameplayPaused do
                if movement and not movementAllowed(movement) then return end
                if os.clock() - t0 > (timeout or STREAM_TIMEOUT) then break end
                Run.Heartbeat:Wait()
            end
        end

        local function snapshotCollide()
            local ch = lp.Character
            if not ch then return {} end
            local t = {}
            for _, d in ipairs(ch:GetDescendants()) do
                if d:IsA("BasePart") then t[d] = d.CanCollide end
            end
            return t
        end
        local function setCollideAll(on, snapshot)
            local ch = lp.Character
            if not ch then return end
            if on and snapshot then
                for part, can in pairs(snapshot) do
                    if part and part.Parent then part.CanCollide = can end
                end
            else
                for _, d in ipairs(ch:GetDescendants()) do
                    if d:IsA("BasePart") then d.CanCollide = false end
                end
            end
        end
        local function isNoclipNow()
            local ch = lp.Character
            if not ch then return false end
            local total, off = 0, 0
            for _, d in ipairs(ch:GetDescendants()) do
                if d:IsA("BasePart") then
                    total += 1
                    if d.CanCollide == false then off += 1 end
                end
            end
            return (total > 0) and ((off / total) >= 0.9) or false
        end

        local rollbackCF = nil
        local rollbackThread = nil
        local ROLLBACK_IDLE_S = 30
        local MIN_MOVE_DIST = 2.0

        local function startRollbackWatch(afterCF, movement)
            movement = movement or movementToken()
            if not movementAllowed(movement) then return end
            if rollbackThread then task.cancel(rollbackThread) end
            rollbackCF = afterCF
            local startRoot = hrp()
            if not movementAllowed(movement) then return end
            local startPos = startRoot and startRoot.Position or nil
            local startTime = os.clock()
            rollbackThread = task.spawn(function()
                local moved = false
                while os.clock() - startTime < ROLLBACK_IDLE_S do
                    if not movementAllowed(movement) then return end
                    local h = hum()
                    local r = hrp()
                    if not movementAllowed(movement) then return end
                    if r and startPos and (r.Position - startPos).Magnitude >= MIN_MOVE_DIST then
                        moved = true; break
                    end
                    if h and h.MoveDirection.Magnitude > 0.05 then moved = true; break end
                    if not lp or lp.GameplayPaused then moved = true; break end
                    Run.Heartbeat:Wait()
                end
                if not movementAllowed(movement) then return end
                if (not moved) and rollbackCF then
                    local root = hrp()
                    if not root or not movementAllowed(movement) then return end
                    local cf = rollbackCF
                    -- Stream before disabling collision so cancellation never
                    -- strands a yielded rollback with collision disabled.
                    prefetchRing(cf, nil, movement)
                    requestStreamAt(cf, nil, movement)
                    waitGameplayResumed(1.0, movement)
                    if not movementAllowed(movement) then return end
                    local snap = snapshotCollide()
                    setCollideAll(false)
                    pcall(function()
                        local ch = lp.Character
                        if ch and ch.PrimaryPart then ch.PrimaryPart.CFrame = cf end
                    end)
                    pcall(function() root.CFrame = cf end)
                    zeroAssembly(root)
                    setCollideAll(true, snap)
                    waitGameplayResumed(1.0, movement)
                end
            end)
        end

        local function teleportSticky(cf, dropMode, movement)
            movement = movement or movementToken()
            if not movementAllowed(movement) then return false end
            local root = hrp()
            if not root or not movementAllowed(movement) then return false end
            local ch = lp.Character
            local targetCF = cf + Vector3.new(0, TELEPORT_UP_NUDGE, 0)

            prefetchRing(targetCF, nil, movement)
            requestStreamAt(targetCF, nil, movement)
            waitGameplayResumed(1.0, movement)
            if not movementAllowed(movement) then return false end

            local hadNoclip = isNoclipNow()
            local snap
            if not hadNoclip then
                snap = snapshotCollide()
                setCollideAll(false)
            end
            local function restoreCollision()
                if not hadNoclip then setCollideAll(true, snap) end
            end
            local function applyTarget()
                if not movementAllowed(movement) then return false end
                if ch then pcall(function() ch:PivotTo(targetCF) end) end
                pcall(function() root.CFrame = targetCF end)
                if STICK_CLEAR_VEL then zeroAssembly(root) end
                return true
            end
            if not applyTarget() then restoreCollision() return false end

            if dropMode then
                restoreCollision()
                waitGameplayResumed(1.0, movement)
                if not movementAllowed(movement) then return false end
                startRollbackWatch(targetCF, movement)
                return true
            end

            local t0 = os.clock()
            while (os.clock() - t0) < STICK_DURATION do
                if not applyTarget() then restoreCollision() return false end
                Run.Heartbeat:Wait()
            end
            for _ = 1, STICK_EXTRA_FR do
                if not applyTarget() then restoreCollision() return false end
                Run.Heartbeat:Wait()
            end
            restoreCollision()
            if not movementAllowed(movement) then return false end
            if STICK_CLEAR_VEL then zeroAssembly(root) end
            waitGameplayResumed(1.0, movement)
            if not movementAllowed(movement) then return false end
            startRollbackWatch(targetCF, movement)
            return true
        end

        local function waitUntilGroundedOrMoving(timeout, movement)
            local h = hum()
            local t0 = os.clock()
            local groundedFrames = 0
            while os.clock() - t0 < (timeout or 3) do
                if movement and not movementAllowed(movement) then return false end
                if h then
                    local grounded = (h.FloorMaterial ~= Enum.Material.Air)
                    if grounded then groundedFrames += 1 else groundedFrames = 0 end
                    if groundedFrames >= 5 then
                        local t1 = os.clock()
                        while os.clock() - t1 < 0.35 do
                            if movement and not movementAllowed(movement) then return false end
                            if h.MoveDirection.Magnitude > 0.05 then return true end
                            Run.Heartbeat:Wait()
                        end
                        return true
                    end
                end
                Run.Heartbeat:Wait()
            end
            return false
        end

        local function teleportWithDive(targetCF)
            local movement = movementToken()
            if not targetCF or not movementAllowed(movement) then return end
            local upCF = targetCF + Vector3.new(0, SAFE_DROP_UP, 0)
            prefetchRing(upCF, nil, movement)
            requestStreamAt(upCF, nil, movement)
            waitGameplayResumed(1.0, movement)
            if not movementAllowed(movement) then return end
            if not teleportSticky(upCF, true, movement) then return end
            waitUntilGroundedOrMoving(3, movement)
            if not movementAllowed(movement) then return end
            waitGameplayResumed(1.0, movement)
        end

        local function fireCenterPart(fire)
            return fire:FindFirstChild("Center") or fire:FindFirstChild("InnerTouchZone") or mainPart(fire) or fire.PrimaryPart
        end
        local function resolveCampfireModel()
            local map = WS:FindFirstChild("Map")
            local cg  = map and map:FindFirstChild("Campground")
            local mf  = cg and cg:FindFirstChild("MainFire")
            if mf then return mf end
            for _, d in ipairs(WS:GetDescendants()) do
                if d:IsA("Model") then
                    local n = (d.Name or ""):lower()
                    if n == "mainfire" or n == "campfire" or n == "camp fire" then return d end
                end
            end
            return nil
        end

        local CAMPFIRE_GROUND_PAD_Y        = 4.25
        local CAMPFIRE_MIN_ABOVE_CENTER_Y  = 1.00
        local CAMPFIRE_RAY_START_ABOVE_Y   = 250
        local CAMPFIRE_RAY_DEPTH_Y         = 1600

        local function groundBelowCampfire(pos, extraExcludes)
            local params = RaycastParams.new()
            params.FilterType = Enum.RaycastFilterType.Exclude
            params.IgnoreWater = true

            local ex = { lp.Character }
            local map = WS:FindFirstChild("Map")
            if map then
                local fol = map:FindFirstChild("Foliage")
                if fol then table.insert(ex, fol) end
            end
            local items = WS:FindFirstChild("Items"); if items then table.insert(ex, items) end
            local chars = WS:FindFirstChild("Characters"); if chars then table.insert(ex, chars) end
            if typeof(extraExcludes) == "table" then
                for i = 1, #extraExcludes do
                    local inst = extraExcludes[i]
                    if inst then table.insert(ex, inst) end
                end
            end
            params.FilterDescendantsInstances = ex

            local start = Vector3.new(pos.X, pos.Y + CAMPFIRE_RAY_START_ABOVE_Y, pos.Z)
            local hit = WS:Raycast(start, Vector3.new(0, -CAMPFIRE_RAY_DEPTH_Y, 0), params)
            if hit then return hit.Position end
            start = Vector3.new(pos.X, pos.Y + (CAMPFIRE_RAY_START_ABOVE_Y * 2), pos.Z)
            hit = WS:Raycast(start, Vector3.new(0, -CAMPFIRE_RAY_DEPTH_Y, 0), params)
            return (hit and hit.Position) or pos
        end

        local function campfireTeleportCF()
            local fire = resolveCampfireModel()
            if not fire then return nil end
            local center = fireCenterPart(fire)
            if not center then return fire:GetPivot() end

            local look = center.CFrame.LookVector
            local zone = fire:FindFirstChild("InnerTouchZone")

            local offset = 6
            if zone and zone:IsA("BasePart") then
                offset = math.max(zone.Size.X, zone.Size.Z) * 0.5 + 4
            end

            local desiredXZ = center.Position + look * offset
            local g = groundBelowCampfire(desiredXZ, { fire })
            local minY = math.max(g.Y + CAMPFIRE_GROUND_PAD_Y, center.Position.Y + CAMPFIRE_MIN_ABOVE_CENTER_Y)
            local finalPos = Vector3.new(desiredXZ.X, minY, desiredXZ.Z)
            return CFrame.new(finalPos, center.Position)
        end

        local playerGui = lp:FindFirstChildOfClass("PlayerGui") or lp:WaitForChild("PlayerGui")
        local edgeGui = playerGui:FindFirstChild("EdgeButtons")
        if not edgeGui then
            edgeGui = Instance.new("ScreenGui")
            edgeGui.Name = "EdgeButtons"
            edgeGui.ResetOnSpawn = false
            pcall(function() edgeGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling end)
            edgeGui.Parent = playerGui
        end
        local stack = edgeGui:FindFirstChild("EdgeStack")
        if not stack then
            stack = Instance.new("Frame")
            stack.Name = "EdgeStack"
            stack.AnchorPoint = Vector2.new(1, 0)
            stack.Position = UDim2.new(1, -6, 0, 6)
            stack.Size = UDim2.new(0, 130, 1, -12)
            stack.BackgroundTransparency = 1
            stack.BorderSizePixel = 0
            stack.Parent = edgeGui
            local list = Instance.new("UIListLayout")
            list.Name = "VList"
            list.FillDirection = Enum.FillDirection.Vertical
            list.SortOrder = Enum.SortOrder.LayoutOrder
            list.Padding = UDim.new(0, 6)
            list.HorizontalAlignment = Enum.HorizontalAlignment.Right
            list.Parent = stack
        end

        local function makeEdgeBtn(name, label, order)
            local b = stack:FindFirstChild(name)
            if not b then
                b = Instance.new("TextButton")
                b.Name = name
                b.Size = UDim2.new(1, 0, 0, 30)
                b.Text = label
                b.TextSize = 12
                b.Font = Enum.Font.GothamBold
                b.BackgroundColor3 = Color3.fromRGB(30, 30, 35)
                b.TextColor3 = Color3.new(1, 1, 1)
                b.BorderSizePixel = 0
                b.Visible = false
                b.LayoutOrder = order or 1
                b.Parent = stack
                local corner = Instance.new("UICorner")
                corner.CornerRadius = UDim.new(0, 8)
                corner.Parent = b
            else
                b.Text = label
                b.LayoutOrder = order or b.LayoutOrder
                b.Visible = false
            end
            return b
        end

        local campBtn      = makeEdgeBtn("CampEdge",       "Campfire", 1)
        local lostBtn      = makeEdgeBtn("LostEdge",       "Lost Child", 2)
        local nextChestBtn = makeEdgeBtn("NextChestEdge",  "Nearest Unopened Chest", 3)

        do
            local allow = { CampEdge = true, LostEdge = true, NextChestEdge = true }
            for _, child in ipairs(stack:GetChildren()) do
                if child:IsA("TextButton") and not allow[child.Name] then
                    pcall(function() child:Destroy() end)
                end
            end
            local old = stack:FindFirstChild("SkipNightEdge")
            if old then pcall(function() old:Destroy() end) end
        end

        local showCampEdge = true
        campBtn.Visible = showCampEdge
        lostBtn.Visible = false
        nextChestBtn.Visible = false

        campBtn.MouseButton1Click:Connect(function()
            local cf = campfireTeleportCF()
            if cf then teleportWithDive(cf) end
        end)

        tab:Toggle({
            Title = "Edge Button: Campfire",
            Value = true,
            Callback = function(state)
                showCampEdge = state
                if campBtn then campBtn.Visible = state end
            end
        })

        local chestFinderOn = false
        local enableChestFinder, disableChestFinder

        tab:Toggle({
            Title = "Find Unopened Chests",
            Value = false,
            Callback = function(state)
                if state then
                    if enableChestFinder then enableChestFinder() end
                else
                    if disableChestFinder then disableChestFinder() end
                end
            end
        })

        do
            local UID_OPEN_KEY = tostring(lp.UserId) .. "Opened"

            local function itemsFolder2() return WS:FindFirstChild("Items") end
            local function mainPart2(m)
                if not m then return nil end
                if m:IsA("BasePart") then return m end
                if m:IsA("Model") then
                    if m.PrimaryPart then return m.PrimaryPart end
                    return m:FindFirstChildWhichIsA("BasePart")
                end
                return nil
            end
            local function groundBelow3(pos)
                local params = RaycastParams.new()
                params.FilterType = Enum.RaycastFilterType.Exclude
                local ex = { lp.Character }
                local items = WS:FindFirstChild("Items")
                if items then table.insert(ex, items) end
                params.FilterDescendantsInstances = ex
                local start = pos + Vector3.new(0, 5, 0)
                local hit = WS:Raycast(start, Vector3.new(0, -1000, 0), params)
                if hit then return hit.Position end
                hit = WS:Raycast(pos + Vector3.new(0, 200, 0), Vector3.new(0, -1000, 0), params)
                return (hit and hit.Position) or pos
            end

            local chests = {}
            local diamondModel = nil
            local DIAMOND_PAIR_DIST = 9.8
            local DIAMOND_PAIR_TOL  = 2.0
            local EXCLUDE_NAMES = {
                ["Stronghold Diamond Chest"] = true,
                ["Mossy Chest"] = true,
            }

            local function isChestName2(n)
                if type(n) ~= "string" then return false end
                return n:match("Chest%d*$") ~= nil or n:match("Chest$") ~= nil
            end
            local function isSnowChestName(n)
                if type(n) ~= "string" then return false end
                return (n == "Snow Chest") or (n:match("^Snow Chest%d+$") ~= nil)
            end
            local function isHalloweenChestName(n)
                if type(n) ~= "string" then return false end
                return (n == "Halloween Chest") or (n:match("^Halloween Chest%d+$") ~= nil)
            end
            local function chestOpened2(m)
                if not m then return false end
                return m:GetAttribute(UID_OPEN_KEY) == true
            end
            local function chestPos(m)
                local mp = mainPart2(m)
                if mp then return mp.Position end
                local ok, cf = pcall(function() return m:GetPivot() end)
                return ok and cf.Position or nil
            end

            local function markChest(m)
                if not (m and m:IsA("Model")) then return end
                if not isChestName2(m.Name) then return end
                local pos = chestPos(m)
                if not pos then return end
                local excluded = EXCLUDE_NAMES[m.Name]
                    or isSnowChestName(m.Name)
                    or isHalloweenChestName(m.Name)
                    or false
                local rec = chests[m]
                if not rec then
                    chests[m] = { pos = pos, opened = chestOpened2(m), excluded = excluded }
                    m:GetAttributeChangedSignal(UID_OPEN_KEY):Connect(function()
                        local r = chests[m]
                        if r then r.opened = chestOpened2(m) end
                    end)
                    m:GetPropertyChangedSignal("PrimaryPart"):Connect(function()
                        local r = chests[m]
                        if r then r.pos = chestPos(m) or r.pos end
                    end)
                    m.AncestryChanged:Connect(function(_, parent)
                        if not parent then chests[m] = nil end
                    end)
                else
                    rec.pos      = pos
                    rec.opened   = chestOpened2(m)
                    rec.excluded = excluded
                end
                if m.Name == "Stronghold Diamond Chest" then
                    diamondModel = m
                end
            end

            local function initialScan()
                chests       = {}
                diamondModel = nil
                local items = itemsFolder2()
                if not items then return end
                for _, m in ipairs(items:GetChildren()) do
                    markChest(m)
                end
            end

            local function applyDiamondNeighborExclusion()
                if not diamondModel then return end
                local dpos = chestPos(diamondModel)
                if not dpos then return end
                for m, r in pairs(chests) do
                    if m ~= diamondModel and not r.excluded then
                        local dist = (r.pos - dpos).Magnitude
                        if math.abs(dist - DIAMOND_PAIR_DIST) <= DIAMOND_PAIR_TOL then
                            r.excluded = true
                        end
                    end
                end
            end

            local function excludeNearestToDiamond()
                if not diamondModel then return end
                local dpos = chestPos(diamondModel)
                if not dpos then return end
                local bestM, bestD = nil, math.huge
                for m, r in pairs(chests) do
                    if m ~= diamondModel and m and m.Parent then
                        local dist = (r.pos - dpos).Magnitude
                        if dist < bestD then bestD, bestM = dist, m end
                    end
                end
                if bestM then
                    local rec = chests[bestM]
                    if rec then rec.excluded = true end
                end
            end

            local function updateChestRecord(m)
                local r = chests[m]
                if not r then return end
                r.pos    = chestPos(m) or r.pos
                r.opened = chestOpened2(m)
                if m and m.Parent then
                    r.excluded = EXCLUDE_NAMES[m.Name]
                        or isSnowChestName(m.Name)
                        or isHalloweenChestName(m.Name)
                        or r.excluded
                        or false
                end
            end

            local function unopenedList()
                local list = {}
                for m, r in pairs(chests) do
                    if m and m.Parent and not r.opened and not r.excluded then
                        list[#list+1] = { m = m, pos = r.pos }
                    end
                end
                table.sort(list, function(a, b)
                    local rp = hrp()
                    if not rp then return false end
                    local da = (a.pos - rp.Position).Magnitude
                    local db = (b.pos - rp.Position).Magnitude
                    return da < db
                end)
                return list
            end

            local function hingeBackCenter(m)
                local pts = {}
                for _, d in ipairs(m:GetDescendants()) do
                    if d.Name == "Hinge" then
                        if d:IsA("BasePart") then
                            table.insert(pts, d.Position)
                        elseif d:IsA("Model") then
                            local mp = mainPart2(d)
                            if mp then table.insert(pts, mp.Position) end
                        end
                    end
                end
                if #pts == 0 then return nil end
                local sum = Vector3.new(0, 0, 0)
                for _, p in ipairs(pts) do sum += p end
                return sum / #pts
            end

            local FRONT_DIST = 4.0

            local function teleportNearChest(m)
                if not m then return false end
                local rec = chests[m]
                if rec and rec.excluded then return false end
                if EXCLUDE_NAMES[m.Name] or isSnowChestName(m.Name) or isHalloweenChestName(m.Name) then
                    if rec then rec.excluded = true end
                    return false
                end
                local mp = mainPart2(m)
                if not mp then
                    if rec then rec.excluded = true end
                    return false
                end
                local chestCenter = mp.Position
                local hingePos    = hingeBackCenter(m)
                local dir
                if hingePos then
                    dir = (chestCenter - hingePos)
                    if dir.Magnitude < 1e-3 then dir = -mp.CFrame.LookVector end
                    dir = dir.Unit
                else
                    local root = hrp()
                    if root then
                        local vec = root.Position - chestCenter
                        if vec.Magnitude > 0.001 then dir = (-vec).Unit else dir = (-mp.CFrame.LookVector).Unit end
                    else
                        dir = (-mp.CFrame.LookVector).Unit
                    end
                end
                local desired = chestCenter + dir * FRONT_DIST
                local ground  = groundBelow3(desired)
                local standPos = Vector3.new(desired.X, ground.Y + 2.5, desired.Z)
                teleportSticky(CFrame.new(standPos, chestCenter), true)
                return true
            end

            local cfHB, childAdd, childRem

            nextChestBtn.MouseButton1Click:Connect(function()
                if not hrp() then return end
                local tried = 0
                while true do
                    local list = unopenedList()
                    local count = #list
                    if count == 0 or tried >= count then
                        nextChestBtn.Text    = "Nearest Unopened Chest"
                        nextChestBtn.Visible = false
                        return
                    end
                    local target = list[1]
                    local ok = teleportNearChest(target.m)
                    if ok then
                        task.delay(0.5, function()
                            local l2 = unopenedList()
                            nextChestBtn.Visible = chestFinderOn and (#l2 > 0)
                            if #l2 > 0 then
                                nextChestBtn.Text = ("Nearest Unopened Chest (%d)"):format(#l2)
                            else
                                nextChestBtn.Text = "Nearest Unopened Chest"
                            end
                        end)
                        return
                    else
                        local rec2 = chests[target.m]
                        if rec2 then rec2.excluded = true end
                        tried += 1
                    end
                end
            end)

            local function refreshButton()
                local list = unopenedList()
                nextChestBtn.Visible = chestFinderOn and (#list > 0)
                if #list > 0 then
                    nextChestBtn.Text = ("Nearest Unopened Chest (%d)"):format(#list)
                else
                    nextChestBtn.Text = "Nearest Unopened Chest"
                end
            end

            enableChestFinder = function()
                if chestFinderOn then return end
                chestFinderOn = true
                nextChestBtn.Visible = false
                initialScan()
                applyDiamondNeighborExclusion()
                excludeNearestToDiamond()
                local items = itemsFolder2()
                if items then
                    childAdd = items.ChildAdded:Connect(function(c)
                        markChest(c)
                        applyDiamondNeighborExclusion()
                        excludeNearestToDiamond()
                    end)
                    childRem = items.ChildRemoved:Connect(function(c)
                        chests[c] = nil
                    end)
                end
                cfHB = Run.Heartbeat:Connect(function()
                    for m, _ in pairs(chests) do
                        if m and m.Parent then updateChestRecord(m) end
                    end
                    refreshButton()
                end)
                refreshButton()
            end

            disableChestFinder = function()
                chestFinderOn = false
                if cfHB then cfHB:Disconnect(); cfHB = nil end
                if childAdd then childAdd:Disconnect(); childAdd = nil end
                if childRem then childRem:Disconnect(); childRem = nil end
                nextChestBtn.Visible = false
            end
        end

        local MAX_TO_SAVE, savedCount = 4, 0
        local autoLostEnabled = false
        local lostEligible = setmetatable({}, { __mode = "k" })
        local visitedLost  = setmetatable({}, { __mode = "k" })
        local lostModelConns = setmetatable({}, { __mode = "k" })
        local lostDescAddConn = nil
        local lostBtnConn = nil

        local function isLostChildModel(m)
            return m and m:IsA("Model") and m.Name:match("^Lost Child")
        end
        local function refreshLostBtn()
            if not autoLostEnabled then
                lostBtn.Visible = false
                return
            end
            local anyEligible = next(lostEligible) ~= nil
            lostBtn.Visible = (savedCount < MAX_TO_SAVE) and anyEligible
        end
        local function onLostAttrChange(m)
            if not autoLostEnabled then return end
            local v = m:GetAttribute("Lost") == true
            local was = lostEligible[m] == true
            if v then
                lostEligible[m] = true
                visitedLost[m] = nil
            else
                if was and savedCount < MAX_TO_SAVE then savedCount += 1 end
                lostEligible[m] = nil
                visitedLost[m] = nil
            end
            refreshLostBtn()
        end
        local function untrackLostModel(m)
            local t = lostModelConns[m]
            if t then
                for i = 1, #t do
                    local c = t[i]
                    if c and c.Disconnect then pcall(function() c:Disconnect() end) end
                end
            end
            lostModelConns[m] = nil
            lostEligible[m] = nil
            visitedLost[m] = nil
        end
        local function trackLostModel(m)
            if not autoLostEnabled then return end
            if not isLostChildModel(m) then return end
            if lostModelConns[m] then
                onLostAttrChange(m)
                return
            end
            onLostAttrChange(m)
            local conns = {}
            conns[#conns+1] = m:GetAttributeChangedSignal("Lost"):Connect(function()
                if autoLostEnabled then onLostAttrChange(m) end
            end)
            conns[#conns+1] = m.AncestryChanged:Connect(function(_, parent)
                if not parent then
                    untrackLostModel(m)
                    refreshLostBtn()
                end
            end)
            lostModelConns[m] = conns
        end
        local function findUnvisitedLost()
            local root = hrp()
            if not root then return nil end
            local best, bestD = nil, math.huge
            for m, _ in pairs(lostEligible) do
                if not visitedLost[m] then
                    local mp = mainPart(m)
                    if mp then
                        local dist = (mp.Position - root.Position).Magnitude
                        if dist < bestD then bestD, best = dist, m end
                    end
                end
            end
            return best
        end
        local function findNearestEligibleLost()
            local root = hrp()
            if not root then return nil end
            local best, bestD = nil, math.huge
            for m, _ in pairs(lostEligible) do
                local mp = mainPart(m)
                if mp then
                    local dist = (mp.Position - root.Position).Magnitude
                    if dist < bestD then bestD, best = dist, m end
                end
            end
            return best
        end
        local function teleportToNearestLost()
            if not autoLostEnabled then return end
            if savedCount >= MAX_TO_SAVE then return end
            local target = findUnvisitedLost()
            if not target then target = findNearestEligibleLost() end
            if not target then return end
            local mp = mainPart(target)
            if mp then
                visitedLost[target] = mp.Position
                teleportWithDive(CFrame.new(mp.Position + Vector3.new(0, 3, 0), mp.Position))
            end
        end
        local function enableLostChild()
            if autoLostEnabled then return end
            autoLostEnabled = true
            savedCount = 0
            table.clear(lostEligible)
            table.clear(visitedLost)
            for m, _ in pairs(lostModelConns) do untrackLostModel(m) end
            for _, d in ipairs(WS:GetDescendants()) do trackLostModel(d) end
            if lostDescAddConn then lostDescAddConn:Disconnect() lostDescAddConn = nil end
            lostDescAddConn = WS.DescendantAdded:Connect(function(d) trackLostModel(d) end)
            if lostBtnConn then lostBtnConn:Disconnect() lostBtnConn = nil end
            lostBtnConn = lostBtn.MouseButton1Click:Connect(function() teleportToNearestLost() end)
            refreshLostBtn()
        end
        local function disableLostChild()
            if not autoLostEnabled then
                lostBtn.Visible = false
                return
            end
            autoLostEnabled = false
            if lostDescAddConn then lostDescAddConn:Disconnect() lostDescAddConn = nil end
            if lostBtnConn then lostBtnConn:Disconnect() lostBtnConn = nil end
            for m, _ in pairs(lostModelConns) do untrackLostModel(m) end
            table.clear(lostEligible)
            table.clear(visitedLost)
            lostBtn.Visible = false
        end

        tab:Toggle({
            Title = "Teleport to Missing Kids",
            Value = true,
            Callback = function(state)
                if state then enableLostChild() else disableLostChild() end
            end
        })
        task.defer(enableLostChild)

        local INSTANT_HOLD, TRIGGER_COOLDOWN = 0.2, 0.2
        local EXCLUDE_NAME_SUBSTR = { "door", "closet", "gate", "hatch" }
        local EXCLUDE_ANCESTOR_SUBSTR = { "closetdoors", "closet", "door", "landmarks" }
        local UID_OPEN_KEY = tostring(lp.UserId) .. "Opened"

        local function strfindAny(s, list)
            s = string.lower(s or "")
            for _, w in ipairs(list) do
                if string.find(s, w, 1, true) then return true end
            end
            return false
        end
        local function trimUpper(s)
            s = tostring(s or "")
            s = s:gsub("^%s+", ""):gsub("%s+$", "")
            return string.upper(s)
        end
        local function shouldSkipPrompt(p)
            if not p or not p.Parent then return true end
            if strfindAny(p.Name, EXCLUDE_NAME_SUBSTR) then return true end
            local ot = trimUpper(p.ObjectText)
            local at = trimUpper(p.ActionText)
            if ot == "TELEPORT" or at == "TELEPORT" then return true end
            pcall(function()
                if strfindAny(p.ObjectText, EXCLUDE_NAME_SUBSTR) then error(true) end
                if strfindAny(p.ActionText, EXCLUDE_NAME_SUBSTR) then error(true) end
            end)
            local a = p.Parent
            while a and a ~= workspace do
                if strfindAny(a.Name, EXCLUDE_ANCESTOR_SUBSTR) then return true end
                a = a.Parent
            end
            return false
        end

        local promptDurations = setmetatable({}, { __mode = "k" })
        local shownConn, trigConn, hiddenConn

        local function restorePrompt(prompt)
            local orig = promptDurations[prompt]
            if orig ~= nil and prompt and prompt.Parent then
                pcall(function() prompt.HoldDuration = orig end)
            end
            promptDurations[prompt] = nil
        end
        local function tagChestFromPrompt(prompt)
            if not prompt then return end
            local node = prompt
            for _ = 1, 8 do
                if not node then break end
                if node:IsA("Model") then
                    local n = node.Name
                    if type(n) == "string" and (n:match("Chest%d*$") or n:match("Chest$")) then
                        pcall(function() node:SetAttribute(UID_OPEN_KEY, true) end)
                        break
                    end
                end
                node = node.Parent
            end
        end
        local function onPromptShown(prompt)
            if not prompt or not prompt:IsA("ProximityPrompt") then return end
            if shouldSkipPrompt(prompt) then return end
            if promptDurations[prompt] == nil then promptDurations[prompt] = prompt.HoldDuration end
            if prompt and prompt.Parent and not shouldSkipPrompt(prompt) then
                pcall(function() prompt.HoldDuration = INSTANT_HOLD end)
            end
        end

        local function enableInstantInteract()
            if shownConn then return end
            shownConn = PPS.PromptShown:Connect(onPromptShown)
            trigConn = PPS.PromptTriggered:Connect(function(prompt, player)
                if player ~= lp or shouldSkipPrompt(prompt) then return end
                tagChestFromPrompt(prompt)
                if TRIGGER_COOLDOWN and TRIGGER_COOLDOWN > 0 then
                    pcall(function() prompt.Enabled = false end)
                    task.delay(TRIGGER_COOLDOWN, function()
                        if prompt and prompt.Parent then pcall(function() prompt.Enabled = true end) end
                    end)
                end
                restorePrompt(prompt)
            end)
            hiddenConn = PPS.PromptHidden:Connect(function(prompt)
                if shouldSkipPrompt(prompt) then return end
                restorePrompt(prompt)
            end)
        end
        local function disableInstantInteract()
            if shownConn then shownConn:Disconnect() shownConn = nil end
            if trigConn then trigConn:Disconnect() trigConn = nil end
            if hiddenConn then hiddenConn:Disconnect() hiddenConn = nil end
            for p, _ in pairs(promptDurations) do restorePrompt(p) end
        end

        enableInstantInteract()
        tab:Toggle({
            Title = "Instant Interact",
            Value = true,
            Callback = function(state)
                if state then enableInstantInteract() else disableInstantInteract() end
            end
        })

        local zeroReloadRunning = false
        local zeroReloadInvConn = nil
        local zeroReloadLpConn  = nil
        local zeroReloadAttrConns = setmetatable({}, { __mode = "k" })
        local zeroReloadNvConns   = setmetatable({}, { __mode = "k" })

        local function zrDisconnect(conn)
            if conn then pcall(function() conn:Disconnect() end) end
        end
        local function zrClearItem(item)
            zrDisconnect(zeroReloadAttrConns[item])
            zeroReloadAttrConns[item] = nil
            zrDisconnect(zeroReloadNvConns[item])
            zeroReloadNvConns[item] = nil
        end
        local function zrForceZero(item)
            if not (zeroReloadRunning and item and item.Parent) then return end
            local ok, attr = pcall(function() return item:GetAttribute("ReloadTime") end)
            if ok and attr ~= nil then
                if attr ~= 0 then pcall(function() item:SetAttribute("ReloadTime", 0) end) end
                return
            end
            local nv = item:FindFirstChild("ReloadTime")
            if nv and nv:IsA("NumberValue") and nv.Value ~= 0 then nv.Value = 0 end
        end
        local function zrSetupItem(item)
            if not (zeroReloadRunning and item and item:IsA("Instance")) then return end
            zrClearItem(item)
            local ok, attr = pcall(function() return item:GetAttribute("ReloadTime") end)
            local hasAttr = ok and attr ~= nil
            local nv = item:FindFirstChild("ReloadTime")
            local hasNv = nv and nv:IsA("NumberValue") or false
            if not hasAttr and not hasNv then return end
            zrForceZero(item)
            if hasAttr then
                local ok2, sig = pcall(function() return item:GetAttributeChangedSignal("ReloadTime") end)
                if ok2 and sig then
                    zeroReloadAttrConns[item] = sig:Connect(function()
                        if zeroReloadRunning then zrForceZero(item) end
                    end)
                end
            end
            if hasNv then
                zeroReloadNvConns[item] = nv.Changed:Connect(function()
                    if zeroReloadRunning and nv.Value ~= 0 then nv.Value = 0 end
                end)
            end
        end
        local function zrHookInventory(inv)
            if not inv then return end
            for _, child in ipairs(inv:GetChildren()) do zrSetupItem(child) end
            zrDisconnect(zeroReloadInvConn)
            zeroReloadInvConn = inv.ChildAdded:Connect(function(child)
                if zeroReloadRunning then zrSetupItem(child) end
            end)
        end
        local function startZeroReload()
            if zeroReloadRunning then return end
            zeroReloadRunning = true
            local inv = lp:FindFirstChild("Inventory") or lp:WaitForChild("Inventory", 10)
            if inv then zrHookInventory(inv) end
            zrDisconnect(zeroReloadLpConn)
            zeroReloadLpConn = lp.ChildAdded:Connect(function(child)
                if not zeroReloadRunning then return end
                if child.Name == "Inventory" then
                    zrHookInventory(child)
                else
                    zrSetupItem(child)
                end
            end)
        end
        local function stopZeroReload()
            if not zeroReloadRunning then return end
            zeroReloadRunning = false
            zrDisconnect(zeroReloadInvConn); zeroReloadInvConn = nil
            zrDisconnect(zeroReloadLpConn);  zeroReloadLpConn  = nil
            for item, _ in pairs(zeroReloadAttrConns) do zrClearItem(item) end
        end

        tab:Toggle({
            Title = "Zero ReloadTime",
            Value = true,
            Callback = function(state)
                if state then startZeroReload() else stopZeroReload() end
            end
        })
        task.defer(startZeroReload)

        local FLASHLIGHT_PREF = { "Strong Flashlight", "Old Flashlight" }
        local MONSTER_NAMES = { "Deer", "Ram", "Owl" }
        local STUN_RADIUS = 24
        local OFF_PULSE_EVERY = 1.5
        local autoStunOn, autoStunThread = false, nil
        local lastFlashState, lastFlashName = nil, nil

        local function resolveFlashlightName()
            local inv = lp and lp:FindFirstChild("Inventory")
            if not inv then return nil end
            for _, n in ipairs(FLASHLIGHT_PREF) do
                if inv:FindFirstChild(n) then return n end
            end
            return nil
        end
        local function equipFlashlight(name)
            local inv = lp and lp:FindFirstChild("Inventory")
            local equip = getRemote("EquipItemHandle")
            local eqf = getRemote("EquippedFlashlight")
            if not (inv and name) then return false end
            local item = inv:FindFirstChild(name)
            if not item then return false end
            if equip and equip:IsA("RemoteEvent") then pcall(function() equip:FireServer("FireAllClients", item) end) end
            if eqf and eqf:IsA("RemoteEvent") then pcall(function() eqf:FireServer() end) end
            return true
        end
        local function setFlashlight(state, name)
            local ev = getRemote("FlashlightToggle")
            if not ev or not name then return end
            if state and lastFlashName ~= name then equipFlashlight(name) end
            if lastFlashState == state and lastFlashName == name then return end
            pcall(function() ev:FireServer(state, name) end)
            lastFlashState, lastFlashName = state, name
        end
        local function forceFlashlightOffAll()
            local ev = getRemote("FlashlightToggle")
            if not ev then return end
            pcall(function() ev:FireServer(false, "Strong Flashlight") end)
            pcall(function() ev:FireServer(false, "Old Flashlight") end)
            lastFlashState, lastFlashName = nil, nil
        end
        local function nearestMonsterWithin(radius)
            local chars = WS:FindFirstChild("Characters")
            local root  = hrp()
            if not (chars and root) then return nil end
            local best, bestD = nil, radius
            for _, m in ipairs(chars:GetChildren()) do
                if m:IsA("Model") then
                    local n = m.Name
                    for _, want in ipairs(MONSTER_NAMES) do
                        if n == want then
                            local mp = mainPart(m)
                            if mp then
                                local d = (mp.Position - root.Position).Magnitude
                                if d <= bestD then bestD, best = d, m end
                            end
                            break
                        end
                    end
                end
            end
            return best
        end
        local function torchHit(targetModel)
            local torch = getRemote("MonsterHitByTorch")
            if not torch then return end
            local ok = pcall(function()
                if torch:IsA("RemoteFunction") then
                    return torch:InvokeServer(targetModel or DUMMY_MODEL)
                else
                    return torch:FireServer(targetModel or DUMMY_MODEL)
                end
            end)
            return ok
        end
        local function enableAutoStun()
            if autoStunOn then return end
            autoStunOn = true
            autoStunThread = task.spawn(function()
                forceFlashlightOffAll()
                local fname = resolveFlashlightName()
                local lastPulse = os.clock()
                while autoStunOn do
                    if not fname then fname = resolveFlashlightName() end
                    local target = nearestMonsterWithin(STUN_RADIUS)
                    if fname and target then
                        setFlashlight(true, fname)
                        for _ = 1, 2 do torchHit(target) end
                        if os.clock() - lastPulse >= OFF_PULSE_EVERY then
                            setFlashlight(false, fname)
                            Run.Heartbeat:Wait()
                            setFlashlight(true, fname)
                            lastPulse = os.clock()
                        end
                    else
                        if fname then setFlashlight(false, fname) end
                        lastPulse = os.clock()
                        task.wait(0.15)
                    end
                    Run.Heartbeat:Wait()
                end
                forceFlashlightOffAll()
            end)
        end
        local function disableAutoStun()
            autoStunOn = false
        end
        tab:Toggle({
            Title = "Auto Stun Monster",
            Value = true,
            Callback = function(state)
                if state then enableAutoStun() else disableAutoStun() end
            end
        })
        task.defer(enableAutoStun)

        local noShadowsOn, lightConn = false, nil
        local origGlobalShadows = nil
        local lightOrig = setmetatable({}, { __mode = "k" })
        local function applyLight(l)
            if l:IsA("PointLight") or l:IsA("SpotLight") or l:IsA("SurfaceLight") then
                if lightOrig[l] == nil then lightOrig[l] = l.Shadows end
                pcall(function() l.Shadows = false end)
            end
        end
        local function enableNoShadows()
            if noShadowsOn then return end
            noShadowsOn = true
            origGlobalShadows = Lighting.GlobalShadows
            pcall(function() Lighting.GlobalShadows = false end)
            for _, d in ipairs(Lighting:GetDescendants()) do applyLight(d) end
            lightConn = Lighting.DescendantAdded:Connect(applyLight)
        end
        local function disableNoShadows()
            noShadowsOn = false
            if lightConn then lightConn:Disconnect() lightConn = nil end
            if origGlobalShadows ~= nil then pcall(function() Lighting.GlobalShadows = origGlobalShadows end) end
            for l, orig in pairs(lightOrig) do
                if l and l.Parent then pcall(function() l.Shadows = orig end) end
            end
        end
        tab:Toggle({ Title = "Disable Shadows", Value = false, Callback = function(state) if state then enableNoShadows() else disableNoShadows() end end })
        local cam = WS.CurrentCamera
        WS:GetPropertyChangedSignal("CurrentCamera"):Connect(function() cam = WS.CurrentCamera end)

        local removeFogOn = false
        local fogConn = nil
        local fogOrig = nil
        local atmoOrig = setmetatable({}, { __mode = "k" })

        local function captureFogOriginal()
            if fogOrig then return end
            fogOrig = {
                FogStart = Lighting.FogStart,
                FogEnd   = Lighting.FogEnd,
                FogColor = Lighting.FogColor,
            }
        end
        local function touchAtmosphere(inst)
            if not inst or not inst:IsA("Atmosphere") then return end
            if not atmoOrig[inst] then
                atmoOrig[inst] = {
                    Density = inst.Density,
                    Haze    = inst.Haze,
                    Glare   = inst.Glare,
                }
            end
            inst.Density = 0
            inst.Haze = 0
            inst.Glare = 0
        end
        local function applyNoFog()
            Lighting.FogStart = 1e6
            Lighting.FogEnd = 1e6 + 1
            for _, d in ipairs(Lighting:GetDescendants()) do touchAtmosphere(d) end
        end
        local function enableRemoveFog()
            if removeFogOn then return end
            removeFogOn = true
            captureFogOriginal()
            applyNoFog()
            if fogConn then fogConn:Disconnect() end
            fogConn = Run.Heartbeat:Connect(function()
                if not removeFogOn then return end
                applyNoFog()
            end)
        end
        local function disableRemoveFog()
            removeFogOn = false
            if fogConn then fogConn:Disconnect() fogConn = nil end
            if fogOrig then
                pcall(function()
                    Lighting.FogStart = fogOrig.FogStart
                    Lighting.FogEnd   = fogOrig.FogEnd
                    Lighting.FogColor = fogOrig.FogColor
                end)
            end
            for inst, orig in pairs(atmoOrig) do
                if inst and inst.Parent then
                    pcall(function()
                        inst.Density = orig.Density
                        inst.Haze    = orig.Haze
                        inst.Glare   = orig.Glare
                    end)
                end
            end
        end
        tab:Toggle({
            Title = "Remove Fog",
            Value = true,
            Callback = function(state)
                if state then enableRemoveFog() else disableRemoveFog() end
            end
        })
        task.defer(enableRemoveFog)

        local function isBigTreeName(n)
            if not n then return false end
            if n == "TreeBig1" or n == "TreeBig2" or n == "TreeBig3" then return true end
            return (type(n) == "string") and (n:match("^WebbedTreeBig%d*$") ~= nil)
        end
        local hideBigTreesOn, hideConn, hideAcc = false, nil, 0
        local function deleteBigTreesOnce()
            local count = 0
            for _, d in ipairs(WS:GetDescendants()) do
                if d:IsA("Model") and isBigTreeName(d.Name) then
                    pcall(function() d:Destroy() end)
                    count += 1
                end
            end
            return count
        end
        local function enableHideBigTrees()
            if hideBigTreesOn then return end
            hideBigTreesOn = true
            deleteBigTreesOnce()
            if hideConn then hideConn:Disconnect() end
            hideAcc = 0
            hideConn = Run.Heartbeat:Connect(function(dt)
                hideAcc += dt
                if hideAcc >= 60 then
                    hideAcc = 0
                    deleteBigTreesOnce()
                end
            end)
        end
        local function disableHideBigTrees()
            hideBigTreesOn = false
            if hideConn then hideConn:Disconnect() hideConn = nil end
        end
        tab:Toggle({ Title = "Hide Big Trees (Local)", Value = false, Callback = function(state) if state then enableHideBigTrees() else disableHideBigTrees() end end })

        local COIN_STATE = {
            Radius = 75,
            ScanInterval = 0.15,
            FireCooldown = 0.35,
            MaxPerScan = 8,
        }
        local lastCoinFireAt = setmetatable({}, { __mode = "k" })

        local function coinNow() return os.clock() end
        local function coinItemsFolder()
            return WS:FindFirstChild("Items") or WS
        end
        local function coinTopModelUnderItems(part, items)
            local cur = part
            local lastModel = nil
            while cur and cur ~= WS and cur ~= items do
                if cur:IsA("Model") then lastModel = cur end
                cur = cur.Parent
            end
            return lastModel
        end
        local function coinResolveTopModelFromPart(part)
            if not (part and part.Parent) then return nil end
            local items = coinItemsFolder()
            local m = coinTopModelUnderItems(part, items)
            if m and m.Parent and (not items or m:IsDescendantOf(items)) then return m end
            local anc = part:FindFirstAncestorOfClass("Model")
            if anc and anc.Parent and (not items or anc:IsDescendantOf(items)) then return anc end
            if part:IsA("Model") then return part end
            return nil
        end
        local function getCollectCointsRemote()
            local re = RS:FindFirstChild("RemoteEvents")
            if not re then return nil end
            return re:FindFirstChild("RequestCollectCoints")
        end
        local collectCointsRemote = getCollectCointsRemote()

        local function invokeCollect(remote, a1)
            if not (remote and remote.Parent) then return false end
            if not (a1 and a1.Parent) then return false end
            local ok = pcall(function() remote:InvokeServer(a1) end)
            return ok
        end
        local function shouldFireCoin(inst)
            local lt = lastCoinFireAt[inst]
            if lt and (coinNow() - lt) < COIN_STATE.FireCooldown then return false end
            lastCoinFireAt[inst] = coinNow()
            return true
        end
        local function isCoinModel(m)
            return m and m.Parent and m:IsA("Model") and m.Name == "Coin Stack"
        end

        local function coinScanOnce()
            local root = hrp()
            if not root then return end
            if not collectCointsRemote or not collectCointsRemote.Parent then
                collectCointsRemote = getCollectCointsRemote()
            end
            if not (collectCointsRemote and collectCointsRemote.Parent) then return end
            local center = root.Position
            local params = OverlapParams.new()
            params.FilterType = Enum.RaycastFilterType.Exclude
            params.FilterDescendantsInstances = { lp.Character }
            local parts = WS:GetPartBoundsInRadius(center, COIN_STATE.Radius, params) or {}
            local uniq = {}
            local fired = 0
            for _, p in ipairs(parts) do
                if fired >= COIN_STATE.MaxPerScan then break end
                if p:IsA("BasePart") then
                    local m = coinResolveTopModelFromPart(p)
                    if m and isCoinModel(m) and not uniq[m] then
                        uniq[m] = true
                        if shouldFireCoin(m) then
                            if invokeCollect(collectCointsRemote, m) then fired += 1 end
                        end
                    end
                end
            end
        end

        local coinOn = true
        local coinConn, coinAcc = nil, 0

        local function enableCoin()
            if coinConn then return end
            coinOn = true
            coinAcc = 0
            coinConn = Run.Heartbeat:Connect(function(dt)
                coinAcc += dt
                if coinAcc < COIN_STATE.ScanInterval then return end
                coinAcc = 0
                pcall(coinScanOnce)
            end)
        end
        local function disableCoin()
            coinOn = false
            if coinConn then coinConn:Disconnect(); coinConn = nil end
        end
        tab:Toggle({
            Title = "Auto Collect Coins",
            Value = true,
            Callback = function(state) if state then enableCoin() else disableCoin() end end
        })
        if coinOn then enableCoin() end

        local noPauseOn, prevPauseMode
        local function enableNoStreamingPause()
            if noPauseOn then return end
            noPauseOn = true
            pcall(function()
                prevPauseMode = WS.StreamingPauseMode
                WS.StreamingPauseMode = Enum.StreamingPauseMode.Disabled
            end)
        end
        enableNoStreamingPause()

        local function itemsFolder() return WS:FindFirstChild("Items") end
        local function collectSaplingsSnapshot()
            local items = itemsFolder(); if not items then return {} end
            local list = {}
            for _, m in ipairs(items:GetChildren()) do
                if m:IsA("Model") and m.Name == "Sapling" then
                    local mp = mainPart(m)
                    if mp then list[#list+1] = m end
                end
            end
            return list
        end
        local function groundBelow2(pos)
            local params = RaycastParams.new()
            params.FilterType = Enum.RaycastFilterType.Exclude
            local ex = { lp.Character }
            local map = WS:FindFirstChild("Map")
            if map then
                local fol = map:FindFirstChild("Foliage")
                if fol then table.insert(ex, fol) end
            end
            local items = WS:FindFirstChild("Items"); if items then table.insert(ex, items) end
            local chars = WS:FindFirstChild("Characters"); if chars then table.insert(ex, chars) end
            params.FilterDescendantsInstances = ex
            local start = pos + Vector3.new(0, 5, 0)
            local hit = WS:Raycast(start, Vector3.new(0, -1000, 0), params)
            if hit then return hit.Position end
            hit = WS:Raycast(pos + Vector3.new(0, 200, 0), Vector3.new(0, -1000, 0), params)
            return (hit and hit.Position) or pos
        end
        local function groundAtFeetCF()
            local root = hrp(); if not root then return nil end
            local g = groundBelow2(root.Position)
            local look = root.CFrame.LookVector
            local pos = Vector3.new(g.X, g.Y + 0.6, g.Z)
            return CFrame.new(pos, pos + look)
        end
        local function dropModelAtFeet(m)
            local startDrag = getRemote("RequestStartDraggingItem")
            local stopDrag  = getRemote("StopDraggingItem")
            if startDrag then pcall(function() startDrag:FireServer(m) end); pcall(function() startDrag:FireServer(DUMMY_MODEL) end) end
            Run.Heartbeat:Wait()
            local cf = groundAtFeetCF()
            if cf then
                pcall(function()
                    if m:IsA("Model") then
                        m:PivotTo(cf)
                    else
                        local p = mainPart(m)
                        if p then p.CFrame = cf end
                    end
                end)
            end
            task.wait(0.05)
            if stopDrag then pcall(function() stopDrag:FireServer(m) end); pcall(function() stopDrag:FireServer(DUMMY_MODEL) end) end
        end
        local SAPLING_DROP_PER_SEC = 25
        local function actionDropSaplings()
            local snap = collectSaplingsSnapshot()
            if #snap == 0 then return end
            local interval = 1 / math.max(0.1, SAPLING_DROP_PER_SEC)
            for i = 1, #snap do
                local m = snap[i]
                if m and m.Parent then
                    dropModelAtFeet(m)
                    task.wait(interval)
                end
            end
        end
        local PLANT_START_DELAY       = 1.0
        local PLANT_Y_EPSILON         = 0.15
        local PLANT_INTERACTION_DELAY = 0
        local PLANT_CHAIN_DELAY       = nil
        local function yieldPlant(seconds)
            if seconds == nil then return end
            if seconds <= 0 then Run.Heartbeat:Wait() else task.wait(seconds) end
        end
        local function computePlantPosFromModel(m)
            local mp = mainPart(m); if not mp then return nil end
            local g  = groundBelow2(mp.Position)
            local baseY = mp.Position.Y - (mp.Size.Y * 0.5)
            local y = math.min(g.Y, baseY) - PLANT_Y_EPSILON
            return Vector3.new(mp.Position.X, y, mp.Position.Z)
        end
        local function plantModelAtExactPosition(m, pos)
            local plantRF = getRemote("RequestPlantItem")
            if not (plantRF and m and m.Parent and pos) then return end
            local startDrag = getRemote("RequestStartDraggingItem")
            local stopDrag  = getRemote("StopDraggingItem")
            if startDrag then
                pcall(function() startDrag:FireServer(m) end)
                pcall(function() startDrag:FireServer(DUMMY_MODEL) end)
            end
            if PLANT_INTERACTION_DELAY > 0 then task.wait(PLANT_INTERACTION_DELAY) else Run.Heartbeat:Wait() end
            local ok = pcall(function()
                if plantRF:IsA("RemoteFunction") then
                    return plantRF:InvokeServer(m, pos)
                else
                    plantRF:FireServer(m, pos); return true
                end
            end)
            if not ok then
                pcall(function()
                    if plantRF:IsA("RemoteFunction") then
                        return plantRF:InvokeServer(DUMMY_MODEL, pos)
                    else
                        plantRF:FireServer(DUMMY_MODEL, pos)
                    end
                end)
            end
            if PLANT_INTERACTION_DELAY > 0 then task.wait(PLANT_INTERACTION_DELAY) else Run.Heartbeat:Wait() end
            if stopDrag then
                pcall(function() stopDrag:FireServer(m) end)
                pcall(function() stopDrag:FireServer(DUMMY_MODEL) end)
            end
        end
        local function plantModelInPlace(m)
            local pos = computePlantPosFromModel(m); if not pos then return end
            plantModelAtExactPosition(m, pos)
        end
        local function actionPlantAllSaplings()
            task.wait(PLANT_START_DELAY)
            local snap = collectSaplingsSnapshot()
            for i = 1, #snap do
                local m = snap[i]
                if m and m.Parent then plantModelInPlace(m) end
                yieldPlant(PLANT_CHAIN_DELAY)
            end
        end

        tab:Section({ Title = "Saplings" })
        tab:Button({ Title = "Drop Saplings", Callback = function() actionDropSaplings() end })
        tab:Button({ Title = "Plant All Saplings", Callback = function() actionPlantAllSaplings() end })

        local CIRCLE_SAPLINGS_PER_RING = 20
        local CIRCLE_RADIUS            = 4.0
        local CIRCLE_HEIGHT_STEP       = 10.0

        local function actionCirclePlantSaplingsAtPosition()
            local items = itemsFolder and itemsFolder() or WS:FindFirstChild("Items")
            if not items then return end
            local saplings = {}
            for _, m in ipairs(items:GetChildren()) do
                if m:IsA("Model") and m.Name == "Sapling" then saplings[#saplings+1] = m end
            end
            if #saplings == 0 then return end
            local root = hrp()
            if not root then return end
            local origin = root.Position
            for i, m in ipairs(saplings) do
                if m and m.Parent then
                    local idx       = i - 1
                    local ringIndex = math.floor(idx / CIRCLE_SAPLINGS_PER_RING)
                    local angleIdx  = idx % CIRCLE_SAPLINGS_PER_RING
                    local theta     = (2 * math.pi / CIRCLE_SAPLINGS_PER_RING) * angleIdx
                    local y = origin.Y + ringIndex * CIRCLE_HEIGHT_STEP
                    local x = origin.X + math.cos(theta) * CIRCLE_RADIUS
                    local z = origin.Z + math.sin(theta) * CIRCLE_RADIUS
                    plantModelAtExactPosition(m, Vector3.new(x, y, z))
                end
            end
        end

        tab:Button({
            Title = "Auto Plant Saplings (Circles Here)",
            Callback = function() actionCirclePlantSaplingsAtPosition() end
        })

        local function enableLoadDefenseSafe()
            local f = nil
            if type(enableLoadDefense) == "function" then f = enableLoadDefense end
            if not f then
                local ok, g = pcall(function() return _G and _G.enableLoadDefense end)
                if ok and type(g) == "function" then f = g end
            end
            if f then pcall(f) end
        end
        local loadDefenseOnDefault = true
        if loadDefenseOnDefault then enableLoadDefenseSafe() end

        Players.LocalPlayer.CharacterAdded:Connect(function()
            local playerGui2 = lp:WaitForChild("PlayerGui")
            local edgeGui2 = playerGui2:FindFirstChild("EdgeButtons")
            if edgeGui2 and edgeGui2.Parent ~= playerGui2 then edgeGui2.Parent = playerGui2 end
            if campBtn then campBtn.Visible = showCampEdge end
            lostBtn.Visible = false
            if noShadowsOn and not lightConn then enableNoShadows() end
            if removeFogOn and not fogConn then enableRemoveFog() end
            if loadDefenseOnDefault then enableLoadDefenseSafe() end
            pcall(function() WS.StreamingPauseMode = Enum.StreamingPauseMode.Disabled end)
            if coinOn and not coinConn then enableCoin() end
            if chestFinderOn and enableChestFinder then enableChestFinder() end
            if zeroReloadRunning then
                local inv = lp:FindFirstChild("Inventory")
                if inv then zrHookInventory(inv) end
            end
            if autoLostEnabled then
                task.wait(0.15)
                for _, d in ipairs(WS:GetDescendants()) do trackLostModel(d) end
                refreshLostBtn()
            end
        end)
    end

    local ok, err = pcall(run)
    if not ok then warn("[Auto] module error: " .. tostring(err)) end
end
