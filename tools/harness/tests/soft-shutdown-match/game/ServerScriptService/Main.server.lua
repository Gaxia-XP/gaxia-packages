local GaxiaServer = require(game:GetService("ServerStorage").__GaxPkgs_Server)
local SoftShutdown = GaxiaServer.SoftShutdown
SoftShutdown.SetTransport({
	ToPublic = function(player: Player): boolean
		print("sent away", player.Name)
		return true
	end,
})
SoftShutdown.Start({ HoldSeconds = 1 })
if not SoftShutdown.IsWaitingServer() then
	print("[SoftShutdown] match started")
end
