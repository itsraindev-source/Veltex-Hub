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
    TargetPart    = "HitboxHead", -- HitboxHead | HitboxBody | Head | UpperTorso | HumanoidRootPart | Random
    TeamCheck     = true,
    VisibleCheck  = false,  -- true = skip targets behind walls
    Smoothness    = 0.3,    -- lerp factor per frame (lower = smoother/slower)
    Prediction    = 0.1,    -- seconds of target velocity lead
    TurnSpeed     = 25,     -- max degrees the view may rotate per frame
    Humanization  = 0.35,   -- random spread as fraction of target part size (0 = off)
    AimOffset     = Vector3.new(0, 0, 0), -- manual aim offset (Y+ = higher)
    AimButton     = Enum.UserInputType.MouseButton2, -- hold to aim (right click / ADS)
    TouchAim      = true,   -- mobile: aim while 2+ fingers touch the screen
}

--==================== TARGETING ====================--
local camera = Workspace.CurrentCamera

local function charOf(p) return p and p.Character end

local function isAlive(p)
    local c = charOf(p)
    local h = c and c:FindFirstChildOfClass("Humanoid")
    return h ~= nil and h.Health > 0
end

-- Rivals doesn't always use Roblox Teams; it also tags players/characters
-- with team attributes. Check all the common markers.
local function teamToken(p)
    if p.Team then return "T:" .. tostring(p.Team) end
    for _, attr in ipairs({ "Team", "team", "Side", "Faction", "Group" }) do
        local v = p:GetAttribute(attr)
        if v ~= nil then return attr .. ":" .. tostring(v) end
        local c = charOf(p)
        if c then
            v = c:GetAttribute(attr)
            if v ~= nil then return attr .. ":" .. tostring(v) end
        end
    end
    return nil
end

local function isTeammate(p)
    if p == LocalPlayer then return true end
    if not CFG.TeamCheck then return false end
    local mine = teamToken(LocalPlayer)
    local theirs = teamToken(p)
    -- only treat as teammate if BOTH have a token and they match
    return mine ~= nil and theirs ~= nil and mine == theirs
end

local function getPart(char)
    if not char then return nil end
    if CFG.TargetPart == "Random" then
        local names = { "HitboxHead", "HitboxBody", "Head", "UpperTorso" }
        for _ = 1, 3 do
            local p = char:FindFirstChild(names[math.random(#names)])
            if p then return p end
        end
        return char:FindFirstChild("HumanoidRootPart")
    end
    return char:FindFirstChild(CFG.TargetPart)
        or char:FindFirstChild("HitboxHead")
        or char:FindFirstChild("HitboxBody")
        or char:FindFirstChild("Head")
        or char:FindFirstChild("HumanoidRootPart")
end

local visParams = RaycastParams.new()
visParams.FilterType = Enum.RaycastFilterType.Exclude

local function hasLineOfSight(part, char)
    visParams.FilterDescendantsInstances = { charOf(LocalPlayer) }
    local origin = camera.CFrame.Position
    local hit = Workspace:Raycast(origin, part.Position - origin, visParams)
    return hit == nil or hit.Instance == part
        or hit.Instance:IsDescendantOf(char)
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
                local dist = (part.Position - myRoot.Position).Magnitude
                if dist <= CFG.MaxDistance then
                    if CFG.VisibleCheck and not hasLineOfSight(part, char) then
                        continue
                    end
                    local sp, onScreen = camera:WorldToViewportPoint(part.Position)
                    if onScreen and sp.Z > 0 then
                        local screenDist = (Vector2.new(sp.X, sp.Y) - center).Magnitude
                        -- score: screen distance dominates, distance breaks ties
                        local score = screenDist + dist * 0.05
                        if screenDist <= CFG.FOV and score < bestScore then
                            bestScore = score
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
    -- lead the target using the aim part's own velocity (more accurate
    -- than root velocity for limbs/extremities)
    if CFG.Prediction > 0 and t.part:IsA("BasePart") then
        pos = pos + t.part.AssemblyLinearVelocity * CFG.Prediction
    end
    pos = pos + CFG.AimOffset
    -- humanization: small random point inside the target part's bounds
    if CFG.Humanization > 0 then
        local sz = t.part:IsA("BasePart") and t.part.Size or Vector3.new(1, 1, 1)
        pos = pos + Vector3.new(
            (math.random() - 0.5) * sz.X,
            (math.random() - 0.5) * sz.Y,
            (math.random() - 0.5) * sz.Z) * CFG.Humanization
    end

    -- turn-speed cap: limit how far the view direction may rotate per
    -- frame so target switches don't look like instant snaps
    local curPos = camera.CFrame.Position
    local curDir = camera.CFrame.LookVector
    local aimDir = (pos - curPos).Unit
    local dot = math.clamp(curDir:Dot(aimDir), -1, 1)
    local angle = math.acos(dot)
    local maxAngle = math.rad(CFG.TurnSpeed)
    if angle > maxAngle and angle > 1e-4 then
        -- rotate curDir toward aimDir by at most maxAngle (slerp approx)
        local k = maxAngle / angle
        aimDir = (curDir + (aimDir - curDir) * k).Unit
    end
    local aimCF = CFrame.lookAt(curPos, curPos + aimDir)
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

print(("[Voltex] aimbot loaded (team token: %s)"):format(
    tostring(teamToken(LocalPlayer))))
