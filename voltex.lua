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
    ShowFOVRing   = true,   -- draw the FOV circle on screen
    StickyFOV     = 1.6,    -- multiplier: locked target kept until it leaves FOV*this
    MaxDistance   = 800,    -- studs
    TargetPart    = "HitboxHead", -- HitboxHead | HitboxBody | Head | UpperTorso | HumanoidRootPart | Random
    TeamCheck     = true,
    VisibleCheck  = false,  -- true = skip targets behind walls
    Smoothness    = 0.6,    -- lerp factor per frame (lower = smoother/slower)
    Prediction    = 0.1,    -- seconds of target velocity lead (try negative if server lags)
    LatencyComp   = 0,      -- 0..1: aim behind target by ping*vel (server hit reg lag)
    TurnSpeed     = 60,     -- max degrees the view may rotate per frame
    Humanization  = 0.1,    -- random spread as fraction of target part size (0 = off)
    AimOffset     = Vector3.new(0, 0, 0), -- manual aim offset (Y+ = higher)
    Deadzone      = 3,      -- px: stop adjusting once aim point is this close to center
    SnapAim       = false,  -- true = no smoothing/turn cap (diagnostic: isolates miss cause)
    DebugParts    = true,   -- print enemy character part list once per target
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

local function isTeammate(p)
    if p == LocalPlayer then return true end
    if CFG.TeamCheck and p.Team and LocalPlayer.Team
        and p.Team == LocalPlayer.Team then return true end
    return false
end

local AIM_PART_ORDER = { "HitboxHead", "HitboxBody", "Head", "UpperTorso",
    "LeftUpperArm", "RightUpperArm", "HumanoidRootPart" }

-- Returns all candidate aim parts, best first. If the primary part is
-- missing the rest still give us fallback options.
local function getParts(char)
    if not char then return {} end
    local out = {}
    local seen = {}
    local function add(name)
        local p = char:FindFirstChild(name)
        if p and not seen[p] then seen[p] = true out[#out + 1] = p end
    end
    if CFG.TargetPart == "Random" then
        for _ = 1, 3 do add(AIM_PART_ORDER[math.random(#AIM_PART_ORDER)]) end
    else
        add(CFG.TargetPart)
    end
    for _, n in ipairs(AIM_PART_ORDER) do add(n) end
    return out
end

local function getPart(char)
    local parts = getParts(char)
    return parts[1]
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
    if screenDist > CFG.FOV * CFG.StickyFOV then return false end
    return dist <= CFG.MaxDistance
end

local dumpedChars = {}
local function dumpParts(char, plr)
    if dumpedChars[char] then return end
    dumpedChars[char] = true
    local names = {}
    for _, d in ipairs(char:GetChildren()) do
        if d:IsA("BasePart") then
            names[#names + 1] = d.Name
        end
    end
    print(("[Voltex] parts on %s: %s"):format(
        plr.Name, table.concat(names, ", ")))
end

local function currentTarget()
    if targetStillValid(lockedTarget) then return lockedTarget end
    lockedTarget = pickTarget()
    if lockedTarget and CFG.DebugParts then
        dumpParts(charOf(lockedTarget.player), lockedTarget.player)
    end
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

    -- pick the best aim part this frame: prefer the configured part,
    -- fall back down the list if it's missing or (with VisibleCheck)
    -- blocked by geometry
    local char = charOf(t.player)
    local part = nil
    for _, p in ipairs(getParts(char)) do
        if not CFG.VisibleCheck or hasLineOfSight(p, char) then
            part = p
            break
        end
    end
    if not part then return end

    local pos = part.Position
    -- lead the target using the aim part's own velocity (more accurate
    -- than root velocity for limbs/extremities)
    if part:IsA("BasePart") then
        local vel = part.AssemblyLinearVelocity
        if CFG.Prediction > 0 then
            pos = pos + vel * CFG.Prediction
        end
        -- server-side hit reg sees targets ~ping/2 in the past; aim
        -- slightly behind their velocity to compensate (ghost hits)
        if CFG.LatencyComp > 0 then
            local ok, ping = pcall(function()
                return LocalPlayer:GetNetworkPing()
            end)
            if ok and ping then
                pos = pos - vel * (ping * 0.5 * CFG.LatencyComp)
            end
        end
    end
    pos = pos + CFG.AimOffset
    -- humanization: small random point inside the target part's bounds
    if CFG.Humanization > 0 then
        local sz = part:IsA("BasePart") and part.Size or Vector3.new(1, 1, 1)
        pos = pos + Vector3.new(
            (math.random() - 0.5) * sz.X,
            (math.random() - 0.5) * sz.Y,
            (math.random() - 0.5) * sz.Z) * CFG.Humanization
    end

    -- deadzone: once the aim point is on the crosshair, stop writing
    -- the camera — kills micro-jitter and looks more human
    local sp = camera:WorldToViewportPoint(pos)
    if sp.Z > 0 then
        local center = camera.ViewportSize / 2
        if (Vector2.new(sp.X, sp.Y) - center).Magnitude <= CFG.Deadzone then
            return
        end
    end

    -- turn-speed cap: limit how far the view direction may rotate per
    -- frame so target switches don't look like instant snaps
    local curPos = camera.CFrame.Position
    local curDir = camera.CFrame.LookVector
    local aimDir = (pos - curPos).Unit
    local dot = math.clamp(curDir:Dot(aimDir), -1, 1)
    local angle = math.acos(dot)
    local maxAngle = math.rad(CFG.TurnSpeed)
    if not CFG.SnapAim and angle > maxAngle and angle > 1e-4 then
        -- rotate curDir toward aimDir by at most maxAngle (slerp approx)
        local k = maxAngle / angle
        aimDir = (curDir + (aimDir - curDir) * k).Unit
    end
    local aimCF = CFrame.lookAt(curPos, curPos + aimDir)
    -- distance-scaled smoothing: targets far from the crosshair get a
    -- higher lerp factor (snap faster), close ones ease in gently
    local sd = sp.Z > 0
        and (Vector2.new(sp.X, sp.Y) - camera.ViewportSize / 2).Magnitude
        or 0
    local k = CFG.SnapAim and 1 or math.clamp(
        CFG.Smoothness * (1 + sd / 150), 0.05, 1)
    camera.CFrame = camera.CFrame:Lerp(aimCF, k)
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
    mkBtn("FOV RING", 130,
        function() return CFG.ShowFOVRing end,
        function(v) CFG.ShowFOVRing = v end)
end)

-- FOV ring (optional)
pcall(function()
    if not (typeof(Drawing) == "table" or typeof(Drawing) == "userdata") then return end
    local ring = Drawing.new("Circle")
    ring.Thickness, ring.Filled, ring.NumSides = 1, false, 48
    ring.Color = Color3.fromRGB(0, 255, 200)
    ring.Transparency = 0.6
    RunService.RenderStepped:Connect(function()
        ring.Visible = CFG.Enabled and CFG.ShowFOVRing and camera ~= nil
        if ring.Visible then
            local c = camera.ViewportSize / 2
            ring.Position = Vector2.new(c.X, c.Y)
            ring.Radius = CFG.FOV
        end
    end)
end)

print("[Voltex] aimbot loaded")
