local Gaxia = require(game:GetService("ReplicatedStorage").__GaxPkgs)
local GaxiaServer = require(game:GetService("ServerStorage").__GaxPkgs_Server)
local Economy = GaxiaServer.Economy

Gaxia.Net.OnInvoke("GetCoins", function(player)
	local stats = player:FindFirstChild("leaderstat") -- BUG: typo, stats is nil
	return stats.Coins.Value
end)
