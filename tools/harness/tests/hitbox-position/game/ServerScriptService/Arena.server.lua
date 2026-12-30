local Hitbox = require(game:GetService("ServerStorage").__GaxPkgs_Server).Hitbox
_G.Hitbox = Hitbox
-- A still trap where the player really stands; PlayersIn on it says whether the server judges them there.
local trap = Instance.new("Part")
trap.Name = "Trap"
trap.Anchored = true
trap.CFrame = CFrame.new(0, 5, 0)
trap.Parent = workspace
Hitbox.Track(trap)
_G.here = function(): boolean
	return #Hitbox.PlayersIn(trap, CFrame.identity, Vector3.new(4, 4, 4)) == 1
end
