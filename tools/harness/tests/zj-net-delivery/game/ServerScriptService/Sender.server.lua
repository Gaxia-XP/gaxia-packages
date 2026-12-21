local Players = game:GetService("Players")
local ServerStorage = game:GetService("ServerStorage")
local Net = require(game:GetService("ReplicatedStorage").__GaxPkgs).Net

Net.DeclareEvent("Seq")
Net.DeclareEvent("Early")
Net.DeclareEvent("Refs")
Net.DeclareEvent("Fx", { unreliable = true })
Net.DeclareEvent("Inventory")
Net.DeclareEvent("Hit")
Net.DeclareEvent("BigFx", { unreliable = true })

-- An answer must not overtake the message its handler fired before returning.
local inventory = 0
Net.Server.RegisterFunction("Buy", {
	schema = function(payload)
		return type(payload) == "table"
	end,
	handler = function(context)
		inventory += 1
		Net.FireClient(context.player, "Inventory", inventory)
		return inventory
	end,
})

local hidden = Instance.new("Part")
hidden.Name = "HiddenFromClients"
hidden.Parent = ServerStorage

local player = Players.PlayerAdded:Wait()
task.wait(1)
-- Sent before the client connects its handler (it waits 3 s).
Net.FireClient(player, "Early", "first", { n = 1 })
Net.FireClient(player, "Early", "second", { n = 2 })
task.wait(4)
for i = 1, 60 do
	Net.FireAllClients("Seq", i)
end
Net.FireClient(
	player,
	"Refs",
	hidden,
	workspace,
	Vector3.new(1.5, -2, 3),
	{ deep = { list = { 1, "two", true } } },
	CFrame.new(1, 2, 3)
)
Net.FireAllClients("Fx", "spark", 12.5, CFrame.new(4, 5, 6))
-- Fired, then destroyed in the same frame: the client still gets the Instance.
local projectile = Instance.new("Part")
projectile.Name = "Projectile"
projectile.Parent = workspace
Net.FireAllClients("Hit", projectile)
-- Too big for an unreliable remote once its CFrames are counted: it must go reliably.
local path = {}
for i = 1, 100 do
	path[i] = CFrame.new(i, 0, 0) * CFrame.Angles(0, i, 0)
end
Net.FireAllClients("BigFx", path)
projectile:Destroy()
