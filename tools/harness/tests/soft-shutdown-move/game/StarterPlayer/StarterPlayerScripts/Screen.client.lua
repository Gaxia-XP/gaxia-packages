local Gaxia = require(game:GetService("ReplicatedStorage").__GaxPkgs)
if Gaxia.SoftShutdown.GetStage() ~= nil then
	print("[SoftShutdown] FAIL: moving before anything happened")
end
Gaxia.SoftShutdown.OnMoving(function(stage)
	print("[SoftShutdown] client", stage)
end)
