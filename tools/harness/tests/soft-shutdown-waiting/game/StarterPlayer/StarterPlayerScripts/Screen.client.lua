local Gaxia = require(game:GetService("ReplicatedStorage").__GaxPkgs)
Gaxia.SoftShutdown.OnMoving(function(stage)
	print("[SoftShutdown] client", stage)
end)
