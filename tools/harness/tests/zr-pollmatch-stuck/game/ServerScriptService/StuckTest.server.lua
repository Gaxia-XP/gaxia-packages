local GaxiaServer = require(game:GetService("ServerStorage").__GaxPkgs_Server)
local Party, Memory = GaxiaServer.Party, GaxiaServer.Memory
local realUpdate = Memory.MapUpdate

local failed: { string } = {}
local function check(ok: boolean, what: string)
	if not ok then
		table.insert(failed, what)
	end
end
local function has(match: any, partyId: string): boolean
	for _, entry in (if match then match.parties else {}) do
		if entry.partyId == partyId then
			return true
		end
	end
	return false
end
local function mark(map: string, key: string, token: string)
	realUpdate(map, key, function(current: any)
		current.claim, current.claimUntil, current.taken = token, os.time() + 30, true
		return current, os.time()
	end, 120)
end

-- 1. Server A took X, then died before it removed X. X's server keeps re-queuing X.
local x = Party.Create({ UserId = 1, Name = "Xan" } :: any) :: string
Party.QueueForMatch(x, "s", 1)
mark("mm2_s", `{game.JobId}:{x}`, "dead:1")
local xMatched = false
for round = 1, 10 do
	task.wait(30)
	Party.QueueForMatch(x, "s", 1)
	Memory.MapSet(
		"mm2_s",
		`other:y{round}`,
		{
			partyId = `y{round}`,
			jobId = "other",
			memberIds = { 100 + round },
			size = 1,
			placeId = 1,
		},
		120,
		os.time() + 1
	)
	xMatched = xMatched or has(Party.PollMatch("s", 2), x)
end
check(xMatched, "a party taken by a server that died is never matched again")

-- 2. Server A has taken Z. Z's server re-queues Z, and that MemoryStore update fails.
local z = Party.Create({ UserId = 2, Name = "Zed" } :: any) :: string
Party.QueueForMatch(z, "w", 1)
mark("mm2_w", `{game.JobId}:{z}`, "A:tok")
Memory.MapUpdate = function()
	Memory.MapUpdate = realUpdate
	return false, nil
end
Party.QueueForMatch(z, "w", 1)
Memory.MapUpdate = realUpdate
Memory.MapSet(
	"mm2_w",
	"other:q",
	{ partyId = "q", jobId = "other", memberIds = { 50 }, size = 1, placeId = 1 },
	120,
	os.time() + 1
)
check(
	not has(Party.PollMatch("w", 2), z),
	"a failed re-queue cleared another server's take: the party went to two matches"
)

-- 3. A player joins party G while a poll is taking it.
local g = Party.Create({ UserId = 3, Name = "Gus" } :: any) :: string
Party.QueueForMatch(g, "g", 1)
Memory.MapSet(
	"mm2_g",
	"other:h",
	{ partyId = "h", jobId = "other", memberIds = { 60 }, size = 1, placeId = 1 },
	120,
	os.time() + 5
)
local updates = 0
Memory.MapUpdate = function(...)
	local a, b = realUpdate(...)
	updates += 1
	if updates == 1 then
		Party.Join({ UserId = 4, Name = "Gia" } :: any, g)
		Party.QueueForMatch(g, "g", 1)
	end
	return a, b
end
local gMatch = Party.PollMatch("g", 2)
Memory.MapUpdate = realUpdate
-- Count G's real members, not the ones the poll read before G grew.
local players = 0
for _, entry in (if gMatch then gMatch.parties else {}) do
	players += if entry.partyId == g then #Party.GetMembers(g) else #entry.memberIds
end
check(gMatch == nil or players == 2, `a match for 2 players has {players} players`)

-- 4. MemoryStore retries the re-queue's transform: first on a taken copy, then on the real one.
local r = Party.Create({ UserId = 5, Name = "Rae" } :: any) :: string
Party.QueueForMatch(r, "r", 1)
local rKey = `{game.JobId}:{r}`
Memory.MapUpdate = function(map: string, key: string, transform: any, ttl: number)
	if key == rKey then
		local stale = table.clone(Memory.MapGet(map, key))
		stale.claim, stale.claimUntil, stale.taken = "other:T", os.time() + 30, true
		transform(stale, 1) -- a first attempt that lost a conflict
	end
	return realUpdate(map, key, transform, ttl)
end
Party.QueueForMatch(r, "r", 1)
Memory.MapUpdate = realUpdate
local rEntry = Memory.MapGet("mm2_r", rKey)
check(
	rEntry.claim == nil and rEntry.taken == nil,
	"a retried re-queue wrote another attempt's claim"
)

print(if #failed == 0 then "[Stuck] ok" else "[Stuck] FAIL: " .. table.concat(failed, " | "))
