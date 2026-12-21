local MemoryStoreService = game:GetService("MemoryStoreService")
local GaxiaServer = require(game:GetService("ServerStorage").__GaxPkgs_Server)
local Party, Memory = GaxiaServer.Party, GaxiaServer.Memory

local failed: { string } = {}
local function check(ok: boolean, what: string)
	if not ok then
		table.insert(failed, what)
	end
end

local x: string
_G.removalAndRequeue = function()
	-- 1. The match forms, but MemoryStore fails to remove its parties.
	for i = 1, 2 do
		Memory.MapSet(
			"mm2_r",
			`s:r{i}`,
			{
				partyId = `r{i}`,
				jobId = "s",
				memberIds = { i },
				size = 1,
				placeId = 1,
				expireAt = os.time() + 120,
			},
			120,
			i
		)
	end
	local realRemove = Memory.MapRemove
	Memory.MapRemove = function()
		return true -- what the wrapper answers when RemoveAsync errors
	end
	check(Party.PollMatch("r", 2) ~= nil, "test setup: the first match did not form")
	Memory.MapRemove = realRemove

	-- 2. A party with 3 s left is queued again (120 s) between a poll's read and its claims;
	-- that poll then fails on another party.
	x = Party.Create({ UserId = 77, Name = "Xia" } :: any) :: string
	Memory.MapSet(
		"mm2_t",
		`{game.JobId}:{x}`,
		{
			partyId = x,
			jobId = game.JobId,
			memberIds = { 77 },
			size = 1,
			placeId = 1,
			expireAt = os.time() + 3,
		},
		3,
		1
	)
	Memory.MapSet(
		"mm2_t",
		"o:t2",
		{
			partyId = "t2",
			jobId = "o",
			memberIds = { 2 },
			size = 1,
			placeId = 1,
			expireAt = os.time() + 120,
		},
		120,
		2
	)
	local realRange, realUpdate = Memory.MapRange, Memory.MapUpdate
	Memory.MapRange = function(...)
		local rows = realRange(...)
		Memory.MapRange = realRange
		Party.QueueForMatch(x, "t", 1)
		return rows
	end
	Memory.MapUpdate = function(map: string, key: string, transform: any, ttl: number)
		if key == "o:t2" then
			return true, nil -- another server claimed t2 just now
		end
		return realUpdate(map, key, transform, ttl)
	end
	check(Party.PollMatch("t", 2) == nil, "test setup: the poll did not fail")
	Memory.MapUpdate = realUpdate
end

_G.afterWait = function()
	check(Party.PollMatch("r", 2) == nil, "parties whose removal failed were matched again")
	check(
		Memory.MapGet("mm2_t", `{game.JobId}:{x}`) ~= nil,
		"a party queued again for 120 s left the pool after a failed poll"
	)
end

_G.failOnce = function()
	Memory.MapRange("mm2_any", 1, true) -- errors: Gaxia.Memory switches to its local copy for 60 s
end

_G.queueAfterError = function()
	local q = Party.Create({ UserId = 88, Name = "Quin" } :: any) :: string
	local ok = Party.QueueForMatch(q, "o", 1)
	local shared = MemoryStoreService:GetSortedMap("mm2_o"):GetAsync(`{game.JobId}:{q}`)
	check(
		ok == true and shared ~= nil,
		`after one MemoryStore error the party was queued only on this server (returned {ok})`
	)
	print(
		if #failed == 0 then "[Failures] ok" else "[Failures] FAIL: " .. table.concat(failed, " | ")
	)
end
