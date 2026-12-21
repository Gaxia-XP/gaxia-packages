local GaxiaServer = require(game:GetService("ServerStorage").__GaxPkgs_Server)
local Party, Memory = GaxiaServer.Party, GaxiaServer.Memory

local failed: { string } = {}
local function check(ok: boolean, what: string)
	if not ok then
		table.insert(failed, what)
	end
end

-- Queues parties of these sizes, oldest first, in pool `mode` (as QueueForMatch writes them).
local function queue(mode: string, sizes: { number })
	for i, size in sizes do
		local members = {}
		for m = 1, size do
			table.insert(members, i * 100 + m)
		end
		Memory.MapSet(`mm2_{mode}`, `server:{mode}{i}`, {
			partyId = `{mode}{i}`,
			jobId = "server",
			memberIds = members,
			size = size,
			placeId = 1,
		}, 120, i)
	end
end
local function picked(match: any): string
	if not match then
		return "none"
	end
	local ids = {}
	for _, entry in match.parties do
		table.insert(ids, entry.partyId)
	end
	return table.concat(ids, ",")
end
local function left(mode: string): number
	return #Memory.MapRange(`mm2_{mode}`, 50, true)
end

queue("a", { 3, 2, 2 })
local a = Party.PollMatch("a", 4)
check(picked(a) == "a2,a3", `3, 2, 2 for 4 players took {picked(a)}`)
check(left("a") == 1, `{left("a")} parties left in pool a, expected 1 (the 3)`)

queue("b", { 3, 2, 1 })
check(
	picked(Party.PollMatch("b", 4)) == "b1,b3",
	"3, 2, 1 for 4 players: the oldest party is not taken"
)

queue("c", { 5, 2, 2 })
check(picked(Party.PollMatch("c", 4)) == "c2,c3", "a party larger than the match is taken")

queue("d", { 3, 3 })
check(
	Party.PollMatch("d", 4) == nil and left("d") == 2,
	"3, 3 for 4 players: no exact match, both stay queued"
)

queue("e", { 1, 1, 1, 1, 1 })
check(picked(Party.PollMatch("e", 4)) == "e1,e2,e3,e4", "five solo players: not the oldest four")

queue("f", { 1, 2, 3, 1 })
check(
	picked(Party.PollMatch("f", 4)) == "f1,f2,f4",
	"1, 2, 3, 1 for 4 players: an older party waits while a newer one is taken"
)
queue("g", { 2, 3, 5, 2 })
check(
	picked(Party.PollMatch("g", 7)) == "g1,g2,g4",
	"2, 3, 5, 2 for 7 players: an older party waits while a newer one is taken"
)
-- Queue order is the sort key, not the key: here the newest party has the smallest key.
Memory.MapSet(
	"mm2_k",
	"z-old",
	{ partyId = "old", jobId = "server", memberIds = { 1 }, size = 2, placeId = 1 },
	120,
	1
)
Memory.MapSet(
	"mm2_k",
	"m-mid",
	{ partyId = "mid", jobId = "server", memberIds = { 2 }, size = 2, placeId = 1 },
	120,
	2
)
Memory.MapSet(
	"mm2_k",
	"a-new",
	{ partyId = "new", jobId = "server", memberIds = { 3 }, size = 2, placeId = 1 },
	120,
	3
)
check(picked(Party.PollMatch("k", 4)) == "old,mid", "the parties queued first are not taken first")
queue("h", { 2, 2 })
local started = os.clock()
check(
	Party.PollMatch("h", math.huge) == nil
		and Party.PollMatch("h", 1e9) == nil
		and Party.PollMatch("h", 2.5) == nil,
	"an impossible match size matched"
)
check(os.clock() - started < 0.5, "an impossible match size takes too long")

print(
	if #failed == 0 then "[PollMatch] ok" else "[PollMatch] FAIL: " .. table.concat(failed, " | ")
)
