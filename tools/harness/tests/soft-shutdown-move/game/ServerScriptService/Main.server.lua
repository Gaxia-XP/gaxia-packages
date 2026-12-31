local GaxiaServer = require(game:GetService("ServerStorage").__GaxPkgs_Server)
local SoftShutdown, Teleport = GaxiaServer.SoftShutdown, GaxiaServer.Teleport

-- What GaxiaServer.Teleport is asked to do, instead of Roblox.
local log = { reserves = 0, groups = {} :: { any }, stage = "" }
Teleport.ReserveServer = function()
	log.reserves += 1
	if log.reserves < 3 then
		return nil, nil, "HTTP 500" -- Roblox has a short problem
	end
	return "code-" .. log.reserves, "id", nil
end
Teleport.ToPrivate = function(players: any, _placeId: number, code: string, opts: any)
	table.insert(log.groups, { count = #players, first = players[1].Name, code = code, marked = opts.Data.GaxiaSoftShutdown, at = os.clock() })
	return #log.groups ~= 1, "refused" -- the first group teleport is refused as well
end

SoftShutdown.Start({
	MaxWait = 25,
	RetryAfter = 1,
	OnMoving = function(stage: string)
		log.stage ..= stage
	end,
})
_G.log = log
print("waiting server?", SoftShutdown.IsWaitingServer())
