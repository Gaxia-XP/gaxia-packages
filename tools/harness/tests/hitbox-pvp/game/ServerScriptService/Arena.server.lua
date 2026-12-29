local Hitbox = require(game:GetService("ServerStorage").__GaxPkgs_Server).Hitbox
_G.Hitbox = Hitbox
_G.results = {}
Hitbox.Define("Sword", {
	Size = Vector3.new(4, 5, 7), Offset = CFrame.new(0, 0, -3.5), Duration = 0.2, Cooldown = 0.3,
	OnHit = function(_, thing: Instance)
		table.insert(_G.results, thing.Name)
	end,
})
Hitbox.OnRejected:Connect(function(_, reason: string)
	table.insert(_G.results, reason)
end)
