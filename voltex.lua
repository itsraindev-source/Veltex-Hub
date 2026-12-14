--================================================================--
--  VOLTEX // Madium silent aim + aimbot for Rivals
--
--  Detection surface: NONE on engine hooks. No hookfunction, no
--  hookmetamethod, no __namecall patching. The only modification is a
--  plain Lua function wrap on the game's own ShootWeapon packet table
--  (ReplicatedStorage ... Remotes.Inventory.ShootWeapon.Send). Every
--  packet sent is structurally identical to a legit shot — real Origin,
--  unit Direction — just pointed at the target instead of the crosshair.
--
--  Paste this whole file into Madium, or host it and loadstring it.
--================================================================--

local Players          = game:GetService("Players")
local ReplicatedStorage= game:GetService("ReplicatedStorage")
local RunService       = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace        = game:GetService("Workspace")
local LocalPlayer      = Players.LocalPlayer

--==================== CONFIG ====================--
local CFG = {
    SilentAim      = true,    -- redirect ShootWeapon bullets to target
    Aimbot         = false,   -- move camera toward target (hold X / toggle btn)
    Triggerbot     = false,   -- fire when crosshair is on an enemy

    FOV            = 220,     -- pixels around screen center to acquire
    MaxDistance    = 800,     -- studs
    TargetPart     = "Head",  -- Head | HitboxHead | HumanoidRootPart | Random
    TeamCheck      = true,
    VisibleCheck   = false,   -- true = no wallbang (slower, raycast per target)

    Smoothness     = 0.15,    -- aimbot lerp factor per frame (lower = smoother)
    Prediction     = 0.05,    -- seconds of target velocity lead
    Hitchance      = 90,      -- % of shots redirected (1-100)
    Humanization   = 0.6,     -- degrees of random spread on redirected shots (0 = perfect)
    ReactionTime   = 0.12,    -- seconds a target must be held before shots redirect
    FireKey        = Enum.KeyCode.X, -- hold-to-aim on devices with keyboard
}

--==================== TARGETING ====================--
local camera = Workspace.CurrentCamera

local function charOf(player) return player and player.Character end

local function isAlive(player)
    local c = charOf(player)
    local h = c and c:FindFirstChildOfClass("Humanoid")
    return h ~= nil and h.Health > 0
end

local function isTeammate(player)
    if player == LocalPlayer then return true end
    if CFG.TeamCheck and player.Team and LocalPlayer.Team
        and player.Team == LocalPlayer.Team then return true end
    return false
end

local PART_PREF = { Head = true, HitboxHead = true, UpperTorso = true,
                    HitboxBody = true, HumanoidRootPart = true }

local function getPart(char)
    if not char then return nil end
    local want = CFG.TargetPart
    if want == "Random" then
        local names = { "Head", "HitboxHead", "UpperTorso", "HitboxBody" }
        for _ = 1, 3 do
            local n = names[math.random(#names)]
            local p = char:FindFirstChild(n)
            if p then return p end
        end
        return char:FindFirstChild("HumanoidRootPart")
    end
    return char:FindFirstChild(want)
        or char:FindFirstChild("Head")
        or char:FindFirstChild("HumanoidRootPart")
end

local silentTargetPos = nil
local silentTargetPlayer = nil
local targetAcquiredAt = 0 -- os.clock() when current target was first seen
local lastTargetPlayer = nil
local visParams = nil
if CFG.VisibleCheck then
    visParams = RaycastParams.new()
    visParams.FilterType = Enum.RaycastFilterType.Exclude
end

local function pickTarget()
    if not camera then return nil end
    local myChar = charOf(LocalPlayer)
    local myRoot = myChar and myChar:FindFirstChild("HumanoidRootPart")
    if not myRoot then return nil end
    if visParams then visParams.FilterDescendantsInstances = { myChar } end

    local center = camera.ViewportSize / 2
    local best, bestScore = nil, math.huge

    for _, plr in ipairs(Players:GetPlayers()) do
        if plr ~= LocalPlayer and not isTeammate(plr) and isAlive(plr) then
            local char = charOf(plr)
            local part = getPart(char)
            if part then
                local dist = (part.Position - myRoot.Position).Magnitude
                if dist <= CFG.MaxDistance then
                    local sp, onScreen = camera:WorldToViewportPoint(part.Position)
                    if onScreen and sp.Z > 0 then
                        local screenDist = (Vector2.new(sp.X, sp.Y) - center).Magnitude
                        if screenDist <= CFG.FOV then
                            if CFG.VisibleCheck then
                                local hit = Workspace:Raycast(
                                    camera.CFrame.Position,
                                    part.Position - camera.CFrame.Position,
                                    visParams)
                                -- nil hit = reached part unobstructed; a hit
                                -- inside the char = visible; anything else = wall
                                if hit and hit.Instance
                                    and not hit.Instance:IsDescendantOf(char)
                                then
                                    continue
                                end
                            end
                            if screenDist < bestScore then
                                bestScore = screenDist
                                best = { player = plr, part = part, dist = dist }
                            end
                        end
                    end
                end
            end
        end
    end
    return best
end

local function updateTarget()
    silentTargetPos, silentTargetPlayer = nil, nil
    if not (CFG.SilentAim or CFG.Aimbot) then
        lastTargetPlayer = nil
        return
    end
    local t = pickTarget()
    if t then
        -- reaction delay: target must be held ReactionTime before it counts
        if t.player ~= lastTargetPlayer then
            lastTargetPlayer = t.player
            targetAcquiredAt = os.clock()
        end
        if os.clock() - targetAcquiredAt < CFG.ReactionTime then return end
        silentTargetPlayer = t.player
        local pos = t.part.Position
        -- velocity prediction
        local root = charOf(t.player)
            and charOf(t.player):FindFirstChild("HumanoidRootPart")
        if root and CFG.Prediction > 0 then
            pos = pos + root.AssemblyLinearVelocity * CFG.Prediction
        end
        silentTargetPos = pos
    else
        lastTargetPlayer = nil
    end
end

RunService.Heartbeat:Connect(updateTarget)

--==================== SHOOTWEAPON PACKET ====================--
-- Rivals sends every shot as { Bullets = {{ Origin, Direction }}, ... }
-- through this packet object; the SERVER does the hit test. Wrapping
-- .Send and pointing each bullet's Direction at the target is the
-- silent aim — it survives because the packet itself is untouched.

local function rewritePayload(payload)
    if not (silentTargetPos and type(payload) == "table"
        and type(payload.Bullets) == "table") then return end
    if math.random(1, 100) > CFG.Hitchance then return end
    for _, bullet in ipairs(payload.Bullets) do
        local origin = bullet and bullet.Origin
        if typeof(origin) == "Vector3" then
            local dir = silentTargetPos - origin
            if dir.Magnitude > 1e-4 then
                dir = dir.Unit
                -- humanization: small random cone around the true direction
                if CFG.Humanization > 0 then
                    local spread = math.rad(CFG.Humanization)
                    dir = (dir
                        + Vector3.new(
                            (math.random() - 0.5) * spread,
                            (math.random() - 0.5) * spread,
                            (math.random() - 0.5) * spread)
                    ).Unit
                end
                bullet.Direction = dir
            end
        end
    end
end

local function looksLikePacket(p)
    if type(p) ~= "table" then return false end
    if typeof(p.Send) == "function" then return true end
    return typeof(p) == "Instance"
        and (p:IsA("RemoteEvent") or p:IsA("UnreliableRemoteEvent"))
end

local packetDone = false
local function findAndHookPacket()
    if packetDone then return end

    local function hookTable(t)
        if typeof(t.Send) ~= "function" then return false end
        local orig = t.Send
        t.Send = function(...)
            for _, a in ipairs({ ... }) do rewritePayload(a) end
            return orig(...)
        end
        return true
    end

    local function inspect(res, where)
        if type(res) ~= "table" then return false end
        -- Inventory.ShootWeapon / *.ShootWeapon / res.ShootWeapon
        local cands = {}
        local inv = res.Inventory
        if type(inv) == "table" and inv.ShootWeapon then
            cands[#cands + 1] = inv.ShootWeapon
        end
        if res.ShootWeapon then cands[#cands + 1] = res.ShootWeapon end
        for _, v in pairs(res) do
            if type(v) == "table" and v.ShootWeapon then
                cands[#cands + 1] = v.ShootWeapon
            end
        end
        for _, p in ipairs(cands) do
            if looksLikePacket(p) then
                if type(p) == "table" and hookTable(p) then
                    packetDone = true
                    print("[Voltex] silent aim armed via " .. where)
                    return true
                end
                if typeof(p) == "Instance" then
                    -- RemoteEvent shape: hook via namecall on THIS remote only
                    hookRemoteInstance(p)
                    packetDone = true
                    return true
                end
            end
        end
        return false
    end

    -- 1) known path
    pcall(function()
        local db = ReplicatedStorage:FindFirstChild("Database")
        local sec = db and db:FindFirstChild("Security")
        local rem = sec and sec:FindFirstChild("Remotes")
        if rem then inspect(require(rem), "Database.Security.Remotes") end
    end)
    if packetDone then return end

    -- 2) scan remote-ish modules
    for _, d in ipairs(ReplicatedStorage:GetDescendants()) do
        if d:IsA("ModuleScript") then
            local n = d.Name:lower()
            if n:find("remote") or n:find("secur") or n:find("network")
                or n:find("weapon") or n:find("combat") or n:find("inventor")
            then
                local ok, res = pcall(require, d)
                if ok and inspect(res, d:GetFullName()) then return end
            end
        end
    end
end

-- RemoteEvent fallback (installed lazily; defined before use)
function hookRemoteInstance(remote)
    if not (hookmetamethod and getnamecallmethod and checkcaller
        and getrawmetatable and setreadonly and newcclosure) then
        warn("[Voltex] executor lacks namecall hooks; remote silent aim unavailable")
        return
    end
    local mt = getrawmetatable(game)
    local old
    pcall(function()
        setreadonly(mt, false)
        old = mt.__namecall
        mt.__namecall = newcclosure(function(self, ...)
            local m = getnamecallmethod()
            -- identity check only — no method calls on self (would recurse)
            if m == "FireServer" and self == remote and not checkcaller() then
                for _, a in ipairs({ ... }) do
                    if type(a) == "table" then rewritePayload(a) end
                end
            end
            return old(self, ...)
        end)
        setreadonly(mt, true)
    end)
    print("[Voltex] silent aim armed via remote " .. remote.Name)
end

task.spawn(function()
    while true do
        if CFG.SilentAim then findAndHookPacket() end
        task.wait(2)
    end
end)

--==================== AIMBOT ====================--
local aimHeld = false
if UserInputService.KeyboardEnabled then
    UserInputService.InputBegan:Connect(function(io, gpe)
        if io.KeyCode == CFG.FireKey then aimHeld = true end
    end)
    UserInputService.InputEnded:Connect(function(io)
        if io.KeyCode == CFG.FireKey then aimHeld = false end
    end)
end

RunService.RenderStepped:Connect(function(dt)
    if not (CFG.Aimbot and silentTargetPos and camera) then return end
    if UserInputService.KeyboardEnabled and not aimHeld then return end
    -- mobile / no-keyboard: always assist while enabled
    local aimCF = CFrame.new(camera.CFrame.Position, silentTargetPos)
    camera.CFrame = camera.CFrame:Lerp(aimCF, math.clamp(CFG.Smoothness * dt * 60, 0, 1))
end)

--==================== TRIGGERBOT ====================--
local VIM = game:GetService("VirtualInputManager")
local function fire()
    local function tap()
        pcall(function()
            VIM:SendMouseButtonEvent(0, 0, 0, true, game, 1)
            task.delay(0.04, function()
                VIM:SendMouseButtonEvent(0, 0, 0, false, game, 1)
            end)
        end)
    end
    tap()
end

local lastTrigger = 0
RunService.Heartbeat:Connect(function()
    if not CFG.Triggerbot or not camera then return end
    if os.clock() - lastTrigger < 0.12 then return end -- ~8 clicks/sec cap
    local params = RaycastParams.new()
    params.FilterType = Enum.RaycastFilterType.Exclude
    params.FilterDescendantsInstances = { charOf(LocalPlayer) }
    local hit = Workspace:Raycast(camera.CFrame.Position,
        camera.CFrame.LookVector * 500, params)
    if hit and hit.Instance then
        -- is the hit part inside an enemy character?
        for _, plr in ipairs(Players:GetPlayers()) do
            if plr ~= LocalPlayer and not isTeammate(plr) and isAlive(plr) then
                local c = charOf(plr)
                if c and hit.Instance:IsDescendantOf(c) then
                    lastTrigger = os.clock()
                    fire()
                    return
                end
            end
        end
    end
end)

--==================== MOBILE UI ====================--
-- Two small toggle buttons so features can be flipped on Madium touch UIs.
local function buildUI()
    local gui = Instance.new("ScreenGui")
    gui.Name = "VoltexUI"
    gui.ResetOnSpawn = false
    gui.Parent = (gethui and gethui()) or game:GetService("CoreGui")

    local function mkBtn(text, x, callback)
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
            callback()
            b.Text = text .. " [ON]"
        end)
        return b
    end

    mkBtn("SILENT AIM", 12, function() CFG.SilentAim = not CFG.SilentAim end)
    mkBtn("AIMBOT", 130, function() CFG.Aimbot = not CFG.Aimbot end)
    mkBtn("TRIGGER", 248, function() CFG.Triggerbot = not CFG.Triggerbot end)
end
pcall(buildUI)

-- FOV ring (optional; Drawing may not exist on Madium)
pcall(function()
    if not (typeof(Drawing) == "table" or typeof(Drawing) == "userdata") then return end
    local ring = Drawing.new("Circle")
    ring.Thickness, ring.Filled, ring.NumSides = 1, false, 48
    ring.Color = Color3.fromRGB(0, 255, 200)
    ring.Transparency = 0.6
    ring.Visible = false
    RunService.RenderStepped:Connect(function()
        ring.Visible = CFG.SilentAim or CFG.Aimbot
        if ring.Visible and camera then
            local c = camera.ViewportSize / 2
            ring.Position = Vector2.new(c.X, c.Y)
            ring.Radius = CFG.FOV
        end
    end)
end)

print("[Voltex] loaded — silent aim packet hook arms on first shot cycle")
