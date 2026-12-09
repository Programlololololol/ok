--[[
    PerformanceBooster.lua
    Client-side rendering optimizer.

    Placement: LocalScript in StarterPlayerScripts (or run directly from an executor).

    Public API (also exposed as shared.PerformanceBooster):
        PerformanceBooster.Enable()
        PerformanceBooster.Disable()              -- restores every property it changed
        PerformanceBooster.SetOption(name, value) -- returns true on success
        PerformanceBooster.GetOption(name)
        PerformanceBooster.IsEnabled()
        PerformanceBooster.GetFPS()               -- last FPS sample from the on-screen counter

    Only affects this client's rendering. Nothing is sent to the server.
]]

local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")
local Lighting = game:GetService("Lighting")
local Players = game:GetService("Players")

local PerformanceBooster = {}

----------------------------------------------------------------------
-- CONFIG
----------------------------------------------------------------------
local Config = {
	AutoEnable = true,
	ShowFPSCounter = true,            -- on-screen FPS label, runs independently of Enable/Disable

	-- Normal tier
	DisableParticles = true,          -- ParticleEmitter.Enabled = false (large cost, small visual loss)
	DisableTrails = true,             -- Trail.Enabled = false
	DisableBeams = true,              -- Beam.Enabled = false
	DisableShadows = true,            -- Lighting.GlobalShadows = false (noticeable visual change)
	LowerQualityLevel = true,         -- settings().Rendering.QualityLevel (engine LOD and quality)
	QualityLevel = 3,                 -- 1..21, used when LowerQualityLevel is true
	DisableDecorativeTerrain = false, -- Terrain.Decoration = false (removes grass and decor props)
	HideDecals = false,               -- Decal.Transparency = 1 (off by default, visible change)

	-- Lighting
	RemoveFog = true,                 -- FogStart/FogEnd pushed to max, Atmosphere Density and Haze = 0
	Fullbright = true,                -- Brightness, ambient colors, and ClockTime set for full visibility
	FullbrightBrightness = 2,
	FullbrightClockTime = 14,         -- 14 = midday, removes time-of-day darkness

	-- FPS monitor. Enables the aggressive tier when frame rate stays low.
	EnableFPSMonitor = true,
	LowFPS = 30,                      -- enter aggressive tier below this average
	RecoverFPS = 50,                  -- leave aggressive tier above this average (hysteresis band)
	HoldSeconds = 3,                  -- condition must persist this long before switching
	FPSWindowFrames = 120,            -- rolling window size in frames

	-- Aggressive tier extras
	AggressiveQualityLevel = 1,
	AggressiveHideDecals = true,
	AggressiveDisableLights = false,  -- Light.Enabled = false (visible change, off by default)

	-- Scheduling
	MaxPerFrame = 150,                -- instances processed per Heartbeat, to avoid spikes

	-- Any instance with one of these names, or with an ancestor of one of these names, is never touched
	SkipInstancesNamed = {},
}

-- Options whose change should not trigger a full restore and rescan
local NO_REFRESH_OPTIONS = {
	LowFPS = true,
	RecoverFPS = true,
	HoldSeconds = true,
	FPSWindowFrames = true,
	EnableFPSMonitor = true,
	MaxPerFrame = true,
	AutoEnable = true,
	ShowFPSCounter = true,
}

----------------------------------------------------------------------
-- STATE
----------------------------------------------------------------------
local enabled = false
local aggressive = false
local connections = {}

-- Weak keys so destroyed instances are not kept alive by this table.
-- Shape: originals[instance][propertyName] = originalValue
local originals = setmetatable({}, { __mode = "k" })
local savedQuality = nil
local skipSet = {}

-- Work queue (head/tail indices avoid # on a table with holes)
local queue = {}
local queueHead = 1
local queueTail = 0

-- FPS ring buffer
local frameBuffer = {}
local frameIndex = 0
local frameCount = 0
local frameSum = 0
local lowAccum = 0
local highAccum = 0

----------------------------------------------------------------------
-- HELPERS
----------------------------------------------------------------------
local function rebuildSkipSet()
	table.clear(skipSet)
	for _, name in ipairs(Config.SkipInstancesNamed) do
		skipSet[name] = true
	end
end

local function isSkipped(inst)
	local current = inst
	while current do
		if skipSet[current.Name] then
			return true
		end
		current = current.Parent
	end
	return false
end

-- Records the original value once, then writes the new value.
-- Writes that fail (locked or read-only properties) are silently skipped.
local function setProp(inst, prop, value)
	local record = originals[inst]
	if not record then
		record = {}
		originals[inst] = record
	end

	if record[prop] == nil then
		local readOk, current = pcall(function()
			return inst[prop]
		end)
		if not readOk or current == nil then
			return
		end
		record[prop] = current
	end

	pcall(function()
		inst[prop] = value
	end)
end

local function qualityEnum(level)
	local ok, result = pcall(function()
		return Enum.QualityLevel[string.format("Level%02d", level)]
	end)
	if ok then
		return result
	end
	return nil
end

local function applyQuality()
	if not Config.LowerQualityLevel and not aggressive then
		return
	end

	local target = aggressive and Config.AggressiveQualityLevel or Config.QualityLevel
	local targetEnum = qualityEnum(target)
	if not targetEnum then
		return
	end

	-- settings() is not available or writable in every environment, so guard it
	local okRendering, rendering = pcall(function()
		return settings().Rendering
	end)
	if not okRendering or not rendering then
		return
	end

	if savedQuality == nil then
		local okRead, current = pcall(function()
			return rendering.QualityLevel
		end)
		if okRead then
			savedQuality = current
		end
	end

	pcall(function()
		rendering.QualityLevel = targetEnum
	end)
end

local function restoreQuality()
	if savedQuality == nil then
		return
	end
	local value = savedQuality
	savedQuality = nil
	pcall(function()
		settings().Rendering.QualityLevel = value
	end)
end

local function restoreAll()
	for inst, props in pairs(originals) do
		for prop, value in pairs(props) do
			pcall(function()
				inst[prop] = value
			end)
		end
	end
	table.clear(originals)
	restoreQuality()
end

local function applyLighting()
	if Config.DisableShadows or Config.Fullbright then
		setProp(Lighting, "GlobalShadows", false)
	end

	if Config.RemoveFog then
		-- Set the end first so the start never exceeds it
		setProp(Lighting, "FogEnd", 100000)
		setProp(Lighting, "FogStart", 100000)

		local atmosphere = Lighting:FindFirstChildOfClass("Atmosphere")
		if atmosphere then
			setProp(atmosphere, "Density", 0)
			setProp(atmosphere, "Haze", 0)
		end
	end

	if Config.Fullbright then
		setProp(Lighting, "Brightness", Config.FullbrightBrightness)
		setProp(Lighting, "Ambient", Color3.new(1, 1, 1))
		setProp(Lighting, "OutdoorAmbient", Color3.new(1, 1, 1))
		setProp(Lighting, "ClockTime", Config.FullbrightClockTime)
	end
end

local function applyGlobals()
	applyLighting()
	applyQuality()
end

local function applyToInstance(inst)
	if isSkipped(inst) then
		return
	end

	if inst:IsA("ParticleEmitter") then
		if Config.DisableParticles then
			setProp(inst, "Enabled", false)
		end
	elseif inst:IsA("Trail") then
		if Config.DisableTrails then
			setProp(inst, "Enabled", false)
		end
	elseif inst:IsA("Beam") then
		if Config.DisableBeams then
			setProp(inst, "Enabled", false)
		end
	elseif inst:IsA("Decal") then
		if Config.HideDecals or (aggressive and Config.AggressiveHideDecals) then
			setProp(inst, "Transparency", 1)
		end
	elseif inst:IsA("Light") then
		if aggressive and Config.AggressiveDisableLights then
			setProp(inst, "Enabled", false)
		end
	elseif inst:IsA("Terrain") then
		if Config.DisableDecorativeTerrain then
			setProp(inst, "Decoration", false)
		end
	end
end

local function enqueue(inst)
	queueTail += 1
	queue[queueTail] = inst
end

local function clearQueue()
	table.clear(queue)
	queueHead = 1
	queueTail = 0
end

local function processQueue()
	local budget = Config.MaxPerFrame
	while budget > 0 and queueHead <= queueTail do
		local inst = queue[queueHead]
		queue[queueHead] = nil
		queueHead += 1
		budget -= 1

		-- Skip instances removed from the tree since they were queued
		if inst and inst.Parent then
			applyToInstance(inst)
		end
	end

	if queueHead > queueTail then
		clearQueue()
	end
end

local function rescanWorkspace()
	for _, inst in ipairs(Workspace:GetDescendants()) do
		enqueue(inst)
	end
end

-- Restores everything, then reapplies the current tier from scratch.
-- Used on enable, option changes, and tier changes.
local function refresh()
	restoreAll()
	clearQueue()
	if not enabled then
		return
	end
	applyGlobals()
	rescanWorkspace()
end

local function resetFPSWindow()
	table.clear(frameBuffer)
	frameIndex = 0
	frameCount = 0
	frameSum = 0
end

local function pushFrameTime(dt)
	local size = Config.FPSWindowFrames
	frameIndex = frameIndex % size + 1

	local old = frameBuffer[frameIndex]
	if old then
		frameSum -= old
		frameCount -= 1
	end

	frameBuffer[frameIndex] = dt
	frameSum += dt
	frameCount += 1
end

local function currentFPS()
	-- Wait for a partially filled window before trusting the average
	if frameCount < 10 or frameSum <= 0 then
		return nil
	end
	return frameCount / frameSum
end

local function setAggressive(state)
	if aggressive == state then
		return
	end
	aggressive = state
	lowAccum = 0
	highAccum = 0
	refresh()
end

local function evaluateTier(dt)
	local fps = currentFPS()
	if not fps then
		return
	end

	if not aggressive then
		if fps < Config.LowFPS then
			lowAccum += dt
			if lowAccum >= Config.HoldSeconds then
				setAggressive(true)
			end
		else
			lowAccum = 0
		end
	else
		if fps > Config.RecoverFPS then
			highAccum += dt
			if highAccum >= Config.HoldSeconds then
				setAggressive(false)
			end
		else
			highAccum = 0
		end
	end
end

----------------------------------------------------------------------
-- PUBLIC API
----------------------------------------------------------------------
function PerformanceBooster.Enable()
	if enabled then
		return
	end
	enabled = true
	rebuildSkipSet()

	table.insert(connections, Workspace.DescendantAdded:Connect(function(inst)
		if enabled then
			enqueue(inst)
		end
	end))

	table.insert(connections, Lighting.ChildAdded:Connect(function(child)
		if enabled and child:IsA("Atmosphere") then
			applyLighting()
		end
	end))

	table.insert(connections, RunService.Heartbeat:Connect(function(dt)
		if not enabled then
			return
		end
		processQueue()
		if Config.EnableFPSMonitor then
			pushFrameTime(dt)
			evaluateTier(dt)
		end
	end))

	refresh()
end

function PerformanceBooster.Disable()
	if not enabled then
		return
	end
	enabled = false

	for _, connection in ipairs(connections) do
		connection:Disconnect()
	end
	table.clear(connections)

	clearQueue()
	restoreAll()

	aggressive = false
	lowAccum = 0
	highAccum = 0
	resetFPSWindow()
end

----------------------------------------------------------------------
-- FPS COUNTER (independent of Enable/Disable)
----------------------------------------------------------------------
local FPS_UPDATE_INTERVAL = 0.5

local fpsGui = nil
local fpsLabel = nil
local fpsConnection = nil
local fpsValue = 0
local fpsElapsed = 0
local fpsFrames = 0

local function colorForFPS(fps)
	if fps >= 50 then
		return Color3.fromRGB(80, 255, 120)
	elseif fps >= 30 then
		return Color3.fromRGB(255, 220, 80)
	end
	return Color3.fromRGB(255, 90, 90)
end

local function createFPSGui()
	if fpsGui then
		return
	end

	local player = Players.LocalPlayer
	if not player then
		return
	end

	local playerGui = player:WaitForChild("PlayerGui", 10)
	-- Counter may have been turned off while we were waiting
	if not playerGui or not fpsConnection or fpsGui then
		return
	end

	local gui = Instance.new("ScreenGui")
	gui.Name = "PerformanceBoosterFPS"
	gui.ResetOnSpawn = false
	gui.DisplayOrder = 999
	gui.Parent = playerGui

	local label = Instance.new("TextLabel")
	label.Name = "FPSLabel"
	label.Size = UDim2.fromOffset(90, 24)
	label.Position = UDim2.fromOffset(8, 8)
	label.BackgroundColor3 = Color3.new(0, 0, 0)
	label.BackgroundTransparency = 0.4
	label.BorderSizePixel = 0
	label.Font = Enum.Font.Code
	label.TextSize = 14
	label.TextColor3 = Color3.new(1, 1, 1)
	label.Text = "FPS: --"
	label.Parent = gui

	fpsGui = gui
	fpsLabel = label
end

local function onFPSHeartbeat(dt)
	fpsElapsed += dt
	fpsFrames += 1
	if fpsElapsed < FPS_UPDATE_INTERVAL then
		return
	end

	fpsValue = fpsFrames / fpsElapsed
	fpsElapsed = 0
	fpsFrames = 0

	if fpsLabel then
		fpsLabel.Text = string.format("FPS: %d", math.floor(fpsValue + 0.5))
		fpsLabel.TextColor3 = colorForFPS(fpsValue)
	end
end

local function startFPSCounter()
	if fpsConnection then
		return
	end
	fpsElapsed = 0
	fpsFrames = 0
	fpsConnection = RunService.Heartbeat:Connect(onFPSHeartbeat)
	task.spawn(createFPSGui)
end

local function stopFPSCounter()
	if fpsConnection then
		fpsConnection:Disconnect()
		fpsConnection = nil
	end
	if fpsGui then
		fpsGui:Destroy()
	end
	fpsGui = nil
	fpsLabel = nil
	fpsValue = 0
end

function PerformanceBooster.SetOption(name, value)
	local current = Config[name]
	if current == nil then
		warn("[PerformanceBooster] Unknown option: " .. tostring(name))
		return false
	end
	if type(value) ~= type(current) then
		warn(string.format("[PerformanceBooster] Option '%s' expects %s, got %s",
			name, type(current), type(value)))
		return false
	end

	Config[name] = value

	if name == "ShowFPSCounter" then
		if value then
			startFPSCounter()
		else
			stopFPSCounter()
		end
	end

	if name == "SkipInstancesNamed" then
		rebuildSkipSet()
	elseif name == "FPSWindowFrames" then
		resetFPSWindow()
	end

	if enabled then
		if name == "EnableFPSMonitor" and not value and aggressive then
			setAggressive(false) -- leaving the aggressive tier also refreshes
		elseif not NO_REFRESH_OPTIONS[name] then
			refresh()
		end
	end

	return true
end

function PerformanceBooster.GetFPS()
	return fpsValue
end

function PerformanceBooster.GetOption(name)
	return Config[name]
end

function PerformanceBooster.IsEnabled()
	return enabled
end

shared.PerformanceBooster = PerformanceBooster

if Config.ShowFPSCounter then
	startFPSCounter()
end

if Config.AutoEnable then
	task.defer(PerformanceBooster.Enable)
end

--[[
    SETUP
    - Put this LocalScript in StarterPlayerScripts. It runs on join.
    - From another LocalScript:
          local PB = shared.PerformanceBooster
          PB.SetOption("HideDecals", true)
          PB.Disable()   -- restores everything
          PB.Enable()

    WHAT IT CHANGES
    - ParticleEmitter, Trail, Beam: Enabled = false
    - Lighting.GlobalShadows = false
    - Fog removed: FogStart and FogEnd pushed to max, Atmosphere Density and Haze set to 0
    - Fullbright: Brightness, Ambient, OutdoorAmbient, and ClockTime (this client only)
    - settings().Rendering.QualityLevel lowered
    - Optional: Decal transparency, Terrain.Decoration, Light.Enabled (aggressive tier)
    - Adds an on-screen FPS label (its own ScreenGui in PlayerGui, removed when ShowFPSCounter is false)
    - Adds an FPS monitor that switches to the aggressive tier below LowFPS and back above RecoverFPS

    WHAT IT DOES NOT CHANGE
    - Server state, RemoteEvents, gameplay values, physics, or other players' rendering
    - Instances are never destroyed or re-parented
    - Lighting technology, sky, textures, meshes, and UI

    KNOWN LIMITATIONS
    - If the game's own scripts re-enable effects on every frame or on a timer, those effects come back.
    - Each tier change does a full restore and rescan, which can cost a short hitch on very large maps.
    - The FPS monitor can oscillate if the hardware sits right at the threshold. The hysteresis band
      and HoldSeconds reduce this but do not remove it.
    - Only Workspace is scanned for effects. Lighting is handled directly (fog, atmosphere, fullbright).
    - Scripts that rewrite Lighting continuously (e.g., day/night cycles) will override fullbright and fog removal.
    - Fullbright flattens shading, so the scene will look less dimensional. Turn it off with
      shared.PerformanceBooster.SetOption("Fullbright", false) if you want the original look back.
    - Some executors or clients make settings().Rendering.QualityLevel read-only. The script handles
      that with pcall and skips the change silently.
    - Writes to locked properties are skipped silently, so some effects may stay on.

    VERIFY IN STUDIO
    - Property writes on ParticleEmitter, Trail, Beam, Decal, Light, Terrain.Decoration, and Lighting
    - Whether QualityLevel changes take effect at runtime on your target platform
    - Restore behavior after Disable() and after SetOption() changes
    - Behavior when a character respawns and when a large model is inserted
    - Frame-time impact of the batched scan on your map size
    - Executor-specific behavior (e.g., Arceus X): nothing here depends on executor APIs,
      but environment support for settings() writes is not verified
]]
