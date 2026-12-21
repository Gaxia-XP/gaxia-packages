local GaxiaServer = require(game:GetService("ServerStorage").__GaxPkgs_Server)
local Party, Memory = GaxiaServer.Party, GaxiaServer.Memory

local first: string, second: string
_G.queueDuringOutage = function()
	first = Party.Create({ UserId = 41, Name = "Ana" } :: any) :: string
	second = Party.Create({ UserId = 42, Name = "Ben" } :: any) :: string
	Party.QueueForMatch(first, "o", 1)
	print(`[Outage] queued during the outage, fallback {Memory.IsUsingFallback()}`)
end
_G.pollAfterOutage = function()
	Party.QueueForMatch(second, "o", 1)
	local back = not Memory.IsUsingFallback()
	local match = Party.PollMatch("o", 2)
	local ids = {}
	for _, entry in (if match then match.parties else {}) do
		table.insert(ids, entry.partyId)
	end
	table.sort(ids)
	local ok = back and table.concat(ids, ",") == `{first},{second}`
	print(
		`[Outage] {if ok then "ok" else "FAIL"}: store back {back}, matched {table.concat(ids, ",")}`
	)
end
