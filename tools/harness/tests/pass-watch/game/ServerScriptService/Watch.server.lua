local GaxiaServer = require(game:GetService("ServerStorage").__GaxPkgs_Server)
local Monetization = GaxiaServer.Monetization

local failed: { string } = {}
local seen: { string } = {}
Monetization.OnGamePassOwned:Connect(function(player, passId, justBought)
	table.insert(seen, `{player.UserId}:{passId}:{if justBought then "bought" else "had"}`)
end)
Monetization.WatchGamePasses({ 501, 502 })
Monetization.WatchGamePasses({ 502, 0 / 0 == 0 and 1 or 503 })

_G.expect = function(label, want)
	table.sort(seen)
	local got = table.concat(seen, " ")
	if got ~= want then
		table.insert(failed, `{label}: "{got}", expected "{want}"`)
	end
	table.clear(seen)
end
_G.finish = function()
	print(if #failed == 0 then "[Watch] ok" else "[Watch] FAIL: " .. table.concat(failed, " | "))
end
