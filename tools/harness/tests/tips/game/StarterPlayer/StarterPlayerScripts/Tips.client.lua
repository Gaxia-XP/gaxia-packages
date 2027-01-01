local Gaxia = require(game:GetService("ReplicatedStorage").__GaxPkgs)
local Tips = Gaxia.Tips
local gui = game:GetService("Players").LocalPlayer:WaitForChild("PlayerGui")

local screen = Instance.new("ScreenGui")
screen.Name = "Hud"
screen.Parent = gui
local function button(name: string, y: number): TextButton
	local b = Instance.new("TextButton")
	b.Name = name
	b.Size = UDim2.fromOffset(100, 40)
	b.Position = UDim2.fromOffset(300, y)
	b.Parent = screen
	return b
end
-- the game's own look, inside a frame that is moved and scaled
local holder = Instance.new("Frame")
holder.Position = UDim2.fromOffset(50, 30)
holder.Size = UDim2.fromOffset(800, 500)
holder.Parent = screen
local scale = Instance.new("UIScale")
scale.Scale = 0.5
scale.Parent = holder
local label = Instance.new("TextLabel")
label.Parent = holder
local arrow = Instance.new("Frame")
arrow.Size = UDim2.fromOffset(40, 40)
arrow.Parent = holder

local G = _G :: any
G.Tips = Tips
G.buttons = { Low = button("Low", 300), High = button("High", 0) }
G.label, G.arrow = label, arrow
G.now = { Watch = false }
G.shown = {}
Tips.Shown:Connect(function(id)
	table.insert(G.shown, id)
end)
Tips.Define({
	{ Id = "Broken", Text = "x", When = function(): boolean
		error("oops")
	end },
	{ Id = "Watch", Text = "Look up", Seconds = 3, When = function(): boolean
		return G.now.Watch
	end },
	{ Id = "Press", Text = function(): string
		return "Press it"
	end, Target = G.buttons.Low },
	{ Id = "Top", Text = "Up here", Target = function()
		return G.buttons.High
	end },
	{ Id = "Place", Text = "There", Target = Vector3.new(0, 5, 0) },
}, { Frame = label, Label = label, Arrow = arrow })
G.beforeAnswer = Tips.GetCurrent()
