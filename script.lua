-- ============================================================
--  GILGAMESH HUB v3 (авто-JobId, компактный GUI)
-- ============================================================
local FORCE_COMBAT   = false
local FORCE_BAG      = false
local FORCE_OPTIMIZE = false

local PRIVATE_PLACE_ID = 13621938427
local SCRIPT_URL = "https://raw.githubusercontent.com/githubforeva/MyHub/refs/heads/main/script.lua"

local Players = game:GetService("Players")
local UIS = game:GetService("UserInputService")
local CAS = game:GetService("ContextActionService")
local TPS = game:GetService("TeleportService")
local Stats = game:GetService("Stats")
local RunService = game:GetService("RunService")
local Lighting = game:GetService("Lighting")
local player = Players.LocalPlayer
local vim = game:GetService("VirtualInputManager")

local CENTER = Vector3.new(41, 0, 96.5)
local COMBAT_PAD = Vector3.new(18, 0, 109)
local BAG_PAD = Vector3.new(18, 0, 83)

local distance, delayR, freezeTime, resetTime, lockDistance, minRingTime =
      5, 0.05, 10, 30, 3.2, 10
local AFK_INTERVAL, REJOIN_INTERVAL, WATCHDOG_INTERVAL = 180, 1080, 2
local CONFIG_FILE = "gilgamesh_config.json"

local combat, bag, optimizeOn = false, false, false
local lastAFK, lastRejoin, lastTick = os.clock(), os.clock(), os.clock()
local isRejoining, running = false, true
local SAVED_JOB = ""

-- CONFIG
local hasWrite = false
pcall(function() hasWrite = writefile and readfile and isfile end)

local function saveCfg()
    local d = {
        combat=combat, bag=bag, optimize=optimizeOn,
        distance=distance, delayR=delayR, freezeTime=freezeTime,
        resetTime=resetTime, minRingTime=minRingTime,
        AFK_INTERVAL=AFK_INTERVAL, REJOIN_INTERVAL=REJOIN_INTERVAL,
        job = SAVED_JOB,
    }
    if hasWrite then pcall(function()
        writefile(CONFIG_FILE, game:GetService("HttpService"):JSONEncode(d))
    end) else shared.GilgameshConfig = d end
end

local function loadCfg()
    local d
    if hasWrite then pcall(function()
        if isfile(CONFIG_FILE) then
            d = game:GetService("HttpService"):JSONDecode(readfile(CONFIG_FILE))
        end
    end) end
    d = d or shared.GilgameshConfig
    if d then
        combat = d.combat or combat
        bag = d.bag or bag
        optimizeOn = d.optimize or optimizeOn
        distance = d.distance or distance
        delayR = d.delayR or delayR
        freezeTime = d.freezeTime or freezeTime
        resetTime = d.resetTime or resetTime
        minRingTime = d.minRingTime or minRingTime
        AFK_INTERVAL = d.AFK_INTERVAL or AFK_INTERVAL
        REJOIN_INTERVAL = d.REJOIN_INTERVAL or REJOIN_INTERVAL
        SAVED_JOB = d.job or SAVED_JOB
    end
    if FORCE_COMBAT then combat, bag = true, false end
    if FORCE_BAG then combat, bag = false, true end
    if FORCE_OPTIMIZE then optimizeOn = true end
end

-- UTILS
local function char()
    local c = player.Character
    local h = c and c:FindFirstChildOfClass("Humanoid")
    local r = c and c:FindFirstChild("HumanoidRootPart")
    if h and r and h.Health > 0 then return h, r end
end

local function inside(p)
    return p.X >= 24 and p.X <= 58 and p.Z >= 79 and p.Z <= 114
end

local function place(r, p)
    r.CFrame = CFrame.new(p.X, r.Position.Y, p.Z)
    r.AssemblyLinearVelocity = Vector3.zero
    r.AssemblyAngularVelocity = Vector3.zero
end

local function target(root)
    local best, d = nil, math.huge
    for _, p in ipairs(Players:GetPlayers()) do
        if p ~= player and p.Character then
            local h = p.Character:FindFirstChildOfClass("Humanoid")
            local r = p.Character:FindFirstChild("HumanoidRootPart")
            if h and r and h.Health > 0 then
                local n = (r.Position - root.Position).Magnitude
                if n < d then best, d = r, n; if n <= distance then break end end
            end
        end
    end
    return best
end

local function lockTo(root, other)
    local f = other.CFrame.LookVector
    f = Vector3.new(f.X, 0, f.Z)
    if f.Magnitude > 0.001 then f = f.Unit end
    local p = other.Position + f * lockDistance
    local cur = root.Position
    local np = Vector3.new(p.X, cur.Y, p.Z)
    local delta = np - cur
    if delta.Magnitude > 0.01 then
        root.CFrame = root.CFrame:Lerp(CFrame.lookAt(np, other.Position),
            math.clamp(delta.Magnitude * 0.6, 0.25, 1))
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
        local k = math.random() < 0.5 and Enum.KeyCode.A or Enum.KeyCode.D
        vim:SendKeyEvent(true, k, false, game); task.wait(0.05)
        vim:SendKeyEvent(false, k, false, game); task.wait(0.1)
        vim:SendKeyEvent(true, k, false, game); task.wait(0.05)
        vim:SendKeyEvent(false, k, false, game)
    end)
    pcall(function()
        local c = workspace.CurrentCamera
        if c then
            local vp = c.ViewportSize
            vim:SendMouseButtonEvent(vp.X/2 - vp.X*0.1, vp.Y/2, 0, true, game, 1)
            task.wait(0.05)
            vim:SendMouseButtonEvent(vp.X/2 - vp.X*0.1, vp.Y/2, 0, false, game, 1)
        end
    end)
end

local function doRejoin()
    if isRejoining then return end
    isRejoining = true
    saveCfg()
    status.Text = "Rejoining..."

    -- 1. Сохранить скрипт для автозапуска после телепорта
    pcall(function()
        local code = string.format('loadstring(game:HttpGet("%s", true))()', SCRIPT_URL)
        if queue_on_teleport then
            queue_on_teleport(code)
        elseif syn and syn.queue_on_teleport then
            syn.queue_on_teleport(code)
        end
    end)

    local kicked = false
    local function tryKick(reason)
        if kicked then return end
        kicked = true
        pcall(function() player:Kick("Rejoin: " .. tostring(reason)) end)
    end

    -- 2. Попытка вернуться на сохранённый JobId
    local targetJob = SAVED_JOB
    if targetJob ~= "" and targetJob ~= game.JobId then
        local ok = pcall(function()
            TPS:TeleportToPlaceInstance(game.PlaceId, targetJob, player)
        end)
        if ok then return end
    end

    -- 3. Обычный телепорт (на другой сервер этой же игры)
    local ok2 = pcall(function()
        TPS:Teleport(game.PlaceId, player)
    end)
    if ok2 then
        task.delay(2, function()
            if isRejoining then tryKick("teleport timeout") end
        end)
        return
    end

    -- 4. Крайний вариант — Kick, чтобы executor перезашёл
    task.delay(0.5, function()
        tryKick("fallback kick")
    end)
end
-- OPTIMIZE
local optList, optConn = {}, nil
local OPT = {
    ParticleEmitter=true,Trail=true,Beam=true,Fire=true,Smoke=true,
    Sparkles=true,Explosion=true,Highlight=true,BillboardGui=true,
    SurfaceGui=true,Decal=true,Texture=true,SurfaceAppearance=true,
    Sky=true,Atmosphere=true,Clouds=true,BloomEffect=true,BlurEffect=true,
    SunRaysEffect=true,DepthOfFieldEffect=true,ColorCorrectionEffect=true,
}

local function isOurGui(i)
    local p = i
    while p do if p == gui then return true end; p = p.Parent end
    return false
end

local function optObj(d)
    if optList[d] then return end
    local cls = d.ClassName
    if not OPT[cls] or isOurGui(d) then return end
    local old = {}
    pcall(function()
        if cls == "Explosion" or cls == "SurfaceAppearance" then
            d:Destroy(); old = nil
        elseif cls == "Decal" or cls == "Texture" then
            old.Transparency = d.Transparency; d.Transparency = 1
        elseif cls == "Sky" then
            for _, k in ipairs({"SkyboxBk","SkyboxDn","SkyboxFt","SkyboxLf","SkyboxRt","SkyboxUp"}) do
                old[k] = d[k]; d[k] = ""
            end
        elseif cls == "Atmosphere" then old.Density = d.Density; d.Density = 0
        elseif d:IsA("PostEffect") or d:IsA("BillboardGui") or d:IsA("SurfaceGui")
            or d:IsA("ParticleEmitter") or d:IsA("Trail") or d:IsA("Beam")
            or d:IsA("Fire") or d:IsA("Smoke") or d:IsA("Sparkles")
            or d:IsA("Highlight") or d:IsA("Clouds") then
            old.Enabled = d.Enabled; d.Enabled = false
        end
    end)
    if old and next(old) then optList[d] = old end
end

local function optScan()
    if not optimizeOn then return end
    for _, d in ipairs(workspace:GetDescendants()) do optObj(d) end
    for _, d in ipairs(Lighting:GetDescendants()) do optObj(d) end
end

local function optOn()
    if optimizeOn then return end
    optimizeOn = true
    pcall(function() Lighting.GlobalShadows = false end)
    optScan()
    optConn = optConn or workspace.DescendantAdded:Connect(function(d)
        if optimizeOn then task.defer(function() optObj(d) end) end
    end)
end

local function optOff()
    optimizeOn = false
    pcall(function() Lighting.GlobalShadows = true end)
    for d, old in pairs(optList) do
        if d and d.Parent then pcall(function()
            for k, v in pairs(old) do d[k] = v end
        end) end
    end
    optList = {}
    if optConn then optConn:Disconnect(); optConn = nil end
end

-- HUD
local hudGui = Instance.new("ScreenGui")
hudGui.Name = "GilHUD"; hudGui.ResetOnSpawn = false
hudGui.Parent = player:WaitForChild("PlayerGui")

local hud = Instance.new("Frame")
hud.Size = UDim2.fromOffset(180, 52)
hud.Position = UDim2.new(0.5, -90, 0, 8)
hud.BackgroundColor3 = Color3.fromRGB(8, 8, 10)
hud.BackgroundTransparency = 0.2
hud.BorderSizePixel = 0
hud.Visible = false
hud.Parent = hudGui
Instance.new("UICorner", hud).CornerRadius = UDim.new(0, 8)

local hudL = Instance.new("TextLabel")
hudL.Size = UDim2.new(1, -10, 1, -10)
hudL.Position = UDim2.fromOffset(5, 5)
hudL.BackgroundTransparency = 1
hudL.TextColor3 = Color3.fromRGB(230, 230, 235)
hudL.Font = Enum.Font.GothamMedium
hudL.TextSize = 10
hudL.TextXAlignment = Enum.TextXAlignment.Left
hudL.TextYAlignment = Enum.TextYAlignment.Top
hudL.Text = "Ping: —\nFPS: —"
hudL.Parent = hud

local fpsCount, fpsTime, fpsVal = 0, 0, 0
RunService.RenderStepped:Connect(function(dt)
    fpsCount = fpsCount + 1; fpsTime = fpsTime + dt
    if fpsTime >= 1 then fpsVal = fpsCount/fpsTime; fpsCount, fpsTime = 0, 0 end
end)

local function getPing()
    local ok, v = pcall(function() return Stats.Network.ServerStatsItem["Data Ping"]:GetValue() end)
    return ok and v or 0
end

local beforePing, beforeFPS, afterTime = nil, nil, 0

local function updHUD()
    if not optimizeOn then return end
    local p, f = getPing(), fpsVal
    if beforePing and beforeFPS then
        hudL.Text = string.format("Ping: %.0f (было %.0f)\nFPS: %.0f (было %.0f)",
            p, beforePing, f, beforeFPS)
    else
        hudL.Text = string.format("Ping: %.0f\nFPS: %.0f", p, f)
    end
end

loadCfg()

-- GUI
local gui = Instance.new("ScreenGui")
gui.Name = "GilgameshHub"; gui.ResetOnSpawn = false
gui.Parent = player:WaitForChild("PlayerGui")

local main = Instance.new("Frame")
main.Size = UDim2.fromOffset(190, 34)
main.Position = UDim2.new(0, 16, 0.25, 0)
main.BackgroundColor3 = Color3.fromRGB(6, 6, 8)
main.BorderSizePixel = 0
main.Active = true
main.Parent = gui
Instance.new("UICorner", main).CornerRadius = UDim.new(0, 10)

local stroke = Instance.new("UIStroke", main)
stroke.Color = Color3.fromRGB(50, 50, 60)
stroke.Thickness = 1

local head = Instance.new("Frame")
head.Size = UDim2.new(1, 0, 0, 34)
head.BackgroundTransparency = 1
head.Active = true
head.Parent = main

local logo = Instance.new("TextLabel")
logo.Size = UDim2.fromOffset(24, 24)
logo.Position = UDim2.fromOffset(6, 5)
logo.BackgroundColor3 = Color3.fromRGB(20, 20, 28)
logo.BorderSizePixel = 0
logo.Text = "D"
logo.TextColor3 = Color3.fromRGB(90, 160, 255)
logo.Font = Enum.Font.GothamBold
logo.TextSize = 14
logo.Parent = head
Instance.new("UICorner", logo).CornerRadius = UDim.new(0, 6)

local title = Instance.new("TextLabel")
title.Size = UDim2.fromOffset(110, 24)
title.Position = UDim2.fromOffset(36, 5)
title.BackgroundTransparency = 1
title.Text = "GILGAMESH"
title.TextColor3 = Color3.fromRGB(210, 210, 220)
title.Font = Enum.Font.GothamBold
title.TextSize = 10
title.TextXAlignment = Enum.TextXAlignment.Left
title.Parent = head
local body = Instance.new("Frame")
body.Position = UDim2.fromOffset(6, 34)
body.Size = UDim2.new(1, -12, 0, 0)
body.BackgroundTransparency = 1
body.Parent = main

local GREEN = Color3.fromRGB(28, 110, 80)
local RED = Color3.fromRGB(70, 40, 50)
local BLUE = Color3.fromRGB(25, 60, 120)
local DARK = Color3.fromRGB(18, 18, 24)

local function mkBtn(txt, h, col)
    local b = Instance.new("TextButton")
    b.Size = UDim2.new(1, 0, 0, h or 22)
    b.BackgroundColor3 = col or DARK
    b.BorderSizePixel = 0
    b.Text = txt
    b.TextColor3 = Color3.fromRGB(220, 220, 230)
    b.Font = Enum.Font.GothamMedium
    b.TextSize = 9
    b.TextTruncate = Enum.TextTruncate.AtEnd
    b.Parent = body
    Instance.new("UICorner", b).CornerRadius = UDim.new(0, 5)
    b.Activated:Connect(function()
        local orig = b.BackgroundColor3
        b.BackgroundColor3 = Color3.fromRGB(90, 90, 110)
        task.delay(0.08, function() if b and b.Parent then b.BackgroundColor3 = orig end end)
    end)
    return b
end

local tabRow = Instance.new("Frame")
tabRow.Size = UDim2.new(1, 0, 0, 22)
tabRow.BackgroundTransparency = 1
tabRow.Parent = body

local function mkTab(txt, x)
    local t = Instance.new("TextButton")
    t.Size = UDim2.fromOffset(58, 22)
    t.Position = UDim2.fromOffset(x, 0)
    t.BackgroundColor3 = Color3.fromRGB(25, 25, 32)
    t.BorderSizePixel = 0
    t.Text = txt
    t.TextColor3 = Color3.fromRGB(200, 200, 210)
    t.Font = Enum.Font.GothamMedium
    t.TextSize = 9
    t.Parent = tabRow
    Instance.new("UICorner", t).CornerRadius = UDim.new(0, 5)
    return t
end

local tab1 = mkTab("MAIN", 0)
local tab2 = mkTab("CFG", 62)
local tab3 = mkTab("OPT", 124)

local page1 = Instance.new("Frame")
page1.Size = UDim2.new(1, 0, 0, 0); page1.Position = UDim2.fromOffset(0, 26)
page1.BackgroundTransparency = 1; page1.Parent = body

local page2 = Instance.new("Frame")
page2.Size = UDim2.new(1, 0, 0, 0); page2.Position = UDim2.fromOffset(0, 26)
page2.BackgroundTransparency = 1; page2.Visible = false; page2.Parent = body

local page3 = Instance.new("Frame")
page3.Size = UDim2.new(1, 0, 0, 0); page3.Position = UDim2.fromOffset(0, 26)
page3.BackgroundTransparency = 1; page3.Visible = false; page3.Parent = body

local function field(parent, label, val, y, minv, maxv, setter)
    local l = Instance.new("TextLabel")
    l.Size = UDim2.fromOffset(95, 18); l.Position = UDim2.fromOffset(0, y)
    l.BackgroundTransparency = 1; l.Text = label
    l.TextColor3 = Color3.fromRGB(150, 150, 165)
    l.Font = Enum.Font.GothamMedium; l.TextSize = 8
    l.TextXAlignment = Enum.TextXAlignment.Left; l.Parent = parent

    local b = Instance.new("TextBox")
    b.Size = UDim2.fromOffset(58, 18); b.Position = UDim2.fromOffset(100, y)
    b.BackgroundColor3 = DARK; b.BorderSizePixel = 0
    b.Text = tostring(val); b.TextColor3 = Color3.fromRGB(230, 230, 240)
    b.Font = Enum.Font.GothamMedium; b.TextSize = 8
    b.ClearTextOnFocus = false; b.Parent = parent
    Instance.new("UICorner", b).CornerRadius = UDim.new(0, 4)

    b.FocusLost:Connect(function()
        local n = tonumber(b.Text)
        if n and n == n then setter(math.clamp(n, minv, maxv)); saveCfg() end
        b.Text = tostring(val)
    end)
    return b
end

local cb = mkBtn("COMBAT: OFF", 22, RED); cb.Parent = page1; cb.Position = UDim2.fromOffset(0, 0)
local bb = mkBtn("PUNCHING BAG: OFF", 22, RED); bb.Parent = page1; bb.Position = UDim2.fromOffset(0, 26)
local rj = mkBtn("REJOIN NOW", 22, BLUE); rj.Parent = page1; rj.Position = UDim2.fromOffset(0, 52)
local status = Instance.new("TextLabel")
status.Size = UDim2.fromOffset(170, 14); status.Position = UDim2.fromOffset(0, 78)
status.BackgroundTransparency = 1; status.Text = "Ready"
status.TextColor3 = Color3.fromRGB(140, 140, 155)
status.Font = Enum.Font.GothamMedium; status.TextSize = 8; status.Parent = page1
page1.Size = UDim2.fromOffset(180, 94)

field(page2, "Distance", distance, 0, 0.5, 30, function(v) distance = v end)
field(page2, "Delay R", delayR, 20, 0.01, 30, function(v) delayR = v end)
field(page2, "Freeze", freezeTime, 40, 0, 60, function(v) freezeTime = v end)
field(page2, "Bag reset", resetTime, 60, 1, 3600, function(v) resetTime = v end)
field(page2, "Min ring", minRingTime, 80, 0, 300, function(v) minRingTime = v end)
field(page2, "AFK", AFK_INTERVAL, 100, 30, 3600, function(v) AFK_INTERVAL = v end)
field(page2, "Rejoin", REJOIN_INTERVAL, 120, 60, 7200, function(v) REJOIN_INTERVAL = v end)
page2.Size = UDim2.fromOffset(180, 140)

local optBtn = mkBtn("SLEEP OPTIMIZE: OFF", 22, RED); optBtn.Parent = page3; optBtn.Position = UDim2.fromOffset(0, 0)
page3.Size = UDim2.fromOffset(180, 26)

local function showPage(n)
    page1.Visible = n == 1; page2.Visible = n == 2; page3.Visible = n == 3
    local h = (n == 1 and 94) or (n == 2 and 140) or 26
    main.Size = UDim2.fromOffset(190, 34 + 26 + h + 8)
end
tab1.Activated:Connect(function() showPage(1) end)
tab2.Activated:Connect(function() showPage(2) end)
tab3.Activated:Connect(function() showPage(3) end)

local function paint(b, name, on)
    b.Text = name .. (on and ": ON" or ": OFF")
    b.BackgroundColor3 = on and GREEN or RED
end

local frozen, oldAnchor, untilTime = nil, false, 0
local function release()
    if frozen and frozen.Parent then frozen.Anchored = oldAnchor end
    frozen, untilTime = nil, 0
end
local wasInside = false

cb.Activated:Connect(function()
    combat = not combat
    if combat and bag then bag = false; release(); paint(bb, "PUNCHING BAG", false) end
    paint(cb, "COMBAT", combat); saveCfg()
end)
bb.Activated:Connect(function()
    bag = not bag
    if bag and combat then combat = false; paint(cb, "COMBAT", false) end
    if not bag then release() end
    paint(bb, "PUNCHING BAG", bag); saveCfg()
end)
optBtn.Activated:Connect(function()
    if optimizeOn then optOff() else optOn() end
    paint(optBtn, "SLEEP OPTIMIZE", optimizeOn); saveCfg()
end)
rj.Activated:Connect(function() doRejoin() end)

local drag, start, origin
head.InputBegan:Connect(function(i)
    if i.UserInputType == Enum.UserInputType.Touch or i.UserInputType == Enum.UserInputType.MouseButton1 then
        drag, start, origin = i, i.Position, main.Position
    end
end)
UIS.InputChanged:Connect(function(i)
    if drag and (i == drag or (drag.UserInputType == Enum.UserInputType.MouseButton1
        and i.UserInputType == Enum.UserInputType.MouseMovement)) then
        local d = i.Position - start
        main.Position = UDim2.new(origin.X.Scale, origin.X.Offset + d.X, origin.Y.Scale, origin.Y.Offset + d.Y)
    end
end)
UIS.InputEnded:Connect(function(i) if i == drag then drag = nil end end)

paint(cb, "COMBAT", combat)
paint(bb, "PUNCHING BAG", bag)
paint(optBtn, "SLEEP OPTIMIZE", optimizeOn)
if optimizeOn then optOn() end
showPage(1)

local function clearLocks()
    pcall(function() CAS:UnbindAction("Movement") end)
    pcall(function() CAS:UnbindAction("Jump") end)
    local ctrl = player:FindFirstChild("PlayerScripts") and player.PlayerScripts:FindFirstChild("PlayerModule")
    if ctrl then
        local mod = require(ctrl)
        pcall(function()
            local c = mod:GetControls()
            if c then
                c:Enable()
                if c.SetIsJumpEnabled then c:SetIsJumpEnabled(true) end
                if c.SetIsMoveEnabled then c:SetIsMoveEnabled(true) end
            end
        end)
    end
end
clearLocks()

local lastAttack, lastUnlock = 0, 0
local function tryUnlock(now)
    if now - lastUnlock >= 0.5 then
        lastUnlock = now; clearLocks()
        local h = char(); if h then h:Move(Vector3.zero, false) end
    end
end

task.spawn(function()
    local lastJobSave = os.clock()
    while running do
        task.wait(1)
        local now = os.clock()
        if now - lastAFK >= AFK_INTERVAL then lastAFK = now; doAFK() end
        if now - lastRejoin >= REJOIN_INTERVAL then lastRejoin = now; doRejoin() end
        if now - lastJobSave >= 30 then
            lastJobSave = now
            SAVED_JOB = game.JobId
            saveCfg()
        end
    end
end)

local padSince, padRoot, lastCenter, ringTime, bagTime = nil, nil, 0, 0, 0
local last, lastActivity, afkUntil, afkStep = os.clock(), os.clock(), 0, 0
local dirs = {Vector3.new(1,0,0), Vector3.new(-1,0,0), Vector3.new(0,0,1), Vector3.new(0,0,-1)}

local function reset(h)
    release(); ringTime, bagTime = 0, 0; padSince, padRoot = nil, nil; h.Health = 0
end

while running do
    lastTick = os.clock()
    task.wait()
    local now = os.clock()
    local dt = math.min(now - last, 0.2)
    last = now

    local h, r = char()
    if not r then release(); ringTime, bagTime = 0, 0; padSince, padRoot = nil, nil; lastActivity, afkUntil = now, 0; continue end

    if combat or bag then tryUnlock(now) end
    local onRing = inside(r.Position)
    local other = target(r)
    ringTime = (combat or bag) and (onRing and (ringTime + dt) or 0) or 0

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
            lastCenter = now; place(r, CENTER)
        end
        status.Text = string.format("Bag %.0f/%g | Ring %.0f/%g", bagTime, resetTime, ringTime, minRingTime)
    end

    if combat and other and not (not onRing and not inside(other.Position)) then
        lockTo(r, other); padSince, padRoot = nil, nil
        if (r.Position - other.Position).Magnitude <= distance and now - lastAttack >= delayR then
            lastAttack = now; pressR()
        end
        status.Text = string.format("Combat | Ring %.0f/%g", ringTime, minRingTime)
    elseif (combat or bag) and not onRing and other and not inside(other.Position) and not frozen then
        local pad = combat and COMBAT_PAD or BAG_PAD
        if padRoot ~= r then padRoot, padSince = r, now end
        local phase = (now - padSince) % 4
        local p = phase < 3 and pad or (pad - Vector3.new(9, 0, 0))
        place(r, p)
        status.Text = phase < 3 and "Pad" or "Pad offset"
    else
        padSince, padRoot = nil, nil
    end

    if optimizeOn and now >= afterTime then updHUD() end
end
