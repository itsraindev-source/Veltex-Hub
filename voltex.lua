--================================================================--
--  VOLTEX // Madium aimbot for Rivals
--
--  Camera-only aim assist. No hooks of any kind — it just lerps the
--  camera toward the nearest enemy inside the FOV each frame, after
--  the game's own camera update runs.
--
--  Paste this whole file into Madium, or loadstring it from:
--  https://raw.githubusercontent.com/itsraindev-source/Veltex-Hub/main/voltex.lua
--================================================================--

local Players           = game:GetService("Players")
local RunService        = game:GetService("RunService")
local UserInputService  = game:GetService("UserInputService")
local Workspace         = game:GetService("Workspace")
local LocalPlayer       = Players.LocalPlayer

--==================== CONFIG ====================--
local CFG = {
    Enabled       = true,   -- master switch (also has on-screen button)
    FOV           = 120,    -- pixels around screen center to acquire targets
    StickyFOV     = 1.6,    -- multiplier: locked target kept until it leaves FOV*this
    MaxDistance   = 800,    -- studs
    TargetPart    = "Head", -- Head | HitboxHead | UpperTorso | HitboxBody | HumanoidRootPart | Random
    TeamCheck     = true,
    VisibleCheck  = false,  -- true = skip targets behind walls
    Smoothness    = 0.15,   -- lerp factor per frame (lower = smoother/slower)
    Prediction    = 0.05,   -- seconds of target velocity lead
    AimButton     = Enum.UserInputType.MouseButton2, -- hold to aim (right click / ADS)
    TouchAim      = true,   -- mobile: aim while 2+ fingers touch the screen
    Triggerbot    = true,   -- fire when crosshair ray hits an enemy
    TriggerDelay  = 0.08,   -- min seconds between trigger shots
}

--==================== TARGETING ====================--
local camera = Workspace.CurrentCamera

local function charOf(p) return p and p.Character end

local function isAlive(p)
    local c = charOf(p)
    local h = c and c:FindFirstChildOfClass("Humanoid")
    return h ~= nil and h.Health > 0
end

local function isTeammate(p)
    if p == LocalPlayer then return true end
    if CFG.TeamCheck and p.Team and LocalPlayer.Team
        and p.Team == LocalPlayer.Team then return true end
    return false
end

local function getPart(char)
    if not char then return nil end
    if CFG.TargetPart == "Random" then
        local names = { "Head", "HitboxHead", "UpperTorso", "HitboxBody" }
        for _ = 1, 3 do
            local p = char:FindFirstChild(names[math.random(#names)])
            if p then return p end
        end
        return char:FindFirstChild("HumanoidRootPart")
    end
    return char:FindFirstChild(CFG.TargetPart)
        or char:FindFirstChild("Head")
        or char:FindFirstChild("HumanoidRootPart")
end

local function pickTarget()
    if not camera then return nil end
    local myChar = charOf(LocalPlayer)
    local myRoot = myChar and myChar:FindFirstChild("HumanoidRootPart")
    if not myRoot then return nil end

    local center = camera.ViewportSize / 2
    local best, bestScore = nil, math.huge

    for _, plr in ipairs(Players:GetPlayers()) do
        if plr ~= LocalPlayer and not isTeammate(plr) and isAlive(plr) then
            local char = charOf(plr)
            local part = getPart(char)
            if part then
                if (part.Position - myRoot.Position).Magnitude <= CFG.MaxDistance then
                    local sp, onScreen = camera:WorldToViewportPoint(part.Position)
                    if onScreen and sp.Z > 0 then
                        local screenDist = (Vector2.new(sp.X, sp.Y) - center).Magnitude
                        if screenDist <= CFG.FOV and screenDist < bestScore then
                            bestScore = screenDist
                            best = { player = plr, part = part }
                        end
                    end
                end
            end
        end
    end
    return best
end

--==================== AIMBOT ====================--
-- Activation: hold AimButton (right click / ADS) — or, on touch devices
-- with TouchAim, while 2+ fingers are on the screen (move + aim finger).
local activeTouches = 0
UserInputService.TouchStarted:Connect(function() activeTouches += 1 end)
UserInputService.TouchEnded:Connect(function() activeTouches = math.max(0, activeTouches - 1) end)

-- Sticky target: once acquired, keep it until it dies, leaves the sticky
-- FOV, or goes out of range — prevents per-frame target flickering.
local lockedTarget = nil -- { player, part }

local function targetStillValid(t)
    if not t or not t.player or not t.part then return false end
    if not isAlive(t.player) then return false end
    local char = charOf(t.player)
    if not char or not t.part.Parent or not t.part:IsDescendantOf(char) then
        return false
    end
    if not camera then return false end
    local sp, onScreen = camera:WorldToViewportPoint(t.part.Position)
    if not onScreen or sp.Z <= 0 then return false end
    local center = camera.ViewportSize / 2
    local screenDist = (Vector2.new(sp.X, sp.Y) - center).Magnitude
    local myRoot = charOf(LocalPlayer)
        and charOf(LocalPlayer):FindFirstChild("HumanoidRootPart")
    local dist = myRoot and (t.part.Position - myRoot.Position).Magnitude or math.huge
    return screenDist <= CFG.FOV * CFG.StickyFOV and dist <= CFG.MaxDistance
end

local function currentTarget()
    if targetStillValid(lockedTarget) then return lockedTarget end
    lockedTarget = pickTarget()
    return lockedTarget
end

-- Runs at Camera+1 render priority so our CFrame write lands AFTER the
-- game's camera script — otherwise the game overwrites us every frame
-- and the aimbot appears to do nothing.
local function aimStep()
    if not (CFG.Enabled and camera) then
        lockedTarget = nil
        return
    end
    local aiming = UserInputService:IsMouseButtonPressed(CFG.AimButton)
    if not aiming and CFG.TouchAim and activeTouches >= 2 then
        aiming = true
    end
    if not aiming then
        lockedTarget = nil -- release aim key = drop lock, re-acquire fresh
        return
    end

    local t = currentTarget()
    if not t then return end

    local pos = t.part.Position
    local root = charOf(t.player)
        and charOf(t.player):FindFirstChild("HumanoidRootPart")
    if root and CFG.Prediction > 0 then
        pos = pos + root.AssemblyLinearVelocity * CFG.Prediction
    end

    local aimCF = CFrame.new(camera.CFrame.Position, pos)
    camera.CFrame = camera.CFrame:Lerp(aimCF, math.clamp(CFG.Smoothness, 0, 1))
end

local bound = pcall(function()
    RunService:BindToRenderStep("VoltexAimbot",
        Enum.RenderPriority.Camera.Value + 1, aimStep)
end)
if not bound then
    -- fallback for executors without BindToRenderStep
    RunService.RenderStepped:Connect(aimStep)
end

--==================== TRIGGERBOT ====================--
-- Casts a ray straight out of the camera; when it lands inside an enemy
-- character, taps fire. Debounced to stay under typical fire-rate caps.
local VIM = game:GetService("VirtualInputManager")
local isTouch = UserInputService.TouchEnabled
    and not UserInputService.KeyboardEnabled
local lastTrigger = 0

local function triggerFire()
    pcall(function()
        if isTouch then
            local vp = camera.ViewportSize
            local x, y = vp.X / 2, vp.Y / 2
            VIM:SendTouchEvent(x, y, 0, true, game, 1)
            task.delay(0.04, function()
                VIM:SendTouchEvent(x, y, 0, false, game, 1)
            end)
        else
            VIM:SendMouseButtonEvent(0, 0, 0, true, game, 1)
            task.delay(0.04, function()
                VIM:SendMouseButtonEvent(0, 0, 0, false, game, 1)
            end)
        end
    end)
end

local trigParams = RaycastParams.new()
trigParams.FilterType = Enum.RaycastFilterType.Exclude

local dbgLast = 0
RunService.Heartbeat:Connect(function()
    if not (CFG.Enabled and CFG.Triggerbot and camera) then return end
    -- DEBUG: report FOV + ray hit once per second
    local now = os.clock()
    if now - dbgLast > 1 then
        dbgLast = now
        trigParams.FilterDescendantsInstances = { charOf(LocalPlayer) }
        local h = Workspace:Raycast(camera.CFrame.Position,
            camera.CFrame.LookVector * 500, trigParams)
        print(("[Voltex] trig debug: FOV=%.1f hit=%s"):format(
            camera.FieldOfView,
            h and h.Instance and h.Instance:GetFullName() or "nil"))
    end
    -- Only fire while aiming (same input as aimbot: RMB held / ADS, or
    -- 2-finger touch on mobile). Camera FOV varies per weapon/scope so
    -- it can't be used as a reliable scope check.
    local aiming = UserInputService:IsMouseButtonPressed(CFG.AimButton)
        or (CFG.TouchAim and activeTouches >= 2)
    if not aiming then return end
    if os.clock() - lastTrigger < CFG.TriggerDelay then return end
    trigParams.FilterDescendantsInstances = { charOf(LocalPlayer) }
    local hit = Workspace:Raycast(camera.CFrame.Position,
        camera.CFrame.LookVector * 500, trigParams)
    if not (hit and hit.Instance) then return end
    for _, plr in ipairs(Players:GetPlayers()) do
        if plr ~= LocalPlayer and not isTeammate(plr) and isAlive(plr) then
            local c = charOf(plr)
            if not c then continue end
            -- direct hit on a character descendant (Head, arms, etc.)
            if hit.Instance:IsDescendantOf(c) then
                lastTrigger = os.clock()
                print("[Voltex] trigger fired")
                triggerFire()
                return
            end
            -- Rivals hitboxes may live outside the character model; fall
            -- back to a proximity check against the enemy's parts
            for _, d in ipairs(c:GetDescendants()) do
                if d:IsA("BasePart")
                    and (d.Position - hit.Position).Magnitude <= 6 then
                    lastTrigger = os.clock()
                    print("[Voltex] trigger fired (proximity)")
                    triggerFire()
                    return
                end
            end
        end
    end
end)

--==================== MOBILE UI ====================--
pcall(function()
    local gui = Instance.new("ScreenGui")
    gui.Name = "VoltexUI"
    gui.ResetOnSpawn = false
    gui.Parent = (gethui and gethui()) or game:GetService("CoreGui")

    local function mkBtn(text, x, get, set)
        local b = Instance.new("TextButton")
        b.Size = UDim2.new(0, 110, 0, 36)
        b.Position = UDim2.new(0, x, 0.5, -18)
        b.BackgroundColor3 = Color3.fromRGB(20, 20, 28)
        b.BackgroundTransparency = 0.3
        b.TextColor3 = Color3.fromRGB(0, 255, 200)
        b.Font = Enum.Font.GothamBold
        b.TextSize = 13
        b.Text = text
        b.Parent = gui
        b.MouseButton1Click:Connect(function()
            set(not get())
            b.Text = text .. (get() and " [ON]" or " [OFF]")
        end)
        b.Text = text .. (get() and " [ON]" or " [OFF]")
        return b
    end

    mkBtn("AIMBOT", 12,
        function() return CFG.Enabled end,
        function(v) CFG.Enabled = v end)
    mkBtn("TRIGGER", 130,
        function() return CFG.Triggerbot end,
        function(v) CFG.Triggerbot = v end)
end)

-- FOV ring (optional)
pcall(function()
    if not (typeof(Drawing) == "table" or typeof(Drawing) == "userdata") then return end
    local ring = Drawing.new("Circle")
    ring.Thickness, ring.Filled, ring.NumSides = 1, false, 48
    ring.Color = Color3.fromRGB(0, 255, 200)
    ring.Transparency = 0.6
    RunService.RenderStepped:Connect(function()
        ring.Visible = CFG.Enabled and camera ~= nil
        if ring.Visible then
            local c = camera.ViewportSize / 2
            ring.Position = Vector2.new(c.X, c.Y)
            ring.Radius = CFG.FOV
        end
    end)
end)

print("[Voltex] aimbot loaded")
