-- ============================================================
--  БЫСТРЫЕ НАСТРОЙКИ (МЕНЯЙ ТОЛЬКО ЗДЕСЬ)
-- ============================================================
local FORCE_COMBAT   = false
local FORCE_BAG      = false
local FORCE_OPTIMIZE = false

local PRIVATE_PLACE_ID    = 13621938427
local PRIVATE_SERVER_CODE = "6a1a91757ed0a74d93a37aff795fea1e"

local REJOIN_INTERVAL = 18 * 60
local AFK_INTERVAL    = 3 * 60
local WATCHDOG_INTERVAL = 2

local SCRIPT_URL = "https://raw.githubusercontent.com/githubforeva/MyHub/refs/heads/main/script.lua"

-- ============================================================
--  ДАЛЬШЕ НИЧЕГО НЕ МЕНЯЙ
-- ============================================================

local Players = game:GetService("Players")
local UIS = game:GetService("UserInputService")
local CAS = game:GetService("ContextActionService")
local TeleportService = game:GetService("TeleportService")
local Stats = game:GetService("Stats")
local RunService = game:GetService("RunService")
local Lighting = game:GetService("Lighting")
local player = Players.LocalPlayer
local vim = game:GetService("VirtualInputManager")

local CENTER = Vector3.new(41, 0, 96.5)
local COMBAT_PAD = Vector3.new(18, 0, 109)
local BAG_PAD = Vector3.new(18, 0, 83)

local distance = 5
local delayR = 0.05
local freezeTime = 10
local resetTime = 30
local lockDistance = 3.2
local minRingTime = 10

local CONFIG_FILE = "ring_control_config.json"

-- ================== STATE ==================
local combat, bag = false, false
local optimizeOn = false
local lastAFK = os.clock()
local lastRejoin = os.clock()
local lastMainLoopTick = os.clock()
local isRejoining = false
local running = true

-- ================== CONFIG IO ==================
local hasWrite = false
pcall(function()
    if writefile and readfile and isfile then hasWrite = true end
end)

local function saveConfig()
    local data = {
        combat = combat, bag = bag, optimize = optimizeOn,
        distance = distance, delayR = delayR,
        freezeTime = freezeTime, resetTime = resetTime,
        minRingTime = minRingTime,
        AFK_INTERVAL = AFK_INTERVAL,
        REJOIN_INTERVAL = REJOIN_INTERVAL,
    }
    if hasWrite then
        pcall(function()
            writefile(CONFIG_FILE, game:GetService("HttpService"):JSONEncode(data))
        end)
    else
        shared.RingControlConfig = data
    end
end

local function loadConfig()
    local data = nil
    if hasWrite then
        pcall(function()
            if isfile(CONFIG_FILE) then
                data = game:GetService("HttpService"):JSONDecode(readfile(CONFIG_FILE))
            end
        end)
    end
    if not data then data = shared.RingControlConfig end
    if data then
        if data.combat ~= nil then combat = data.combat end
        if data.bag ~= nil then bag = data.bag end
        if data.optimize ~= nil then optimizeOn = data.optimize end
        if data.distance then distance = data.distance end
        if data.delayR then delayR = data.delayR end
        if data.freezeTime then freezeTime = data.freezeTime end
        if data.resetTime then resetTime = data.resetTime end
        if data.minRingTime then minRingTime = data.minRingTime end
        if data.AFK_INTERVAL then AFK_INTERVAL = data.AFK_INTERVAL end
        if data.REJOIN_INTERVAL then REJOIN_INTERVAL = data.REJOIN_INTERVAL end
    end
    if FORCE_COMBAT then combat, bag = true, false end
    if FORCE_BAG then combat, bag = false, true end
    if FORCE_OPTIMIZE then optimizeOn = true end
end

-- ================== UTILS ==================
local function character()
    local c = player.Character
    local h = c and c:FindFirstChildOfClass("Humanoid")
    local r = c and c:FindFirstChild("HumanoidRootPart")
    if h and r and h.Health > 0 then return h, r end
end

local function inside(p)
    return p.X >= 24 and p.X <= 58
       and p.Z >= 79 and p.Z <= 114
end

local function place(root, p)
    root.CFrame = CFrame.new(p.X, root.Position.Y, p.Z)
    root.AssemblyLinearVelocity = Vector3.zero
    root.AssemblyAngularVelocity = Vector3.zero
end

local function target(root)
    local best, d = nil, math.huge
    for _, p in ipairs(Players:GetPlayers()) do
        if p ~= player and p.Character then
            local h = p.Character:FindFirstChildOfClass("Humanoid")
            local r = p.Character:FindFirstChild("HumanoidRootPart")
            if h and r and h.Health > 0 then
                local n = (r.Position - root.Position).Magnitude
                if n < d then
                    best, d = r, n
                    if n <= distance then break end
                end
            end
        end
    end
    return best
end

local function lockTo(root, other)
    local front = other.CFrame.LookVector
    front = Vector3.new(front.X, 0, front.Z)
    if front.Magnitude > 0.001 then front = front.Unit end
    local p = other.Position + front * lockDistance
    local cur = root.Position
    local newPos = Vector3.new(p.X, cur.Y, p.Z)
    local delta = newPos - cur
    if delta.Magnitude > 0.01 then
        root.CFrame = root.CFrame:Lerp(
            CFrame.lookAt(newPos, other.Position),
            math.clamp(delta.Magnitude * 0.6, 0.25, 1)
        )
    else
        root.CFrame = CFrame.lookAt(cur, other.Position)
    end
    root.AssemblyLinearVelocity = Vector3.zero
    root.AssemblyAngularVelocity = Vector3.zero
end

local function pressR()
    pcall(function()
        vim:SendKeyEvent(true, Enum.KeyCode.R, false, game)
        vim:SendKeyEvent(false, Enum.KeyCode.R, false, game)
    end)
end

local function doAFK()
    pcall(function()
        local key = math.random() < 0.5 and Enum.KeyCode.A or Enum.KeyCode.D
        vim:SendKeyEvent(true, key, false, game)
        task.wait(0.05)
        vim:SendKeyEvent(false, key, false, game)
        task.wait(0.1)
        vim:SendKeyEvent(true, key, false, game)
        task.wait(0.05)
        vim:SendKeyEvent(false, key, false, game)
    end)
    pcall(function()
        local cam = workspace.CurrentCamera
        if cam then
            local vp = cam.ViewportSize
            local x = vp.X / 2 - vp.X * 0.1
            local y = vp.Y / 2
            vim:SendMouseButtonEvent(x, y, 0, true, game, 1)
            task.wait(0.05)
            vim:SendMouseButtonEvent(x, y, 0, false, game, 1)
        end
    end)
end

-- ================== REJOIN ==================
local function doRejoin(reason)
    if isRejoining then return end
    isRejoining = true
    saveConfig()

    pcall(function()
        local code = string.format('loadstring(game:HttpGet("%s", true))()', SCRIPT_URL)
        if queue_on_teleport then
            queue_on_teleport(code)
        elseif syn and syn.queue_on_teleport then
            syn.queue_on_teleport(code)
        end
    end)

    local success = false
    if PRIVATE_PLACE_ID ~= 0 and PRIVATE_SERVER_CODE ~= "" then
        success = pcall(function()
            TeleportService:TeleportToPrivateServer(
                PRIVATE_PLACE_ID, PRIVATE_SERVER_CODE, {player})
        end)
    end
    if not success and PRIVATE_PLACE_ID ~= 0 then
        pcall(function()
            TeleportService:Teleport(PRIVATE_PLACE_ID, player)
        end)
    end
end

-- ================== WATCHDOG ==================
task.spawn(function()
    while running do
        task.wait(WATCHDOG_INTERVAL)
        local now = os.clock()
        if now - lastMainLoopTick > 10 then
            doRejoin("watchdog: main loop stuck")
        end
    end
end)

-- ================== OPTIMIZE ==================
local optimizedList = {}
local optConn = nil

local OPT_CLASSES = {
    ParticleEmitter = true, Trail = true, Beam = true,
    Fire = true, Smoke = true, Sparkles = true, Explosion = true,
    Highlight = true, BillboardGui = true, SurfaceGui = true,
    Decal = true, Texture = true, SurfaceAppearance = true,
    Sky = true, Atmosphere = true, Clouds = true,
    BloomEffect = true, BlurEffect = true, SunRaysEffect = true,
    DepthOfFieldEffect = true, ColorCorrectionEffect = true,
}

local function isOurGui(inst)
    local p = inst
    while p do
        if p == gui then return true end
        p = p.Parent
    end
    return false
end

local function optimizeObject(d)
    if optimizedList[d] then return end
    local cls = d.ClassName
    if not OPT_CLASSES[cls] then return end
    if isOurGui(d) then return end

    local old = {}
    pcall(function()
        if cls == "ParticleEmitter" or cls == "Trail" or cls == "Beam"
        or cls == "Fire" or cls == "Smoke" or cls == "Sparkles"
        or cls == "Highlight" then
            old.Enabled = d.Enabled
            d.Enabled = false
        elseif cls == "Explosion" or cls == "SurfaceAppearance" then
            old = nil
            d:Destroy()
        elseif cls == "BillboardGui" or cls == "SurfaceGui" then
            old.Enabled = d.Enabled
            d.Enabled = false
        elseif cls == "Decal" or cls == "Texture" then
            old.Transparency = d.Transparency
            d.Transparency = 1
        elseif cls == "Sky" then
            old.SkyboxBk = d.SkyboxBk
            old.SkyboxDn = d.SkyboxDn
            old.SkyboxFt = d.SkyboxFt
            old.SkyboxLf = d.SkyboxLf
            old.SkyboxRt = d.SkyboxRt
            old.SkyboxUp = d.SkyboxUp
            d.SkyboxBk = ""
            d.SkyboxDn = ""
            d.SkyboxFt = ""
            d.SkyboxLf = ""
            d.SkyboxRt = ""
            d.SkyboxUp = ""
        elseif cls == "Atmosphere" then
            old.Density = d.Density
            d.Density = 0
        elseif cls == "Clouds" then
            old.Enabled = d.Enabled
            d.Enabled = false
        elseif cls == "BloomEffect" or cls == "BlurEffect"
        or cls == "SunRaysEffect" or cls == "DepthOfFieldEffect"
        or cls == "ColorCorrectionEffect" then
            old.Enabled = d.Enabled
            d.Enabled = false
        end
    end)
    if old and next(old) then optimizedList[d] = old end
end

local function optimizeScan()
    if not optimizeOn then return end
    for _, d in ipairs(workspace:GetDescendants()) do
        optimizeObject(d)
    end
    for _, d in ipairs(Lighting:GetDescendants()) do
        optimizeObject(d)
    end
end
local function optimizeOnFn()
    if optimizeOn then return end
    optimizeOn = true
    pcall(function() Lighting.GlobalShadows = false end)
    beforePing, beforeFPS = getPing(), fpsValue
    afterTime = os.clock() + 2.5
    optimizeScan()
    if not optConn then
        optConn = workspace.DescendantAdded:Connect(function(d)
            if optimizeOn then task.defer(function() optimizeObject(d) end) end
        end)
    end
    hudFrame.Visible = true
end

local function optimizeOffFn()
    optimizeOn = false
    pcall(function() Lighting.GlobalShadows = true end)
    for d, old in pairs(optimizedList) do
        if d and d.Parent then
            pcall(function()
                for k, v in pairs(old) do d[k] = v end
            end)
        end
    end
    optimizedList = {}
    if optConn then optConn:Disconnect(); optConn = nil end
    beforePing, beforeFPS = nil, nil
    hudFrame.Visible = false
end

-- ================== HUD ==================
local hudGui = Instance.new("ScreenGui")
hudGui.Name = "OptHUD"
hudGui.ResetOnSpawn = false
hudGui.Parent = player:WaitForChild("PlayerGui")

local hudFrame = Instance.new("Frame")
hudFrame.Size = UDim2.fromOffset(200, 58)
hudFrame.Position = UDim2.new(0.5, -100, 0, 8)
hudFrame.BackgroundColor3 = Color3.fromRGB(11, 22, 44)
hudFrame.BackgroundTransparency = 0.15
hudFrame.BorderSizePixel = 0
hudFrame.Visible = false
hudFrame.Parent = hudGui
local hc = Instance.new("UICorner")
hc.CornerRadius = UDim.new(0, 8)
hc.Parent = hudFrame

local hudLabel = Instance.new("TextLabel")
hudLabel.Size = UDim2.new(1, -12, 1, -12)
hudLabel.Position = UDim2.fromOffset(6, 6)
hudLabel.BackgroundTransparency = 1
hudLabel.TextColor3 = Color3.fromRGB(220, 232, 255)
hudLabel.Font = Enum.Font.GothamMedium
hudLabel.TextSize = 11
hudLabel.TextXAlignment = Enum.TextXAlignment.Left
hudLabel.TextYAlignment = Enum.TextYAlignment.Top
hudLabel.Text = "Ping: —\nFPS: —"
hudLabel.Parent = hudFrame

local fpsCount, fpsTime, fpsValue = 0, 0, 0
RunService.RenderStepped:Connect(function(dt)
    fpsCount = fpsCount + 1
    fpsTime = fpsTime + dt
    if fpsTime >= 1 then
        fpsValue = fpsCount / fpsTime
        fpsCount, fpsTime = 0, 0
    end
end)

local function getPing()
    local ok, v = pcall(function()
        return Stats.Network.ServerStatsItem["Data Ping"]:GetValue()
    end)
    return ok and v or 0
end

local beforePing, beforeFPS = nil, nil
local afterTime = 0

local function updateHUD()
    if not optimizeOn then return end
    local p = getPing()
    local f = fpsValue
    if beforePing and beforeFPS then
        hudLabel.Text = string.format(
            "Ping: %.0f ms (было %.0f)\nFPS: %.0f (было %.0f)",
            p, beforePing, f, beforeFPS)
    else
        hudLabel.Text = string.format("Ping: %.0f ms\nFPS: %.0f", p, f)
    end
end

-- ================== LOAD CONFIG ==================
loadConfig()

-- ================== GUI (COMPACT DEEPSEEK STYLE) ==================
local gui = Instance.new("ScreenGui")
gui.Name = "DeepControl"
gui.ResetOnSpawn = false
gui.Parent = player:WaitForChild("PlayerGui")

local main = Instance.new("Frame")
main.Size = UDim2.fromOffset(196, 36)
main.Position = UDim2.new(0, 16, 0.25, 0)
main.BackgroundColor3 = Color3.fromRGB(10, 18, 32)
main.BorderSizePixel = 0
main.Active = true
main.Parent = gui

local mainCorner = Instance.new("UICorner")
mainCorner.CornerRadius = UDim.new(0, 10)
mainCorner.Parent = main

local stroke = Instance.new("UIStroke")
stroke.Color = Color3.fromRGB(45, 90, 160)
stroke.Thickness = 1
stroke.Parent = main

local head = Instance.new("Frame")
head.Size = UDim2.new(1, 0, 0, 36)
head.BackgroundTransparency = 1
head.Active = true
head.Parent = main

local logo = Instance.new("TextLabel")
logo.Size = UDim2.fromOffset(26, 26)
logo.Position = UDim2.fromOffset(6, 5)
logo.BackgroundColor3 = Color3.fromRGB(33, 110, 255)
logo.BorderSizePixel = 0
logo.Text = "D"
logo.TextColor3 = Color3.fromRGB(255, 255, 255)
logo.Font = Enum.Font.GothamBold
logo.TextSize = 15
logo.Parent = head
local lc = Instance.new("UICorner")
lc.CornerRadius = UDim.new(0, 8)
lc.Parent = logo

local title = Instance.new("TextLabel")
title.Size = UDim2.fromOffset(110, 26)
title.Position = UDim2.fromOffset(38, 5)
title.BackgroundTransparency = 1
title.Text = "DEEP CONTROL"
title.TextColor3 = Color3.fromRGB(200, 220, 255)
title.Font = Enum.Font.GothamBold
title.TextSize = 11
title.TextXAlignment = Enum.TextXAlignment.Left
title.Parent = head

local body = Instance.new("Frame")
body.Position = UDim2.fromOffset(6, 36)
body.Size = UDim2.new(1, -12, 0, 0)
body.BackgroundTransparency = 1
body.Parent = main

local GREEN = Color3.fromRGB(28, 110, 80)
local RED = Color3.fromRGB(70, 40, 50)
local BLUE = Color3.fromRGB(30, 70, 130)
local DARK = Color3.fromRGB(20, 35, 60)

local function mkBtn(text, h, color)
    local b = Instance.new("TextButton")
    b.Size = UDim2.new(1, 0, 0, h or 24)
    b.BackgroundColor3 = color or DARK
    b.BorderSizePixel = 0
    b.Text = text
    b.TextColor3 = Color3.fromRGB(215, 230, 255)
    b.Font = Enum.Font.GothamMedium
    b.TextSize = 10
    b.TextTruncate = Enum.TextTruncate.AtEnd
    b.Parent = body
    local bc = Instance.new("UICorner")
    bc.CornerRadius = UDim.new(0, 5)
    bc.Parent = b
    return b
end

local function paint(b, name, on)
    b.Text = name .. (on and ": ON" or ": OFF")
    b.BackgroundColor3 = on and GREEN or RED
end

local section1 = mkBtn("▼ ACCOUNT 1", 22, BLUE)
local content1 = Instance.new("Frame")
content1.Size = UDim2.new(1, 0, 0, 0)
content1.BackgroundTransparency = 1
content1.Parent = body

local section2 = mkBtn("▼ ACCOUNT 2", 22, BLUE)
local content2 = Instance.new("Frame")
content2.Size = UDim2.new(1, 0, 0, 0)
content2.BackgroundTransparency = 1
content2.Parent = body

local section3 = mkBtn("▼ RESET", 22, BLUE)
local content3 = Instance.new("Frame")
content3.Size = UDim2.new(1, 0, 0, 0)
content3.BackgroundTransparency = 1
content3.Parent = body

local section4 = mkBtn("▼ OPTIMIZE", 22, BLUE)
local content4 = Instance.new("Frame")
content4.Size = UDim2.new(1, 0, 0, 0)
content4.BackgroundTransparency = 1
content4.Parent = body

local function addField(parent, labelText, value, y, minv, maxv, setter)
    local lbl = Instance.new("TextLabel")
    lbl.Size = UDim2.fromOffset(95, 20)
    lbl.Position = UDim2.fromOffset(0, y)
    lbl.BackgroundTransparency = 1
    lbl.Text = labelText
    lbl.TextColor3 = Color3.fromRGB(150, 180, 220)
    lbl.Font = Enum.Font.GothamMedium
    lbl.TextSize = 9
    lbl.TextXAlignment = Enum.TextXAlignment.Left
    lbl.Parent = parent

    local box = Instance.new("TextBox")
    box.Size = UDim2.fromOffset(60, 20)
    box.Position = UDim2.fromOffset(100, y)
    box.BackgroundColor3 = DARK
    box.BorderSizePixel = 0
    box.Text = tostring(value)
    box.TextColor3 = Color3.fromRGB(220, 232, 255)
    box.Font = Enum.Font.GothamMedium
    box.TextSize = 9
    box.ClearTextOnFocus = false
    box.Parent = parent
    local bc = Instance.new("UICorner")
    bc.CornerRadius = UDim.new(0, 5)
    bc.Parent = box

    box.FocusLost:Connect(function()
        local n = tonumber(box.Text)
        if n and n == n then
            value = math.clamp(n, minv, maxv)
            setter(value)
            saveConfig()
        end
        box.Text = tostring(value)
    end)
    return box
end

local cb = mkBtn("COMBAT: OFF", 22, RED)
cb.Parent = content1
cb.Position = UDim2.fromOffset(0, 2)
cb.Size = UDim2.fromOffset(182, 22)
addField(content1, "R distance (st)", distance, 28, 0.5, 30, function(v) distance = v end)
addField(content1, "R delay (sec)", delayR, 50, 0.01, 30, function(v) delayR = v end)
content1.Size = UDim2.fromOffset(182, 74)

local bb = mkBtn("PUNCHING BAG: OFF", 22, RED)
bb.Parent = content2
bb.Position = UDim2.fromOffset(0, 2)
bb.Size = UDim2.fromOffset(182, 22)
addField(content2, "Freeze (sec)", freezeTime, 28, 0, 60, function(v) freezeTime = v end)
addField(content2, "Bag reset (sec)", resetTime, 50, 1, 3600, function(v) resetTime = v end)
content2.Size = UDim2.fromOffset(182, 74)

addField(content3, "Min ring (sec)", minRingTime, 4, 0, 300, function(v) minRingTime = v end)
addField(content3, "AFK interval (s)", AFK_INTERVAL, 26, 30, 3600, function(v) AFK_INTERVAL = v end)
addField(content3, "Rejoin (sec)", REJOIN_INTERVAL, 48, 60, 7200, function(v) REJOIN_INTERVAL = v end)
content3.Size = UDim2.fromOffset(182, 72)

local optBtn = mkBtn("SLEEP OPTIMIZE: OFF", 22, RED)
optBtn.Parent = content4
optBtn.Position = UDim2.fromOffset(0, 2)
optBtn.Size = UDim2.fromOffset(182, 22)
local rejoinBtn = mkBtn("REJOIN NOW", 22, BLUE)
rejoinBtn.Parent = content4
rejoinBtn.Position = UDim2.fromOffset(0, 28)
rejoinBtn.Size = UDim2.fromOffset(182, 22)

local status = Instance.new("TextLabel")
status.Size = UDim2.fromOffset(182, 16)
status.Position = UDim2.fromOffset(0, 54)
status.BackgroundTransparency = 1
status.Text = "Ready"
status.TextColor3 = Color3.fromRGB(140, 170, 210)
status.Font = Enum.Font.GothamMedium
status.TextSize = 9
status.Parent = content4
content4.Size = UDim2.fromOffset(182, 72)

local layoutY = 0
section1.Position = UDim2.fromOffset(0, layoutY); layoutY = layoutY + 24
content1.Position = UDim2.fromOffset(0, layoutY); layoutY = layoutY + 74
section2.Position = UDim2.fromOffset(0, layoutY); layoutY = layoutY + 24
content2.Position = UDim2.fromOffset(0, layoutY); layoutY = layoutY + 74
section3.Position = UDim2.fromOffset(0, layoutY); layoutY = layoutY + 24
content3.Position = UDim2.fromOffset(0, layoutY); layoutY = layoutY + 72
section4.Position = UDim2.fromOffset(0, layoutY); layoutY = layoutY + 24
content4.Position = UDim2.fromOffset(0, layoutY); layoutY = layoutY + 72

local function toggleSection(secBtn, content)
    secBtn.Activated:Connect(function()
        content.Visible = not content.Visible
        secBtn.Text = (content.Visible and "▼ " or "▶ ") .. string.gsub(secBtn.Text, "^[▼▶] ", "")
        local totalY = 0
        for _, child in ipairs(body:GetChildren()) do
            if (child:IsA("TextButton") or child:IsA("Frame")) and child.Visible then
                totalY = totalY + child.Size.Y.Offset + 2
            end
        end
        main.Size = UDim2.fromOffset(196, 36 + totalY + 10)
    end)
end

toggleSection(section1, content1)
toggleSection(section2, content2)
toggleSection(section3, content3)
toggleSection(section4, content4)

local frozen, oldAnchor, untilTime = nil, false, 0
local function release()
    if frozen and frozen.Parent then frozen.Anchored = oldAnchor end
    frozen, untilTime = nil, 0
end

local wasInside = false

cb.Activated:Connect(function()
    combat = not combat
    if combat and bag then
        bag = false
        release()
        paint(bb, "PUNCHING BAG", false)
    end
    paint(cb, "COMBAT", combat)
    saveConfig()
end)

bb.Activated:Connect(function()
    bag = not bag
    if bag and combat then
        combat = false
        paint(cb, "COMBAT", false)
    end
    if not bag then release() end
    paint(bb, "PUNCHING BAG", bag)
    saveConfig()
end)

optBtn.Activated:Connect(function()
    if optimizeOn then optimizeOffFn() else optimizeOnFn() end
    paint(optBtn, "SLEEP OPTIMIZE", optimizeOn)
    saveConfig()
end)

rejoinBtn.Activated:Connect(function()
    doRejoin("manual")
end)

local drag, start, origin
head.InputBegan:Connect(function(i)
    if i.UserInputType == Enum.UserInputType.Touch
    or i.UserInputType == Enum.UserInputType.MouseButton1 then
        drag, start, origin = i, i.Position, main.Position
    end
end)
UIS.InputChanged:Connect(function(i)
    if drag and (i == drag or
        (drag.UserInputType == Enum.UserInputType.MouseButton1
        and i.UserInputType == Enum.UserInputType.MouseMovement)) then
        local d = i.Position - start
        main.Position = UDim2.new(origin.X.Scale, origin.X.Offset + d.X,
            origin.Y.Scale, origin.Y.Offset + d.Y)
    end
end)
UIS.InputEnded:Connect(function(i)
    if i == drag then drag = nil end
end)

paint(cb, "COMBAT", combat)
paint(bb, "PUNCHING BAG", bag)
paint(optBtn, "SLEEP OPTIMIZE", optimizeOn)
if optimizeOn then optimizeOnFn() end

local function recalc()
    local totalY = 0
    for _, child in ipairs(body:GetChildren()) do
        if (child:IsA("TextButton") or child:IsA("Frame")) and child.Visible then
            totalY = totalY + child.Size.Y.Offset + 2
        end
    end
    main.Size = UDim2.fromOffset(196, 36 + totalY + 8)
end
recalc()

-- ================== INPUT UNLOCK ==================
local function clearInputLocks()
    pcall(function() CAS:UnbindAction("Movement") end)
    pcall(function() CAS:UnbindAction("Jump") end)
    local controls = player:FindFirstChild("PlayerScripts")
        and player.PlayerScripts:FindFirstChild("PlayerModule")
    if controls then
        local module = require(controls)
        pcall(function()
            local c = module:GetControls()
            if c then
                c:Enable()
                if c.SetIsJumpEnabled then c:SetIsJumpEnabled(true) end
                if c.SetIsMoveEnabled then c:SetIsMoveEnabled(true) end
            end
        end)
    end
end
clearInputLocks()

local lastAttack = 0
local lastUnlock = 0
local function tryUnlock(now)
    if now - lastUnlock >= 0.5 then
        lastUnlock = now
        clearInputLocks()
        local h = character()
        if h then h:Move(Vector3.zero, false) end
    end
end

-- ================== ANTI-AFK / REJOIN LOOP ==================
task.spawn(function()
    local lastSave = os.clock()
    while running do
        task.wait(1)
        local now = os.clock()

        if now - lastAFK >= AFK_INTERVAL then
            lastAFK = now
            doAFK()
        end

        if now - lastRejoin >= REJOIN_INTERVAL then
            lastRejoin = now
            doRejoin("scheduled")
        end

        if now - lastSave >= 10 then
            lastSave = now
            saveConfig()
        end
    end
end)

-- ================== MAIN LOOP ==================
local padSince, padRoot = nil, nil
local lastCenter = 0
local ringTime, bagTime = 0, 0
local last = os.clock()
local lastActivity = os.clock()
local afkUntil = 0
local afkStep = 0
local directions = {
    Vector3.new(1,0,0), Vector3.new(-1,0,0),
    Vector3.new(0,0,1), Vector3.new(0,0,-1)
}

local function reset(h)
    release()
    ringTime, bagTime = 0, 0
    padSince, padRoot = nil, nil
    h.Health = 0
end

while running do
    lastMainLoopTick = os.clock()
    task.wait()
    local now = os.clock()
    local dt = math.min(now - last, 0.2)
    last = now

    local h, r = character()
    if not r then
        release()
        ringTime, bagTime = 0, 0
        padSince, padRoot = nil, nil
        lastActivity, afkUntil = now, 0
        continue
    end

    if combat or bag then
        tryUnlock(now)
    end

    local onRing = inside(r.Position)
    local other = target(r)

    if combat or bag then
        ringTime = onRing and (ringTime + dt) or 0
    else
        ringTime = 0
    end

    if bag then
        bagTime = onRing and (bagTime + dt) or 0

        if onRing and not wasInside then
            release()
            if freezeTime > 0 then
                frozen, oldAnchor = r, r.Anchored
                r.Anchored = true
                untilTime = now + freezeTime
            end
        end
        wasInside = onRing

        if frozen and now >= untilTime then release() end
        if onRing and not frozen and now - lastCenter >= 0.9 then
            lastCenter = now
            place(r, CENTER)
        end
        status.Text = string.format("Bag %.0f/%g s | Ring %.0f/%g",
            bagTime, resetTime, ringTime, minRingTime)
    end

    if combat and other and not (not onRing and not inside(other.Position)) then
        lockTo(r, other)
        padSince, padRoot = nil, nil

        if (r.Position - other.Position).Magnitude <= distance
            and now - lastAttack >= delayR then
            lastAttack = now
            pressR()
        end
        status.Text = string.format("Combat | Ring %.0f/%g",
            ringTime, minRingTime)
    elseif (combat or bag) and not onRing and other
        and not inside(other.Position) and not frozen then
        local pad = combat and COMBAT_PAD or BAG_PAD
        if padRoot ~= r then
            padRoot, padSince = r, now
        end
        local phase = (now - padSince) % 4
        local p = phase < 3 and pad or (pad - Vector3.new(9, 0, 0))
        place(r, p)
        status.Text = phase < 3 and "Pad" or "Pad offset"
    else
        padSince, padRoot = nil, nil
    end

    if optimizeOn and now >= afterTime then
        updateHUD()
    end
end
