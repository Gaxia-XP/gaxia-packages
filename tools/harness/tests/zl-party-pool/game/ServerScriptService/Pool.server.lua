local GaxiaServer = require(game:GetService("ServerStorage").__GaxPkgs_Server)
local Party, Memory = GaxiaServer.Party, GaxiaServer.Memory

local failed: { string } = {}
local function check(ok: boolean, what: string)
	if not ok then
		table.insert(failed, what)
	end
end
local function pool(): { [string]: any }
	local out = {}
	for _, row in Memory.MapRange("mm2_Duel", 50, true) do
		out[row.key] = row.value
	end
	return out
end
local function count(t: { [string]: any }): number
	local n = 0
	for _ in t do
		n += 1
	end
	return n
end

local id = Party.Create({ UserId = 1, Name = "Ann" } :: any) :: string
check(Party.QueueForMatch(id, "Duel", 1) == true, "QueueForMatch failed")
local ownKey, own = next(pool())
check(ownKey ~= id, `the pool key is only the local party id ({id})`)
check(
	own.partyId == id and own.jobId == game.JobId,
	"the entry does not say which server the party is on"
)

-- The same party id, queued on another server: what that server's QueueForMatch writes.
local otherKey = string.gsub(ownKey :: string, game.JobId, "other-server", 1)
Memory.MapSet(
	"mm2_Duel",
	otherKey,
	{ partyId = id, memberIds = { 2 }, size = 1, placeId = 1, jobId = "other-server" },
	120,
	1
)
check(count(pool()) == 2, "another server's party with the same id replaced this one")

Party.Unqueue(id, "Duel")
local left = pool()
check(count(left) == 1 and left[otherKey] ~= nil, "Unqueue removed another server's party")

Party.QueueForMatch(id, "Duel", 1)
local match = Party.PollMatch("Duel", 2)
check(match ~= nil and #match.parties == 2, "PollMatch did not match the two parties")
check(count(pool()) == 0, "PollMatch left matched parties in the pool")

print(if #failed == 0 then "[Pool] ok" else "[Pool] FAIL: " .. table.concat(failed, " | "))
