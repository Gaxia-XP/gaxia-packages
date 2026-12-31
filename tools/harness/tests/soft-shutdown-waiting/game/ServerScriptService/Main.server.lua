local GaxiaServer = require(game:GetService("ServerStorage").__GaxPkgs_Server)
local SoftShutdown = GaxiaServer.SoftShutdown
local sent: { string } = {}
SoftShutdown.SetTransport({
	ToPublic = function(player: Player): boolean
		table.insert(sent, `{player.Name}@{math.round(os.clock())}`)
		return #sent > 1 -- the first try is refused
	end,
})
SoftShutdown.Start({ HoldSeconds = 3, RetryAfter = 2 })
_G.sent = sent
_G.dataStarted = function()
	return GaxiaServer.IsEnabled("Data")
end
if SoftShutdown.IsWaitingServer() then
	return
end
print("game started")
