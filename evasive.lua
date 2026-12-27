-- Enemy-triggered movement with a stationary, orbitable camera subject.
return function(C, R, UI)
    C = C or _G.C
    UI = UI or _G.UI
    local tab = assert(UI and UI.Tabs and UI.Tabs.Player, "Player tab not found")
    local Players = game:GetService("Players")
    local WS = game:GetService("Workspace")
    local RunService = game:GetService("RunService")
    local lp = C.LocalPlayer or Players.LocalPlayer
    C.State = C.State or {}
    C.State.Toggles = C.State.Toggles or {}
    local previous = C.State.__EvasiveTeleport
    if previous and previous.Destroy then previous.Destroy() end

    local Tuning = {
        TriggerRadius = 80, ReleaseRadius = 90, CircleRadius = 20,
        HopInterval = 0.06, ScanInterval = 0.10, ClearDelay = 0.50,
        MinimumHop = 6, SampleAttempts = 10, MaximumHeightChange = 6,
        CameraReturnTime = 0.25, RetryDelay = 0.50,
    }
    -- Combat's target filter excludes invulnerable monsters and includes some
    -- passive NPCs. Keep threat names separate from attackable target names.
    local monsterNames = { deer = true, ram = true, owl = true }
    local hostileFragments = {
        "cultist", "wolf", "bear", "scorpion", "alien", "hellephant",
        "arctic fox", "frog", "golem",
    }
    local random = Random.new()
    local api = {}
    local state = {
        enabled = false, destroyed = false, phase = "idle", conns = {},
        characterConns = {}, nextScan = 0, nextHop = 0, retryAt = 0,
    }
    local function ownMovement(on)
        if C.State.EvasiveMovementActive ~= on then
            C.State.EvasiveMovementEpoch = (C.State.EvasiveMovementEpoch or 0) + 1
            C.State.EvasiveMovementActive = on
        end
    end
    ownMovement(false)

    local function liveCharacter()
        local ch = lp.Character
        if not ch or not ch.Parent or ch == state.removedCharacter then return nil end
        local hum = ch:FindFirstChildOfClass("Humanoid")
        local root = ch:FindFirstChild("HumanoidRootPart")
        if not hum or hum.Health <= 0 or hum:GetState() == Enum.HumanoidStateType.Dead then return nil end
        if not root or not root.Parent or hum.Sit or hum.SeatPart then return nil end
        return ch, hum, root
    end

    local function modelRoot(model)
        return model:FindFirstChild("HumanoidRootPart") or model.PrimaryPart
            or model:FindFirstChildWhichIsA("BasePart", true)
    end

    local function isEnemy(model)
        if not model:IsA("Model") or model == lp.Character or Players:GetPlayerFromCharacter(model) then return false end
        local name = string.lower(model.Name)
        if name:find("trader", 1, true) or name:find("salesman", 1, true)
            or name:find("shopkeeper", 1, true) or name:find("lost child", 1, true)
            or name:find("lost kid", 1, true) or name:find("corpse", 1, true)
            or name == "horse" or name == "kiwi" or name == "bunny" or name == "rabbit" then return false end
        if model:GetAttribute("Tamed") == true or model:GetAttribute("Friendly") == true
            or model:GetAttribute("Dead") == true then return false end
        local hum = model:FindFirstChildOfClass("Humanoid")
        if hum and (hum.Health <= 0 or hum:GetState() == Enum.HumanoidStateType.Dead) then return false end
        local health = model:GetAttribute("Health")
        if type(health) == "number" and health <= 0 then return false end
        if monsterNames[name] or model:GetAttribute("Hostile") == true then return true end
        for _, fragment in ipairs(hostileFragments) do
            if name:find(fragment, 1, true) then return true end
        end
        return false
    end

    local function enemyWithin(position, radius)
        local folder = WS:FindFirstChild("Characters")
        if not folder then return false end
        for _, model in ipairs(folder:GetChildren()) do
            if isEnemy(model) then
                local root = modelRoot(model)
                if root and root.Parent and (root.Position - position).Magnitude <= radius then return true end
            end
        end
        return false
    end

    local function cameraReady(hum, ch)
        local cam = WS.CurrentCamera
        if not cam or cam.CameraType ~= Enum.CameraType.Custom then return nil end
        local subject = cam.CameraSubject
        if subject ~= hum and not (subject and subject:IsDescendantOf(ch)) then return nil end
        return cam
    end

    local function ownsCamera()
        local saved = state.camera
        return saved and state.proxy and state.proxy.Parent and saved.object == WS.CurrentCamera
            and saved.object.CameraType == Enum.CameraType.Custom
            and saved.object.CameraSubject == state.proxy
    end

    local function restoreCamera()
        local saved, proxy = state.camera, state.proxy
        if saved and proxy and saved.object.CameraSubject == proxy then
            local ch = lp.Character
            local hum = ch and ch:FindFirstChildOfClass("Humanoid")
            local subject = saved.subject
            if ch ~= saved.character or not subject or not subject.Parent then
                subject = hum or (ch and ch:FindFirstChild("HumanoidRootPart")) or saved.subject
            end
            -- Restore only our subject; never overwrite another camera owner's
            -- type, CFrame, zoom, or field of view.
            if subject then pcall(function() saved.object.CameraSubject = subject end) end
        end
        state.camera, state.proxy = nil, nil
        if proxy then proxy:Destroy() end
    end

    local function finishRelease()
        restoreCamera()
        state.phase = "idle"
        state.center, state.character = nil, nil
        ownMovement(false)
    end

    local function stop(immediate)
        if state.phase == "idle" then return end
        state.retryAt = os.clock() + Tuning.RetryDelay
        if immediate or not ownsCamera() or not liveCharacter() then
            finishRelease()
        elseif state.phase ~= "releasing" then
            state.phase = "releasing"
            state.releaseElapsed = 0
            state.releaseFrom = state.proxy.Position
        end
    end

    local function attachCamera(cam, ch, root)
        local offset = cam.Focus.Position - root.Position
        if offset.Magnitude > 8 then offset = Vector3.new(0, 1.5, 0) end
        state.focusOffset = offset
        local proxy = Instance.new("Part")
        proxy.Name = "__EvasiveCameraAnchor"
        proxy.Size = Vector3.new(0.2, 0.2, 0.2)
        proxy.Anchored = true
        proxy.Transparency = 1
        proxy.CanCollide, proxy.CanTouch, proxy.CanQuery = false, false, false
        proxy.CFrame = CFrame.new(state.center + offset)
        proxy.Parent = WS
        state.proxy = proxy
        state.camera = { object = cam, subject = cam.CameraSubject, character = ch }
        cam.CameraSubject = proxy
    end

    local function safeDestination(ch, hum, root, center)
        local characters = WS:FindFirstChild("Characters")
        local rayParams = RaycastParams.new()
        rayParams.FilterType = Enum.RaycastFilterType.Exclude
        local excluded = { ch }
        if state.proxy then excluded[#excluded+1] = state.proxy end
        if characters then excluded[#excluded+1] = characters end
        rayParams.FilterDescendantsInstances = excluded
        rayParams.IgnoreWater = false
        rayParams.RespectCanCollide = true
        local overlap = OverlapParams.new()
        overlap.FilterType = Enum.RaycastFilterType.Exclude
        overlap.FilterDescendantsInstances = state.proxy and { ch, state.proxy } or { ch }
        overlap.RespectCanCollide = true
        overlap.MaxParts = 32
        local standHeight = math.max(3, hum.HipHeight + root.Size.Y * 0.5)
        local bodyHeight = math.max(5, standHeight + root.Size.Y * 0.5 + 1.5)
        local width = math.max(3, root.Size.X + 1)
        local depth = math.max(3, root.Size.Z + 1)
        local footprint = {
            Vector3.zero, Vector3.new(width/2, 0, depth/2), Vector3.new(-width/2, 0, depth/2),
            Vector3.new(width/2, 0, -depth/2), Vector3.new(-width/2, 0, -depth/2),
        }
        for _ = 1, Tuning.SampleAttempts do
            local radius = Tuning.CircleRadius * math.sqrt(random:NextNumber())
            local angle = random:NextNumber() * math.pi * 2
            local x = center.X + math.cos(angle) * radius
            local z = center.Z + math.sin(angle) * radius
            local horizontal = Vector3.new(x - root.Position.X, 0, z - root.Position.Z)
            if horizontal.Magnitude < Tuning.MinimumHop then continue end
            local floor = WS:Raycast(Vector3.new(x, center.Y + 6, z), Vector3.new(0, -24, 0), rayParams)
            if not floor or floor.Normal.Y < 0.70 or floor.Material == Enum.Material.Water then continue end
            local position = floor.Position + Vector3.new(0, standHeight, 0)
            if math.abs(position.Y - center.Y) > Tuning.MaximumHeightChange then continue end
            if position.Y <= WS.FallenPartsDestroyHeight + 10 then continue end
            local bodyCenter = floor.Position + Vector3.new(0, bodyHeight/2 + 0.15, 0)
            local parts = WS:GetPartBoundsInBox(CFrame.new(bodyCenter), Vector3.new(width, bodyHeight - 0.1, depth), overlap)
            if #parts > 0 then continue end
            local clear = true
            for index, offset in ipairs(footprint) do
                local from = floor.Position + offset + Vector3.new(0, 0.2, 0)
                if WS:Raycast(from, Vector3.new(0, bodyHeight, 0), rayParams) then clear = false break end
                if index > 1 then
                    local support = WS:Raycast(floor.Position + offset + Vector3.new(0, 2, 0), Vector3.new(0, -4, 0), rayParams)
                    if not support or support.Normal.Y < 0.70 or support.Material == Enum.Material.Water
                        or math.abs(support.Position.Y - floor.Position.Y) > 1.25 then
                        clear = false
                        break
                    end
                end
            end
            if clear then return position end
        end
        return nil
    end

    local function teleport(ch, root, position)
        -- Preserve the character's facing and the model/root pivot offset.
        local rootTarget = CFrame.new(position) * root.CFrame.Rotation
        local modelOffset = root.CFrame:ToObjectSpace(ch:GetPivot())
        ch:PivotTo(rootTarget * modelOffset)
        root.AssemblyLinearVelocity = Vector3.zero
        root.AssemblyAngularVelocity = Vector3.zero
    end

    local function begin(ch, hum, root, now)
        local cam = cameraReady(hum, ch)
        if not cam then return end
        local center = root.Position
        local destination = safeDestination(ch, hum, root, center)
        if not destination then state.retryAt = now + Tuning.RetryDelay return end
        state.center, state.character = center, ch
        state.lastThreat, state.lastSafe = now, now
        state.phase = "active"
        attachCamera(cam, ch, root)
        ownMovement(true)
        teleport(ch, root, destination)
        state.nextHop = now + Tuning.HopInterval
    end

    local function step()
        if state.destroyed or not state.enabled then return end
        local ch, hum, root = liveCharacter()
        if not ch then stop(true) return end
        if state.phase == "releasing" then return end
        local now = os.clock()
        if state.phase == "idle" then
            if now < state.retryAt or now < state.nextScan then return end
            state.nextScan = now + Tuning.ScanInterval
            if enemyWithin(root.Position, Tuning.TriggerRadius) then begin(ch, hum, root, now) end
            return
        end
        if state.character ~= ch or not ownsCamera() then stop(true) return end
        local delta = root.Position - state.center
        if Vector3.new(delta.X, 0, delta.Z).Magnitude > Tuning.CircleRadius + 3
            or math.abs(delta.Y) > Tuning.MaximumHeightChange + 4 then
            -- Another system moved the character. Do not drag it back to the
            -- previous circle; allow that movement and reassess afterward.
            stop(false)
            return
        end
        if now >= state.nextScan then
            state.nextScan = now + Tuning.ScanInterval
            if enemyWithin(root.Position, Tuning.ReleaseRadius) then state.lastThreat = now end
        end
        if now - state.lastThreat >= Tuning.ClearDelay then stop(false) return end
        if now < state.nextHop then return end
        state.nextHop = now + Tuning.HopInterval
        local destination = safeDestination(ch, hum, root, state.center)
        if destination then
            teleport(ch, root, destination)
            state.lastSafe = now
        elseif now - state.lastSafe >= 1 then
            stop(false)
        end
    end

    local function render(dt)
        if state.phase ~= "releasing" then return end
        local ch, _, root = liveCharacter()
        if not ch or ch ~= state.character or not ownsCamera() then finishRelease() return end
        state.releaseElapsed += dt
        local alpha = math.clamp(state.releaseElapsed / Tuning.CameraReturnTime, 0, 1)
        alpha = alpha * alpha * (3 - 2 * alpha)
        local target = root.Position + state.focusOffset
        state.proxy.CFrame = CFrame.new(state.releaseFrom:Lerp(target, alpha))
        if state.releaseElapsed >= Tuning.CameraReturnTime then finishRelease() end
    end

    function api.SetEnabled(on)
        if state.destroyed then return end
        state.enabled = on == true
        C.State.Toggles.RandomizedTeleport = state.enabled
        if not state.enabled then stop(false) else state.nextScan = 0 end
    end

    function api.Destroy()
        if state.destroyed then return end
        state.destroyed = true
        state.enabled = false
        stop(true)
        for _, conn in ipairs(state.conns) do conn:Disconnect() end
        for _, conn in ipairs(state.characterConns) do conn:Disconnect() end
        table.clear(state.conns)
        table.clear(state.characterConns)
        if C.State.__EvasiveTeleport == api then C.State.__EvasiveTeleport = nil end
    end

    local function watchCharacter(ch)
        for _, conn in ipairs(state.characterConns) do conn:Disconnect() end
        table.clear(state.characterConns)
        local watchedHumanoid
        local function watchHumanoid(hum)
            if not hum:IsA("Humanoid") or hum == watchedHumanoid then return end
            watchedHumanoid = hum
            state.characterConns[#state.characterConns+1] = hum.Died:Connect(function()
                if ch == lp.Character and watchedHumanoid == hum then stop(true) end
            end)
        end
        if not ch then return end
        state.characterConns[#state.characterConns+1] = ch.ChildAdded:Connect(watchHumanoid)
        local hum = ch:FindFirstChildOfClass("Humanoid")
        if hum then watchHumanoid(hum) end
    end

    state.conns[#state.conns+1] = RunService.Heartbeat:Connect(function()
        local ok, err = pcall(step)
        if not ok then
            stop(true)
            state.retryAt = os.clock() + 1
            if not state.reportedError then warn("Randomized Teleport: " .. tostring(err)) state.reportedError = true end
        end
    end)
    state.conns[#state.conns+1] = RunService.RenderStepped:Connect(function(dt)
        local ok = pcall(render, dt)
        if not ok then stop(true) end
    end)
    state.conns[#state.conns+1] = lp.CharacterRemoving:Connect(function(ch)
        if ch == lp.Character or ch == state.character then state.removedCharacter = ch stop(true) end
    end)
    state.conns[#state.conns+1] = lp.CharacterAdded:Connect(function(ch)
        stop(true)
        state.removedCharacter = nil
        watchCharacter(ch)
    end)
    state.conns[#state.conns+1] = WS:GetPropertyChangedSignal("CurrentCamera"):Connect(function() stop(true) end)
    watchCharacter(lp.Character)
    C.State.__EvasiveTeleport = api
    if type(C.RegisterCleanup) == "function" then C.RegisterCleanup(api.Destroy) end
    local enabled = C.State.Toggles.RandomizedTeleport == true
    tab:Toggle({
        Title = "Randomized Teleport",
        Desc = "Evade nearby enemies inside a 20-stud circle with a steady camera.",
        Value = enabled,
        Callback = api.SetEnabled,
    })
    api.SetEnabled(enabled)
    return api
end
