local Hitbox = require(game:GetService("ServerStorage").__GaxPkgs_Server).Hitbox
local dummy = Instance.new("Part")
dummy.Anchored = true
dummy.CFrame = CFrame.new(0, 5, -4)
dummy.Parent = workspace
Hitbox.Track(dummy)
_G.hits, _G.refused = 0, {}
Hitbox.Define("Sword", {
	Size = Vector3.new(6, 5, 7), Offset = CFrame.new(0, 0, -3.5), Delay = 0.2, Duration = 0.15, Cooldown = 0.5,
	OnHit = function()
		_G.hits += 1
	end,
})
Hitbox.OnRejected:Connect(function(_, reason: string)
	table.insert(_G.refused, reason)
end)
