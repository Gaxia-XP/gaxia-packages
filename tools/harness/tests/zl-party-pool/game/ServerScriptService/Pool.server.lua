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
		if row.value.left ~= true then -- Unqueue marks a party out of the queue
			out[row.key] = row.value
		end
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

-- In Studio ReserveServer always fails: matching still works (no access code), so the flow can
-- be tested there.
local Teleport = GaxiaServer.Teleport
local realReserve = Teleport.ReserveServer
Teleport.ReserveServer = function()
	return nil, nil, "ReserveServer is not available in Studio"
end
Memory.MapSet(
	"mm2_studio",
	"s:a",
	{ partyId = "a", jobId = "s", memberIds = { 1 }, size = 1, placeId = 1 },
	120,
	1
)
Memory.MapSet(
	"mm2_studio",
	"s:b",
	{ partyId = "b", jobId = "s", memberIds = { 2 }, size = 1, placeId = 1 },
	120,
	2
)
local studioMatch = Party.PollMatch("studio", 2)
Teleport.ReserveServer = realReserve
check(
	studioMatch ~= nil and studioMatch.accessCode == nil,
	"in Studio a match does not form when ReserveServer fails"
)

print(if #failed == 0 then "[Pool] ok" else "[Pool] FAIL: " .. table.concat(failed, " | "))
