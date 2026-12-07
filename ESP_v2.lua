--[[
    ESP v2 | Players + NPCs
    Pure Roblox API (no Drawing library). Boxes, text, health, tracers and skeletons
    are ScreenGui frames projected from world space every RenderStepped.
    Menu: draggable, tabbed, config save/load (writefile/readfile when available).
    RightShift toggles the menu.
]]

--// Unload previous instance
local env = (typeof(getgenv) == "function" and getgenv()) or _G
if env.ESP_UNLOAD then pcall(env.ESP_UNLOAD) end

--// Services
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local TweenService = game:GetService("TweenService")
local HttpService = game:GetService("HttpService")
local CoreGui = game:GetService("CoreGui")
local Workspace = game:GetService("Workspace")

local LocalPlayer = Players.LocalPlayer
local CONFIG_FILE = "ESP_Config.json"
local MB1 = Enum.UserInputType.MouseButton1
local TOUCH = Enum.UserInputType.Touch
local MOUSE_MOVE = Enum.UserInputType.MouseMovement

--// Config
local Config = {
    Enabled = true,
    MenuKey = Enum.KeyCode.RightShift,
    MaxDistance = 1500,
    TextSize = 13,
    BoxThickness = 1.5,
    FillTransparency = 0.75,
    RefreshRate = 0.5,

    Players = {
        Enabled = true,
        Box = true,
        BoxStyle = "Corner",
        Name = true,
        Distance = true,
        Health = true,
        HealthText = false,
        Skeleton = false,
        Tracer = false,
        TracerOrigin = "Bottom",
        TeamCheck = false,
        UseTeamColor = false,
        Rainbow = false,
        Color = Color3.fromRGB(255, 70, 70),
    },
    NPCs = {
        Enabled = true,
        Box = true,
        BoxStyle = "Corner",
        Name = true,
        Distance = true,
        Health = true,
        HealthText = false,
        Skeleton = false,
        Tracer = false,
        TracerOrigin = "Bottom",
        Rainbow = false,
        Color = Color3.fromRGB(255, 200, 60),
    },
}

--// Theme / palette
local Theme = {
    Background = Color3.fromRGB(18, 18, 24),
    Panel = Color3.fromRGB(28, 28, 37),
    Element = Color3.fromRGB(36, 36, 47),
    Accent = Color3.fromRGB(0, 170, 255),
    Text = Color3.fromRGB(235, 235, 240),
    SubText = Color3.fromRGB(150, 150, 165),
    Off = Color3.fromRGB(62, 62, 76),
}

local Palette = {
    { "Red", Color3.fromRGB(255, 70, 70) },
    { "Orange", Color3.fromRGB(255, 150, 50) },
    { "Yellow", Color3.fromRGB(255, 220, 60) },
    { "Green", Color3.fromRGB(70, 255, 120) },
    { "Cyan", Color3.fromRGB(60, 220, 255) },
    { "Blue", Color3.fromRGB(70, 120, 255) },
    { "Purple", Color3.fromRGB(170, 90, 255) },
    { "Pink", Color3.fromRGB(255, 90, 190) },
    { "White", Color3.fromRGB(255, 255, 255) },
}
local PaletteColors, PaletteNames = {}, {}
for i, p in ipairs(Palette) do
    PaletteNames[i] = p[1]
    PaletteColors[i] = p[2]
end

--// Skeleton bone pairs
local R15_BONES = {
    { "Head", "UpperTorso" }, { "UpperTorso", "LowerTorso" },
    { "UpperTorso", "LeftUpperArm" }, { "LeftUpperArm", "LeftLowerArm" }, { "LeftLowerArm", "LeftHand" },
    { "UpperTorso", "RightUpperArm" }, { "RightUpperArm", "RightLowerArm" }, { "RightLowerArm", "RightHand" },
    { "LowerTorso", "LeftUpperLeg" }, { "LeftUpperLeg", "LeftLowerLeg" }, { "LeftLowerLeg", "LeftFoot" },
    { "LowerTorso", "RightUpperLeg" }, { "RightUpperLeg", "RightLowerLeg" }, { "RightLowerLeg", "RightFoot" },
}
local R6_BONES = {
    { "Head", "Torso" }, { "Torso", "Left Arm" }, { "Torso", "Right Arm" },
    { "Torso", "Left Leg" }, { "Torso", "Right Leg" },
}

--// Utility
local function make(class, props, parent)
    local inst = Instance.new(class)
    for k, v in pairs(props or {}) do
        inst[k] = v
    end
    if parent then inst.Parent = parent end
    return inst
end

local Connections = {}
local function track(conn)
    table.insert(Connections, conn)
    return conn
end

local Refreshers = {}   -- menu controls re-sync from Config after a load
local Targets = {}      -- [Model] = entry

local function getGuiParent()
    local ok, hui = pcall(function()
        return typeof(gethui) == "function" and gethui() or nil
    end)
    if ok and typeof(hui) == "Instance" then return hui end
    local ok2, core = pcall(function() return CoreGui end)
    if ok2 and typeof(core) == "Instance" then return core end
    return LocalPlayer:WaitForChild("PlayerGui")
end

local GuiParent = getGuiParent()
local ESPGui = make("ScreenGui", {
    Name = "ESPOverlay", ResetOnSpawn = false, IgnoreGuiInset = true, DisplayOrder = 900,
}, GuiParent)
local MenuGui = make("ScreenGui", {
    Name = "ESPMenu", ResetOnSpawn = false, DisplayOrder = 1000,
}, GuiParent)

--// ESP target lifecycle
local function destroyTarget(model)
    local e = Targets[model]
    if e then
        e.Container:Destroy()
        Targets[model] = nil
    end
end

local function newTarget(model, hum, root, category, player)
    local container = make("Frame", {
        Name = "ESP", Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, BorderSizePixel = 0,
    }, ESPGui)

    local box = make("Frame", {
        Name = "Box", BackgroundTransparency = 1, BorderSizePixel = 0, Visible = false,
    }, container)
    local fill = make("Frame", {
        Name = "Fill", Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, BorderSizePixel = 0,
    }, box)
    local stroke = make("UIStroke", {
        Thickness = 1, Enabled = false, ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
    }, box)

    local lines = {}
    for i = 1, 8 do
        lines[i] = make("Frame", {
            BackgroundColor3 = Color3.new(1, 1, 1), BorderSizePixel = 0, Visible = false,
        }, box)
    end

    local function makeLabel(font, anchorY)
        return make("TextLabel", {
            AnchorPoint = Vector2.new(0.5, anchorY),
            Size = UDim2.fromOffset(240, 16),
            BackgroundTransparency = 1,
            Font = font,
            TextSize = Config.TextSize,
            TextColor3 = Color3.new(1, 1, 1),
            TextStrokeTransparency = 0.3,
            TextStrokeColor3 = Color3.new(0, 0, 0),
            Text = "",
            Visible = false,
        }, container)
    end

    local hpBg = make("Frame", {
        BackgroundColor3 = Color3.new(0, 0, 0), BackgroundTransparency = 0.3,
        BorderSizePixel = 0, Visible = false,
    }, container)
    local hpFill = make("Frame", {
        BackgroundColor3 = Color3.new(0, 1, 0), BorderSizePixel = 0,
    }, hpBg)

    local tracer = make("Frame", {
        AnchorPoint = Vector2.new(0.5, 0.5), BackgroundColor3 = Color3.new(1, 1, 1),
        BorderSizePixel = 0, Visible = false,
    }, container)

    local bones = {}
    for i = 1, 14 do
        bones[i] = make("Frame", {
            AnchorPoint = Vector2.new(0.5, 0.5), BackgroundColor3 = Color3.new(1, 1, 1),
            BorderSizePixel = 0, Visible = false,
        }, container)
    end

    return {
        Model = model, Humanoid = hum, Root = root, Category = category, Player = player,
        Container = container, Box = box, Fill = fill, Stroke = stroke, Lines = lines,
        Name = makeLabel(Enum.Font.GothamBold, 1), Bottom = makeLabel(Enum.Font.Gotham, 0),
        HPBg = hpBg, HPFill = hpFill, Tracer = tracer, Bones = bones,
    }
end

local function hideTarget(e)
    e.Box.Visible = false
    e.Name.Visible = false
    e.Bottom.Visible = false
    e.HPBg.Visible = false
    e.Tracer.Visible = false
    for _, bone in ipairs(e.Bones) do bone.Visible = false end
end

-- Positions a line segment between two screen points. Returns false if too short.
local function drawSegment(f, ax, ay, bx, by, thick, color)
    local dx, dy = bx - ax, by - ay
    local len = math.sqrt(dx * dx + dy * dy)
    if len < 1 then return false end
    f.Position = UDim2.fromOffset((ax + bx) / 2, (ay + by) / 2)
    f.Size = UDim2.fromOffset(len, thick)
    f.Rotation = math.deg(math.atan2(dy, dx))
    f.BackgroundColor3 = color
    return true
end

-- Projects the model's bounding box to screen space. Returns nil if any corner is behind the camera.
local function getScreenBox(model, cam)
    local ok, cf, size = pcall(model.GetBoundingBox, model)
    if not ok then return nil end
    local half = size * 0.5
    local minX, minY, maxX, maxY = math.huge, math.huge, -math.huge, -math.huge
    for _, sx in ipairs({ -1, 1 }) do
        for _, sy in ipairs({ -1, 1 }) do
            for _, sz in ipairs({ -1, 1 }) do
                local v = cam:WorldToViewportPoint(cf * Vector3.new(half.X * sx, half.Y * sy, half.Z * sz))
                if v.Z <= 0 then return nil end
                minX = math.min(minX, v.X); maxX = math.max(maxX, v.X)
                minY = math.min(minY, v.Y); maxY = math.max(maxY, v.Y)
            end
        end
    end
    return minX, minY, maxX, maxY
end

local function updateTarget(e, cam)
    local cfg = Config[e.Category]
    local model, hum, root = e.Model, e.Humanoid, e.Root

    if not (Config.Enabled and cfg.Enabled) or not model.Parent or not root.Parent or hum.Health <= 0 then
        hideTarget(e)
        return
    end
    if cfg.TeamCheck and e.Player and LocalPlayer.Team and e.Player.Team == LocalPlayer.Team then
        hideTarget(e)
        return
    end

    local dist = (root.Position - cam.CFrame.Position).Magnitude
    if dist > Config.MaxDistance then
        hideTarget(e)
        return
    end

    local minX, minY, maxX, maxY = getScreenBox(model, cam)
    if not minX then
        hideTarget(e)
        return
    end

    local x0, y0 = math.floor(minX), math.floor(minY)
    local w = math.max(math.floor(maxX - minX), 2)
    local h = math.max(math.floor(maxY - minY), 2)
    local x1, y1 = x0 + w, y0 + h
    local cx = math.floor(x0 + w / 2)
    local t = math.max(1, math.floor(Config.BoxThickness + 0.5))

    local color = cfg.Color
    if cfg.Rainbow then
        color = Color3.fromHSV((os.clock() * 0.25) % 1, 0.8, 1)
    elseif cfg.UseTeamColor and e.Player and e.Player.Team then
        color = e.Player.TeamColor.Color
    end

    --// Box
    e.Box.Visible = cfg.Box
    if cfg.Box then
        local useCorner = cfg.BoxStyle == "Corner"
        local cl = math.max(4, math.floor(math.min(w, h) * 0.25))
        e.Box.Position = UDim2.fromOffset(x0, y0)
        e.Box.Size = UDim2.fromOffset(w, h)
        e.Stroke.Enabled = not useCorner
        e.Stroke.Color = color
        e.Stroke.Thickness = t
        e.Fill.BackgroundColor3 = color
        e.Fill.BackgroundTransparency = (cfg.BoxStyle == "Filled") and Config.FillTransparency or 1

        local geo = {
            { 0, 0, cl, t }, { 0, 0, t, cl },
            { w - cl, 0, cl, t }, { w - t, 0, t, cl },
            { 0, h - t, cl, t }, { 0, h - cl, t, cl },
            { w - cl, h - t, cl, t }, { w - t, h - cl, t, cl },
        }
        for i, line in ipairs(e.Lines) do
            local g = geo[i]
            line.Visible = useCorner
            line.BackgroundColor3 = color
            line.Position = UDim2.fromOffset(g[1], g[2])
            line.Size = UDim2.fromOffset(g[3], g[4])
        end
    end

    --// Health bar
    e.HPBg.Visible = cfg.Health
    if cfg.Health then
        local pct = math.clamp(hum.Health / math.max(hum.MaxHealth, 1), 0, 1)
        e.HPBg.Position = UDim2.fromOffset(x0 - 6, y0)
        e.HPBg.Size = UDim2.fromOffset(3, h)
        e.HPFill.Position = UDim2.new(0, 0, 1 - pct, 0)
        e.HPFill.Size = UDim2.new(1, 0, pct, 0)
        e.HPFill.BackgroundColor3 = Color3.fromHSV(pct * 0.33, 1, 1)
    end

    --// Name
    e.Name.Visible = cfg.Name
    if cfg.Name then
        e.Name.Text = e.Player and e.Player.Name or model.Name
        e.Name.TextSize = Config.TextSize
        e.Name.TextColor3 = color
        e.Name.Position = UDim2.fromOffset(cx, y0 - 2)
    end

    --// Bottom text (distance / HP text)
    local parts = {}
    if cfg.Distance then
        table.insert(parts, string.format("%dm", math.floor(dist + 0.5)))
    end
    if cfg.HealthText then
        table.insert(parts, string.format("%d/%d", math.floor(hum.Health + 0.5), math.floor(hum.MaxHealth + 0.5)))
    end
    e.Bottom.Visible = #parts > 0
    if #parts > 0 then
        e.Bottom.Text = table.concat(parts, " | ")
        e.Bottom.TextSize = Config.TextSize - 1
        e.Bottom.Position = UDim2.fromOffset(cx, y1 + 2)
    end

    --// Skeleton
    if cfg.Skeleton then
        local rig = (hum.RigType == Enum.HumanoidRigType.R15) and R15_BONES or R6_BONES
        for i, bone in ipairs(e.Bones) do
            local pair = rig[i]
            local visible = false
            if pair then
                local a, b = model:FindFirstChild(pair[1]), model:FindFirstChild(pair[2])
                if a and b and a:IsA("BasePart") and b:IsA("BasePart") then
                    local pa = cam:WorldToViewportPoint(a.Position)
                    local pb = cam:WorldToViewportPoint(b.Position)
                    if pa.Z > 0 and pb.Z > 0 then
                        visible = drawSegment(bone, pa.X, pa.Y, pb.X, pb.Y, 1, color)
                    end
                end
            end
            bone.Visible = visible
        end
    else
        for _, bone in ipairs(e.Bones) do bone.Visible = false end
    end

    --// Tracer
    e.Tracer.Visible = false
    if cfg.Tracer then
        local vs = cam.ViewportSize
        local ox = vs.X / 2
        local oy = (cfg.TracerOrigin == "Center") and vs.Y / 2 or vs.Y
        e.Tracer.Visible = drawSegment(e.Tracer, ox, oy, cx, y1, t, color)
    end
end

local function scanTargets()
    local seen = {}
    local localChar = LocalPlayer.Character

    for _, plr in ipairs(Players:GetPlayers()) do
        if plr ~= LocalPlayer then
            local char = plr.Character
            local hum = char and char:FindFirstChildOfClass("Humanoid")
            local root = char and char:FindFirstChild("HumanoidRootPart")
            if hum and root then
                seen[char] = true
                if not Targets[char] then
                    Targets[char] = newTarget(char, hum, root, "Players", plr)
                end
            end
        end
    end

    for _, obj in ipairs(Workspace:GetDescendants()) do
        if obj:IsA("Humanoid") then
            local model = obj.Parent
            if model and model:IsA("Model") and model ~= localChar
                and not seen[model] and not Players:GetPlayerFromCharacter(model) then
                local root = model:FindFirstChild("HumanoidRootPart") or model.PrimaryPart
                if root and root:IsA("BasePart") then
                    seen[model] = true
                    if not Targets[model] then
                        Targets[model] = newTarget(model, obj, root, "NPCs", nil)
                    end
                end
            end
        end
    end

    for model in pairs(Targets) do
        if not seen[model] then destroyTarget(model) end
    end
end

--// Menu construction helpers
local function makeRow(page, height)
    local row = make("Frame", {
        Size = UDim2.new(1, -6, 0, height or 30), BackgroundColor3 = Theme.Panel, BorderSizePixel = 0,
    }, page)
    make("UICorner", { CornerRadius = UDim.new(0, 6) }, row)
    return row
end

local function makeRowLabel(row, text)
    return make("TextLabel", {
        Size = UDim2.new(1, -150, 1, 0), Position = UDim2.fromOffset(10, 0),
        BackgroundTransparency = 1, Text = text, TextColor3 = Theme.Text,
        Font = Enum.Font.Gotham, TextSize = 13, TextXAlignment = Enum.TextXAlignment.Left,
    }, row)
end

local function addToggle(page, label, tbl, key)
    local row = makeRow(page)
    makeRowLabel(row, label)
    local pill = make("Frame", {
        Size = UDim2.fromOffset(40, 20), Position = UDim2.new(1, -50, 0.5, -10),
        BackgroundColor3 = Theme.Off, BorderSizePixel = 0,
    }, row)
    make("UICorner", { CornerRadius = UDim.new(1, 0) }, pill)
    local knob = make("Frame", {
        Size = UDim2.fromOffset(16, 16), Position = UDim2.fromOffset(2, 2),
        BackgroundColor3 = Color3.new(1, 1, 1), BorderSizePixel = 0,
    }, pill)
    make("UICorner", { CornerRadius = UDim.new(1, 0) }, knob)
    local hit = make("TextButton", {
        Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Text = "", AutoButtonColor = false,
    }, row)

    local function refresh(instant)
        local on = tbl[key] and true or false
        local info = TweenInfo.new(instant and 0 or 0.15, Enum.EasingStyle.Quad)
        TweenService:Create(pill, info, { BackgroundColor3 = on and Theme.Accent or Theme.Off }):Play()
        TweenService:Create(knob, info, {
            Position = on and UDim2.fromOffset(22, 2) or UDim2.fromOffset(2, 2),
        }):Play()
    end

    hit.Activated:Connect(function()
        tbl[key] = not tbl[key]
        refresh()
    end)
    table.insert(Refreshers, refresh)
    refresh(true)
end

local function addCycle(page, label, tbl, key, values, names)
    local row = makeRow(page)
    makeRowLabel(row, label)
    local btn = make("TextButton", {
        Size = UDim2.fromOffset(120, 22), Position = UDim2.new(1, -130, 0.5, -11),
        BackgroundColor3 = Theme.Element, BorderSizePixel = 0,
        Font = Enum.Font.GothamMedium, TextSize = 12, AutoButtonColor = true,
    }, row)
    make("UICorner", { CornerRadius = UDim.new(0, 5) }, btn)

    local function indexOf(v)
        for i, x in ipairs(values) do
            if x == v then return i end
        end
        return 1
    end
    local function refresh()
        local v = tbl[key]
        local i = indexOf(v)
        btn.Text = names and names[i] or tostring(v)
        btn.TextColor3 = (typeof(v) == "Color3") and v or Theme.Accent
    end

    btn.Activated:Connect(function()
        local i = indexOf(tbl[key]) % #values + 1
        tbl[key] = values[i]
        refresh()
    end)
    table.insert(Refreshers, refresh)
    refresh()
end

local function addSlider(page, label, tbl, key, min, max, step, decimals)
    local row = makeRow(page, 44)
    make("TextLabel", {
        Size = UDim2.new(1, -90, 0, 18), Position = UDim2.fromOffset(10, 4),
        BackgroundTransparency = 1, Text = label, TextColor3 = Theme.Text,
        Font = Enum.Font.Gotham, TextSize = 13, TextXAlignment = Enum.TextXAlignment.Left,
    }, row)
    local valueLbl = make("TextLabel", {
        Size = UDim2.new(0, 80, 0, 18), Position = UDim2.new(1, -90, 0, 4),
        BackgroundTransparency = 1, TextColor3 = Theme.Accent,
        Font = Enum.Font.GothamMedium, TextSize = 12, TextXAlignment = Enum.TextXAlignment.Right,
    }, row)
    local bar = make("Frame", {
        Size = UDim2.new(1, -20, 0, 4), Position = UDim2.new(0, 10, 0, 30),
        BackgroundColor3 = Theme.Off, BorderSizePixel = 0,
    }, row)
    make("UICorner", { CornerRadius = UDim.new(1, 0) }, bar)
    local fill = make("Frame", {
        Size = UDim2.new(0, 0, 1, 0), BackgroundColor3 = Theme.Accent, BorderSizePixel = 0,
    }, bar)
    make("UICorner", { CornerRadius = UDim.new(1, 0) }, fill)
    local hit = make("TextButton", {
        Size = UDim2.new(1, -20, 0, 20), Position = UDim2.new(0, 10, 0, 22),
        BackgroundTransparency = 1, Text = "", AutoButtonColor = false,
    }, row)

    local function refresh()
        local v = tbl[key]
        fill.Size = UDim2.new((v - min) / (max - min), 0, 1, 0)
        valueLbl.Text = string.format("%." .. decimals .. "f", v)
    end

    local dragging = false
    local function setFromX(x)
        local rel = math.clamp((x - bar.AbsolutePosition.X) / bar.AbsoluteSize.X, 0, 1)
        local v = min + (max - min) * rel
        v = math.floor(v / step + 0.5) * step
        tbl[key] = math.clamp(v, min, max)
        refresh()
    end

    hit.InputBegan:Connect(function(i)
        if i.UserInputType == MB1 or i.UserInputType == TOUCH then
            dragging = true
            setFromX(i.Position.X)
        end
    end)
    track(UserInputService.InputChanged:Connect(function(i)
        if dragging and (i.UserInputType == MOUSE_MOVE or i.UserInputType == TOUCH) then
            setFromX(i.Position.X)
        end
    end))
    track(UserInputService.InputEnded:Connect(function(i)
        if i.UserInputType == MB1 or i.UserInputType == TOUCH then
            dragging = false
        end
    end))

    table.insert(Refreshers, refresh)
    refresh()
end

local function addButtons(page, defs)
    local row = make("Frame", { Size = UDim2.new(1, -6, 0, 30), BackgroundTransparency = 1 }, page)
    make("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 6) }, row)
    for _, d in ipairs(defs) do
        local b = make("TextButton", {
            Size = UDim2.new(1 / #defs, -6, 1, 0), BackgroundColor3 = Theme.Accent, BorderSizePixel = 0,
            Text = d[1], TextColor3 = Color3.new(1, 1, 1), Font = Enum.Font.GothamBold,
            TextSize = 12, AutoButtonColor = true,
        }, row)
        make("UICorner", { CornerRadius = UDim.new(0, 6) }, b)
        b.Activated:Connect(d[2])
    end
end

--// Unload
local function unload()
    for _, c in ipairs(Connections) do c:Disconnect() end
    table.clear(Connections)
    for model in pairs(Targets) do destroyTarget(model) end
    ESPGui:Destroy()
    MenuGui:Destroy()
    env.ESP_UNLOAD = nil
end
env.ESP_UNLOAD = unload

--// Config save / load
local function packTable(src)
    local out = {}
    for k, v in pairs(src) do
        local t = typeof(v)
        if t == "Color3" then
            out[k] = { v.R, v.G, v.B }
        elseif t == "number" or t == "boolean" or t == "string" then
            out[k] = v
        end
    end
    return out
end

local function unpackInto(dst, src)
    for k, v in pairs(src) do
        local cur = dst[k]
        if type(cur) == "table" and type(v) == "table" then
            unpackInto(cur, v)
        elseif typeof(cur) == "Color3" and type(v) == "table" then
            dst[k] = Color3.new(v[1], v[2], v[3])
        elseif cur ~= nil and type(cur) == type(v) then
            dst[k] = v
        end
    end
end

local function saveConfig()
    if typeof(writefile) ~= "function" then return false, "writefile unavailable" end
    local data = packTable(Config)
    data.Players = packTable(Config.Players)
    data.NPCs = packTable(Config.NPCs)
    local ok, err = pcall(writefile, CONFIG_FILE, HttpService:JSONEncode(data))
    return ok, err
end

local function loadConfig()
    if typeof(readfile) ~= "function" or typeof(isfile) ~= "function" then
        return false, "readfile unavailable"
    end
    if not isfile(CONFIG_FILE) then return false, "no saved config" end
    local ok, data = pcall(function()
        return HttpService:JSONDecode(readfile(CONFIG_FILE))
    end)
    if not ok or type(data) ~= "table" then return false, "config corrupt" end
    unpackInto(Config, data)
    for _, r in ipairs(Refreshers) do r(true) end
    return true
end

--// Window
local Window = make("Frame", {
    Name = "Window", Size = UDim2.fromOffset(500, 380),
    Position = UDim2.new(0.5, -250, 0.5, -190),
    BackgroundColor3 = Theme.Background, BorderSizePixel = 0, Active = true,
}, MenuGui)
make("UICorner", { CornerRadius = UDim.new(0, 10) }, Window)
make("UIStroke", { Color = Theme.Accent, Thickness = 1, Transparency = 0.35 }, Window)

local TitleBar = make("Frame", {
    Size = UDim2.new(1, 0, 0, 36), BackgroundColor3 = Theme.Panel, BorderSizePixel = 0,
}, Window)
make("UICorner", { CornerRadius = UDim.new(0, 10) }, TitleBar)
make("Frame", {
    Size = UDim2.new(1, 0, 0, 10), Position = UDim2.new(0, 0, 1, -10),
    BackgroundColor3 = Theme.Panel, BorderSizePixel = 0,
}, TitleBar)
make("TextLabel", {
    Size = UDim2.new(1, -90, 1, 0), Position = UDim2.fromOffset(12, 0), BackgroundTransparency = 1,
    Text = "ESP  •  Players & NPCs", TextColor3 = Theme.Text, Font = Enum.Font.GothamBold,
    TextSize = 14, TextXAlignment = Enum.TextXAlignment.Left,
}, TitleBar)
make("TextLabel", {
    Size = UDim2.new(0, 80, 1, 0), Position = UDim2.new(1, -90, 0, 0), BackgroundTransparency = 1,
    Text = "v2.0", TextColor3 = Theme.SubText, Font = Enum.Font.Gotham,
    TextSize = 12, TextXAlignment = Enum.TextXAlignment.Right,
}, TitleBar)

local Status = make("TextLabel", {
    Size = UDim2.new(1, -20, 0, 20), Position = UDim2.new(0, 10, 1, -26), BackgroundTransparency = 1,
    Text = "Right Shift toggles menu", TextColor3 = Theme.SubText, Font = Enum.Font.Gotham,
    TextSize = 11, TextXAlignment = Enum.TextXAlignment.Left,
}, Window)
local function setStatus(msg) Status.Text = msg end

--// Tabs
local tabNames = { "Players", "NPCs", "Colors", "Settings" }
local pages, tabButtons = {}, {}

local tabBar = make("Frame", {
    Size = UDim2.new(1, -20, 0, 26), Position = UDim2.fromOffset(10, 44), BackgroundTransparency = 1,
}, Window)
make("UIListLayout", {
    FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 4),
    SortOrder = Enum.SortOrder.LayoutOrder,
}, tabBar)

local function selectTab(name)
    for n, page in pairs(pages) do page.Visible = (n == name) end
    for n, b in pairs(tabButtons) do
        b.BackgroundColor3 = (n == name) and Theme.Accent or Theme.Element
    end
end

local function newPage(name)
    local page = make("ScrollingFrame", {
        Name = name, Size = UDim2.new(1, -20, 1, -112), Position = UDim2.fromOffset(10, 80),
        BackgroundTransparency = 1, BorderSizePixel = 0, ScrollBarThickness = 3,
        ScrollBarImageColor3 = Theme.Accent, CanvasSize = UDim2.new(0, 0, 0, 0),
        AutomaticCanvasSize = Enum.AutomaticSize.Y, Visible = false,
    }, Window)
    make("UIListLayout", { Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }, page)
    return page
end

for _, name in ipairs(tabNames) do
    local b = make("TextButton", {
        Name = name, Size = UDim2.new(0.25, -4, 1, 0), BackgroundColor3 = Theme.Element,
        BorderSizePixel = 0, Text = name, TextColor3 = Theme.Text, Font = Enum.Font.GothamMedium,
        TextSize = 12, AutoButtonColor = false,
    }, tabBar)
    make("UICorner", { CornerRadius = UDim.new(0, 6) }, b)
    b.Activated:Connect(function() selectTab(name) end)
    tabButtons[name] = b
    pages[name] = newPage(name)
end

--// Category page builder (Players and NPCs share the same layout)
local function buildCategory(page, cfg, isPlayers)
    addToggle(page, "Enabled", cfg, "Enabled")
    addToggle(page, "Box", cfg, "Box")
    addCycle(page, "Box Style", cfg, "BoxStyle", { "Corner", "Full", "Filled" })
    addToggle(page, "Name", cfg, "Name")
    addToggle(page, "Distance", cfg, "Distance")
    addToggle(page, "Health Bar", cfg, "Health")
    addToggle(page, "Health Text", cfg, "HealthText")
    addToggle(page, "Skeleton", cfg, "Skeleton")
    addToggle(page, "Tracer", cfg, "Tracer")
    addCycle(page, "Tracer Origin", cfg, "TracerOrigin", { "Bottom", "Center" })
    if isPlayers then
        addToggle(page, "Team Check", cfg, "TeamCheck")
    end
end

buildCategory(pages.Players, Config.Players, true)
buildCategory(pages.NPCs, Config.NPCs, false)

--// Colors page
addCycle(pages.Colors, "Player Color", Config.Players, "Color", PaletteColors, PaletteNames)
addToggle(pages.Colors, "Player Rainbow", Config.Players, "Rainbow")
addToggle(pages.Colors, "Player Use Team Color", Config.Players, "UseTeamColor")
addCycle(pages.Colors, "NPC Color", Config.NPCs, "Color", PaletteColors, PaletteNames)
addToggle(pages.Colors, "NPC Rainbow", Config.NPCs, "Rainbow")
addSlider(pages.Colors, "Fill Transparency", Config, "FillTransparency", 0, 1, 0.05, 2)

--// Settings page
addToggle(pages.Settings, "ESP Enabled", Config, "Enabled")
addSlider(pages.Settings, "Max Distance", Config, "MaxDistance", 100, 3000, 50, 0)
addSlider(pages.Settings, "Text Size", Config, "TextSize", 10, 22, 1, 0)
addSlider(pages.Settings, "Box Thickness", Config, "BoxThickness", 1, 4, 0.5, 1)
addSlider(pages.Settings, "Scan Interval (s)", Config, "RefreshRate", 0.1, 1, 0.05, 2)
addButtons(pages.Settings, {
    { "Save", function()
        local ok, err = saveConfig()
        setStatus(ok and "Config saved" or ("Save failed: " .. tostring(err)))
    end },
    { "Load", function()
        local ok, err = loadConfig()
        setStatus(ok and "Config loaded" or ("Load failed: " .. tostring(err)))
    end },
    { "Unload", unload },
})

selectTab("Players")

--// Window dragging (title bar only)
local dragging, dragStart, startPos = false, nil, nil
track(TitleBar.InputBegan:Connect(function(i)
    if i.UserInputType == MB1 or i.UserInputType == TOUCH then
        dragging = true
        dragStart = i.Position
        startPos = Window.Position
    end
end))
track(UserInputService.InputChanged:Connect(function(i)
    if dragging and (i.UserInputType == MOUSE_MOVE or i.UserInputType == TOUCH) then
        local d = i.Position - dragStart
        Window.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + d.X,
            startPos.Y.Scale, startPos.Y.Offset + d.Y)
    end
end))
track(UserInputService.InputEnded:Connect(function(i)
    if i.UserInputType == MB1 or i.UserInputType == TOUCH then
        dragging = false
    end
end))

--// Menu toggle keybind
track(UserInputService.InputBegan:Connect(function(input, gameProcessed)
    if gameProcessed then return end
    if input.KeyCode == Config.MenuKey then
        Window.Visible = not Window.Visible
    end
end))

--// Main loop
local lastScan = 0
track(RunService.RenderStepped:Connect(function()
    local now = os.clock()
    if now - lastScan >= Config.RefreshRate then
        lastScan = now
        scanTargets()
    end

    local cam = Workspace.CurrentCamera
    if not cam then return end
    for _, e in pairs(Targets) do
        updateTarget(e, cam)
    end
end))
