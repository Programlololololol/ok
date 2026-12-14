local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")
local VirtualUser = game:GetService("VirtualUser")

if not UserInputService.TouchEnabled then
	return
end

task.spawn(function()
	while true do
		task.wait(60)

		local viewport = workspace.CurrentCamera.ViewportSize
		local tapPosition = Vector2.new(viewport.X / 2, 80) -- top-center, below the top bar

		VirtualUser:CaptureController()
		VirtualUser:ClickButton1(tapPosition)
	end
end)
