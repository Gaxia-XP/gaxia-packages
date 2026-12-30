-- A saw that runs along X through the players' spawn point. Attributes: Speed (studs/s), CrossAt (os.clock time
-- at which it is in the middle), Place (stand still at this X instead).
local Hitbox = require(game:GetService("ServerStorage").__GaxPkgs_Server).Hitbox

local saw = Instance.new("Part")
saw.Name = "Saw"
saw.Anchored = true
saw.Size = Vector3.new(2, 2, 2)
saw.CFrame = CFrame.new(-500, 5, 0)
saw.Parent = workspace

_G.touches = {} -- os.clock() of every touch
_G.saw = saw
_G.Hitbox = Hitbox
_G.trap = function(size: Vector3)
	if _G.untrack then
		_G.untrack()
	end
	saw.Size = size
	_G.untrack = Hitbox.Track(saw, {
		OnTouch = function(player: Player)
			assert(player.Name == "Player1")
			table.insert(_G.touches, os.clock())
		end,
	})
end
_G.trap(saw.Size)
game:GetService("RunService").Heartbeat:Connect(function()
	local place, crossAt = workspace:GetAttribute("Place"), workspace:GetAttribute("CrossAt")
	if place then
		saw.CFrame = CFrame.new(place, 5, 0)
	elseif crossAt then
		saw.CFrame = CFrame.new(workspace:GetAttribute("Speed") * (os.clock() - crossAt), 5, 0)
	end
end)
