-- LocalScript inside StarterPlayer > StarterPlayerScripts
local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")

local CONFIG = {
	Enabled = true, -- set to false to turn the overlay off completely
	ToggleKeys = {
		[Enum.KeyCode.F9] = true,
		[Enum.KeyCode.ButtonStart] = true, -- gamepad
	},
}

if not CONFIG.Enabled then
	return
end

local playerGui = Players.LocalPlayer:WaitForChild("PlayerGui")

local gui = Instance.new("ScreenGui")
gui.Name = "Blackout"
gui.IgnoreGuiInset = true
gui.ResetOnSpawn = false
gui.DisplayOrder = 999999
gui.Enabled = true
gui.Parent = playerGui

local cover = Instance.new("Frame")
cover.Size = UDim2.fromScale(1, 1)
cover.BackgroundColor3 = Color3.new(0, 0, 0)
cover.BorderSizePixel = 0
cover.Active = true
cover.Parent = gui

UserInputService.InputBegan:Connect(function(input)
	if CONFIG.ToggleKeys[input.KeyCode] then
		gui.Enabled = not gui.Enabled
	end
end)
