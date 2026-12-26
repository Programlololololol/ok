-- NPC Comparer (LocalScript → StarterPlayer > StarterPlayerScripts)
-- Read-only. F4 opens or closes the menu.
-- Main menu: Refresh, Compare All, and one button per scanned NPC.
-- Each NPC gets its own sub-menu with tabs: Attributes, Body, Clothing, Accessories, Animations.

local Players = game:GetService("Players")
local CollectionService = game:GetService("CollectionService")
local UserInputService = game:GetService("UserInputService")

local localPlayer = Players.LocalPlayer

local CONFIG = {
	TAG = nil,            -- e.g. "NPC" to only scan models with that tag; nil = any non-player model with a Humanoid
	SCAN_ROOT = workspace,
	MAX_NPCS = 50,
	TOGGLE_KEY = Enum.KeyCode.F4,
	PANEL_SIZE = UDim2.new(0, 420, 0, 480),
	SKIP_IN_COMPARE = { ["Playing now"] = true }, -- changes constantly, so hidden from the comparison
}

local COLORS = {
	BG = Color3.fromRGB(25, 25, 30),
	BUTTON = Color3.fromRGB(55, 55, 65),
	BUTTON_ACTIVE = Color3.fromRGB(85, 120, 200),
	TITLE = Color3.fromRGB(255, 255, 255),
	HEADER = Color3.fromRGB(255, 200, 90),
	DIM = Color3.fromRGB(140, 140, 150),
	VALUE = Color3.fromRGB(220, 220, 230),
}

local TABS = { "Attributes", "Body", "Clothing", "Accessories", "Animations" }

----------------------------------------------------------------
-- Categories
----------------------------------------------------------------

local function startsWith(text, prefix)
	return string.sub(text, 1, #prefix) == prefix
end

local function categoryOf(key)
	if startsWith(key, "Attribute:") or startsWith(key, "Humanoid attribute:") or key == "Tags" then
		return "Attributes"
	elseif startsWith(key, "Humanoid:") or startsWith(key, "Scale:") or startsWith(key, "Body color:") then
		return "Body"
	elseif startsWith(key, "Clothing:") then
		return "Clothing"
	elseif key == "Accessories" then
		return "Accessories"
	elseif startsWith(key, "Anim:") or key == "Playing now" then
		return "Animations"
	end
	return "Attributes"
end

----------------------------------------------------------------
-- Scanning
----------------------------------------------------------------

local function findNPCs()
	local candidates = CONFIG.TAG and CollectionService:GetTagged(CONFIG.TAG) or CONFIG.SCAN_ROOT:GetDescendants()
	local npcs, seen = {}, {}

	for _, obj in ipairs(candidates) do
		if obj:IsA("Model") and not seen[obj] then
			seen[obj] = true
			if obj:FindFirstChildOfClass("Humanoid") and not Players:GetPlayerFromCharacter(obj) then
				table.insert(npcs, obj)
				if #npcs >= CONFIG.MAX_NPCS then
					break
				end
			end
		end
	end

	return npcs
end

local function relativePath(instance, root)
	local parts = {}
	local current = instance
	while current and current ~= root do
		table.insert(parts, 1, current.Name)
		current = current.Parent
	end
	return table.concat(parts, "/")
end

local function addAttributes(profile, instance, prefix)
	for name, value in pairs(instance:GetAttributes()) do
		profile[prefix .. name] = tostring(value)
	end
end

local function buildProfile(model)
	local profile = {}
	local humanoid = model:FindFirstChildOfClass("Humanoid")

	addAttributes(profile, model, "Attribute: ")
	addAttributes(profile, humanoid, "Humanoid attribute: ")
	local tags = CollectionService:GetTags(model)
	table.sort(tags)
	profile["Tags"] = #tags > 0 and table.concat(tags, ", ") or "none"

	profile["Humanoid: DisplayName"] = humanoid.DisplayName
	profile["Humanoid: RigType"] = humanoid.RigType.Name
	profile["Humanoid: MaxHealth"] = tostring(humanoid.MaxHealth)
	profile["Humanoid: WalkSpeed"] = tostring(humanoid.WalkSpeed)
	profile["Humanoid: HipHeight"] = tostring(humanoid.HipHeight)
	for _, child in ipairs(humanoid:GetChildren()) do
		if child:IsA("NumberValue") then
			profile["Scale: " .. child.Name] = tostring(child.Value)
		end
	end

	local shirt = model:FindFirstChildOfClass("Shirt")
	local pants = model:FindFirstChildOfClass("Pants")
	local graphic = model:FindFirstChildOfClass("ShirtGraphic")
	profile["Clothing: Shirt"] = shirt and shirt.ShirtTemplate or "none"
	profile["Clothing: Pants"] = pants and pants.PantsTemplate or "none"
	profile["Clothing: Graphic"] = graphic and graphic.Graphic or "none"

	local bodyColors = model:FindFirstChildOfClass("BodyColors")
	if bodyColors then
		profile["Body color: Head"] = tostring(bodyColors.HeadColor3)
		profile["Body color: Torso"] = tostring(bodyColors.TorsoColor3)
		profile["Body color: Left arm"] = tostring(bodyColors.LeftArmColor3)
		profile["Body color: Right arm"] = tostring(bodyColors.RightArmColor3)
		profile["Body color: Left leg"] = tostring(bodyColors.LeftLegColor3)
		profile["Body color: Right leg"] = tostring(bodyColors.RightLegColor3)
	end

	local accessoryNames = {}
	for _, accessory in ipairs(humanoid:GetAccessories()) do
		table.insert(accessoryNames, accessory.Name .. " (" .. accessory.AccessoryType.Name .. ")")
	end
	table.sort(accessoryNames)
	profile["Accessories"] = #accessoryNames > 0 and table.concat(accessoryNames, ", ") or "none"

	local animate = model:FindFirstChild("Animate")
	if animate then
		for _, anim in ipairs(animate:GetDescendants()) do
			if anim:IsA("Animation") then
				profile["Anim: " .. relativePath(anim, animate)] = anim.AnimationId
			end
		end
	end

	local animator = humanoid:FindFirstChildOfClass("Animator")
	if animator then
		local playing = {}
		for _, track in ipairs(animator:GetPlayingAnimationTracks()) do
			table.insert(playing, track.Animation and track.Animation.AnimationId or "?")
		end
		table.sort(playing)
		profile["Playing now"] = #playing > 0 and table.concat(playing, ", ") or "none"
	end

	return profile
end

----------------------------------------------------------------
-- Comparing
----------------------------------------------------------------

local function compareProfiles(list)
	local keySet = {}
	for _, entry in ipairs(list) do
		for key in pairs(entry.profile) do
			keySet[key] = true
		end
	end

	local keys = {}
	for key in pairs(keySet) do
		table.insert(keys, key)
	end
	table.sort(keys)

	local results = {}
	for _, key in ipairs(keys) do
		local groups, order = {}, {}
		for _, entry in ipairs(list) do
			local value = entry.profile[key] or "(missing)"
			if not groups[value] then
				groups[value] = {}
				table.insert(order, value)
			end
			table.insert(groups[value], entry.label)
		end
		table.insert(results, { key = key, groups = groups, order = order, differs = #order > 1 })
	end
	return results
end

----------------------------------------------------------------
-- UI helpers
----------------------------------------------------------------

local gui = Instance.new("ScreenGui")
gui.Name = "NPCComparer"
gui.ResetOnSpawn = false
gui.Parent = localPlayer:WaitForChild("PlayerGui")

local function corner(parent, radius)
	Instance.new("UICorner", parent).CornerRadius = UDim.new(0, radius)
end

local function makeButton(parent, text, position, size)
	local button = Instance.new("TextButton")
	button.Size = size
	button.Position = position
	button.BackgroundColor3 = COLORS.BUTTON
	button.BorderSizePixel = 0
	button.Font = Enum.Font.GothamBold
	button.TextSize = 13
	button.TextColor3 = COLORS.TITLE
	button.TextWrapped = true
	button.Text = text
	button.Parent = parent
	corner(button, 6)
	return button
end

local function hideAll()
	for _, child in ipairs(gui:GetChildren()) do
		if child:IsA("Frame") then
			child.Visible = false
		end
	end
end

local function isOpen()
	for _, child in ipairs(gui:GetChildren()) do
		if child:IsA("Frame") and child.Visible then
			return true
		end
	end
	return false
end

local function showPanel(panel)
	hideAll()
	panel.frame.Visible = true
end

local function highlightTab(buttons, selected)
	for name, tab in pairs(buttons) do
		tab.BackgroundColor3 = (name == selected) and COLORS.BUTTON_ACTIVE or COLORS.BUTTON
	end
end

local function buildTabs(panel, names, onPick)
	local buttons = {}
	for i, name in ipairs(names) do
		local tab = makeButton(panel.tabBar, name, UDim2.new((i - 1) / #names, 2, 0, 0), UDim2.new(1 / #names, -4, 1, 0))
		tab.TextScaled = true
		tab.TextWrapped = false
		Instance.new("UITextSizeConstraint", tab).MaxTextSize = 12
		tab.Activated:Connect(function()
			onPick(name)
		end)
		buttons[name] = tab
	end
	return buttons
end

local function createPanel(name, titleText, withTabs)
	local frame = Instance.new("Frame")
	frame.Name = name
	frame.Size = CONFIG.PANEL_SIZE
	frame.Position = UDim2.new(0, 20, 0.5, -240)
	frame.BackgroundColor3 = COLORS.BG
	frame.BorderSizePixel = 0
	frame.Visible = false
	frame.Parent = gui
	corner(frame, 10)

	local title = Instance.new("TextLabel")
	title.Size = UDim2.new(1, -200, 0, 28)
	title.Position = UDim2.new(0, 12, 0, 8)
	title.BackgroundTransparency = 1
	title.Font = Enum.Font.GothamBold
	title.TextSize = 16
	title.TextColor3 = COLORS.TITLE
	title.TextXAlignment = Enum.TextXAlignment.Left
	title.TextTruncate = Enum.TextTruncate.AtEnd
	title.Text = titleText
	title.Parent = frame

	local status = Instance.new("TextLabel")
	status.Size = UDim2.new(1, -24, 0, 20)
	status.Position = UDim2.new(0, 12, 0, 38)
	status.BackgroundTransparency = 1
	status.Font = Enum.Font.Gotham
	status.TextSize = 12
	status.TextColor3 = COLORS.DIM
	status.TextXAlignment = Enum.TextXAlignment.Left
	status.Text = ""
	status.Parent = frame

	local tabBar
	local bodyTop = 68
	if withTabs then
		tabBar = Instance.new("Frame")
		tabBar.Size = UDim2.new(1, -16, 0, 26)
		tabBar.Position = UDim2.new(0, 8, 0, 64)
		tabBar.BackgroundTransparency = 1
		tabBar.Parent = frame
		bodyTop = 96
	end

	local body = Instance.new("ScrollingFrame")
	body.Size = UDim2.new(1, -16, 1, -(bodyTop + 8))
	body.Position = UDim2.new(0, 8, 0, bodyTop)
	body.BackgroundTransparency = 1
	body.BorderSizePixel = 0
	body.ScrollBarThickness = 6
	body.AutomaticCanvasSize = Enum.AutomaticSize.Y
	body.Parent = frame

	local layout = Instance.new("UIListLayout")
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Padding = UDim.new(0, 4)
	layout.Parent = body

	local back = makeButton(frame, "Back", UDim2.new(1, -180, 0, 8), UDim2.new(0, 80, 0, 28))
	local close = makeButton(frame, "Close", UDim2.new(1, -92, 0, 8), UDim2.new(0, 80, 0, 28))
	close.Activated:Connect(hideAll)

	local panel = { frame = frame, back = back, tabBar = tabBar, count = 0 }

	function panel.setStatus(text)
		status.Text = text
	end

	function panel.clear()
		for _, child in ipairs(body:GetChildren()) do
			if child:IsA("GuiObject") then
				child:Destroy()
			end
		end
		panel.count = 0
	end

	function panel.addLabel(text, color, bold)
		panel.count += 1
		local label = Instance.new("TextLabel")
		label.LayoutOrder = panel.count
		label.Size = UDim2.new(1, -10, 0, 0)
		label.AutomaticSize = Enum.AutomaticSize.Y
		label.BackgroundTransparency = 1
		label.Font = bold and Enum.Font.GothamBold or Enum.Font.Gotham
		label.TextSize = bold and 14 or 13
		label.TextColor3 = color
		label.TextWrapped = true
		label.TextXAlignment = Enum.TextXAlignment.Left
		label.TextYAlignment = Enum.TextYAlignment.Top
		label.Text = text
		label.Parent = body
	end

	function panel.addButton(text, color, onClick)
		panel.count += 1
		local button = makeButton(body, text, UDim2.new(), UDim2.new(1, -10, 0, 36))
		button.LayoutOrder = panel.count
		button.BackgroundColor3 = color
		button.TextXAlignment = Enum.TextXAlignment.Left
		button.TextSize = 13
		Instance.new("UIPadding", button).PaddingLeft = UDim.new(0, 10)
		button.Activated:Connect(onClick)
		return button
	end

	return panel
end

----------------------------------------------------------------
-- Panels and state
----------------------------------------------------------------

local mainPanel = createPanel("Main", "NPC Comparer", false)
mainPanel.back.Visible = false

local comparePanel = createPanel("Compare", "Compare all NPCs", false)
comparePanel.back.Activated:Connect(function()
	showPanel(mainPanel)
end)

local entries = {}
local refresh -- defined below, used by the Refresh button

----------------------------------------------------------------
-- Rendering
----------------------------------------------------------------

local function renderCompare()
	comparePanel.clear()
	if #entries < 2 then
		comparePanel.setStatus("Need at least 2 NPCs to compare.")
		return
	end

	local differing = 0
	for _, result in ipairs(compareProfiles(entries)) do
		if result.differs and not CONFIG.SKIP_IN_COMPARE[result.key] then
			differing += 1
			comparePanel.addLabel(result.key, COLORS.HEADER, true)
			for _, value in ipairs(result.order) do
				comparePanel.addLabel("    " .. value .. "  →  " .. table.concat(result.groups[value], ", "), COLORS.VALUE, false)
			end
		end
	end

	comparePanel.setStatus(differing .. " properties differ across " .. #entries .. " NPCs")
	if differing == 0 then
		comparePanel.addLabel("No differences found.", COLORS.DIM, false)
	end
end

local function openCompare()
	renderCompare()
	showPanel(comparePanel)
end

local function renderNPCTab(entry, tabName)
	local panel = entry.panel
	entry.selectedTab = tabName
	highlightTab(entry.tabButtons, tabName)
	panel.clear()

	local shown = 0
	for _, key in ipairs(entry.keys) do
		if categoryOf(key) == tabName then
			shown += 1
			panel.addLabel(key, COLORS.HEADER, true)
			panel.addLabel(entry.profile[key], COLORS.VALUE, false)
		end
	end

	if shown == 0 then
		panel.addLabel("Nothing scanned in this category.", COLORS.DIM, false)
	end
end

local function openNPCMenu(entry)
	if not entry.panel then
		local panel = createPanel("NPC" .. entry.index, entry.label, true)
		panel.setStatus(entry.summary)
		panel.back.Activated:Connect(function()
			showPanel(mainPanel)
		end)
		entry.panel = panel
		entry.selectedTab = TABS[1]
		entry.tabButtons = buildTabs(panel, TABS, function(tabName)
			renderNPCTab(entry, tabName)
		end)
	end

	renderNPCTab(entry, entry.selectedTab)
	showPanel(entry.panel)
end

local function renderMain()
	mainPanel.clear()
	mainPanel.setStatus(#entries .. " NPCs scanned")

	mainPanel.addButton("Refresh scan", COLORS.BUTTON_ACTIVE, function()
		refresh()
	end)
	if #entries >= 2 then
		mainPanel.addButton("Compare all NPCs", COLORS.BUTTON_ACTIVE, openCompare)
	end

	if #entries == 0 then
		mainPanel.addLabel("No NPCs found. Make sure they're in Workspace (or tagged, if you set TAG).", COLORS.DIM, false)
		return
	end

	for _, entry in ipairs(entries) do
		mainPanel.addButton(entry.label .. "   ·   " .. entry.summary, COLORS.BUTTON, function()
			openNPCMenu(entry)
		end)
	end
end

----------------------------------------------------------------
-- Scan and toggle
----------------------------------------------------------------

function refresh()
	for _, entry in ipairs(entries) do
		if entry.panel then
			entry.panel.frame:Destroy()
		end
	end

	entries = {}
	for i, model in ipairs(findNPCs()) do
		local profile = buildProfile(model)
		local keys = {}
		for key in pairs(profile) do
			table.insert(keys, key)
		end
		table.sort(keys)

		local humanoid = model:FindFirstChildOfClass("Humanoid")
		table.insert(entries, {
			index = i,
			label = model.Name .. " #" .. i,
			profile = profile,
			keys = keys,
			summary = profile["Humanoid: RigType"] .. "  |  " .. #humanoid:GetAccessories() .. " accessories",
		})
	end

	renderMain()
end

local function toggleMenu()
	if isOpen() then
		hideAll()
	else
		refresh()
		showPanel(mainPanel)
	end
end

UserInputService.InputBegan:Connect(function(input, gameProcessed)
	if not gameProcessed and input.KeyCode == CONFIG.TOGGLE_KEY then
		toggleMenu()
	end
end)
