local Gaxia = require(game:GetService("ReplicatedStorage").__GaxPkgs)
local screen = Instance.new("ScreenGui")
screen.Parent = game:GetService("Players").LocalPlayer:WaitForChild("PlayerGui")
local swing = Instance.new("TextButton")
swing.Name = "Swing"
swing.Size = UDim2.fromOffset(80, 80)
swing.Parent = screen
local G = _G :: any
G.sent = {}
G.used = {}
G.controls = Gaxia.WreckingCrane.StartControls({
	Swing = swing,
	Send = function(turn: number, hoist: number, push: boolean)
		table.insert(G.sent, `{turn} {hoist} {push}`)
	end,
	OnUsed = function(control: string)
		table.insert(G.used, control)
	end,
})
