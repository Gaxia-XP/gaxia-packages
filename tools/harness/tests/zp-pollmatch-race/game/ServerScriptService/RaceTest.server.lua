local GaxiaServer = require(game:GetService("ServerStorage").__GaxPkgs_Server)
local Party, Memory = GaxiaServer.Party, GaxiaServer.Memory

local failed: { string } = {}
local function check(ok: boolean, what: string)
	if not ok then
		table.insert(failed, what)
	end
end

local function queue(mode: string, sizes: { number })
	for i, size in sizes do
		Memory.MapSet(
			`mm2_{mode}`,
			`server:{mode}{i}`,
			{ partyId = `{mode}{i}`, jobId = "server", memberIds = { i }, size = size, placeId = 1 },
			120,
			i
		)
	end
end
local function left(mode: string): number
	return #Memory.MapRange(`mm2_{mode}`, 50, true)
end
-- Every MemoryStore call yields, so two polls started together read the same pool, like
-- two servers polling at the same moment.
local function pollTogether(mode: string, needed: number): { any }
	local results, done = {}, 0
	for i = 1, 2 do
		task.spawn(function()
			results[i] = Party.PollMatch(mode, needed) or false
			done += 1
		end)
	end
	while done < 2 do
		task.wait()
	end
	return results
end
local function partiesIn(results: { any }): ({ [string]: number }, number)
	local seen, matches = {}, 0
	for _, match in results do
		if match then
			matches += 1
			for _, entry in match.parties do
				seen[entry.partyId] = (seen[entry.partyId] or 0) + 1
			end
		end
	end
	return seen, matches
end

queue("a", { 2, 2 })
local seen, matches = partiesIn(pollTogether("a", 4))
check(matches == 1, `two polls on one possible match made {matches} matches`)
check((seen.a1 or 0) <= 1 and (seen.a2 or 0) <= 1, "a party was put in two matches")
check(left("a") == 0, `{left("a")} parties left in the pool, expected 0`)

queue("b", { 2, 2, 2, 2 })
local first = pollTogether("b", 4)
local again = Party.PollMatch("b", 4)
local all = table.clone(first)
table.insert(all, again or false)
local bSeen, bMatches = partiesIn(all)
local twice = false
for _, n in bSeen do
	twice = twice or n > 1
end
check(not twice, "four parties, three polls: a party was put in two matches")
check(
	bMatches == 2 and left("b") == 0,
	`four parties of 2 gave {bMatches} matches and left {left("b")}`
)

-- A server claimed these parties, then died before it removed them.
local now = os.time()
Memory.MapSet("mm2_c", "dead:c1", {
	partyId = "c1",
	jobId = "dead",
	memberIds = { 1 },
	size = 2,
	placeId = 1,
	claim = "dead:1",
	claimUntil = now - 1,
}, 120, 1)
Memory.MapSet("mm2_c", "dead:c2", {
	partyId = "c2",
	jobId = "dead",
	memberIds = { 2 },
	size = 2,
	placeId = 1,
	claim = "dead:1",
	claimUntil = now - 1,
}, 120, 2)
check(Party.PollMatch("c", 4) ~= nil, "parties whose claim ran out are never matched again")
Memory.MapSet("mm2_d", "busy:d1", {
	partyId = "d1",
	jobId = "busy",
	memberIds = { 1 },
	size = 2,
	placeId = 1,
	claim = "busy:1",
	claimUntil = now + 60,
}, 120, 1)
queue("d", { 2 })
check(
	Party.PollMatch("d", 4) == nil and left("d") == 2,
	"a party another server is claiming right now was matched"
)

-- Server A has claimed X and Y and is finishing its match. Right then X's own server queues
-- X again (to keep it in the pool), and server B polls.
local x = Party.Create({ UserId = 31, Name = "Xan" } :: any) :: string
Party.QueueForMatch(x, "e", 1) -- sort key: os.time(), so queued after these two would be newer
for i = 1, 2 do
	Memory.MapSet(
		"mm2_e",
		`server:e{i}`,
		{ partyId = `e{i}`, jobId = "server", memberIds = { i }, size = 1, placeId = 1 },
		120,
		os.time() + i
	)
end
local realUpdate = Memory.MapUpdate
local updates, inside = 0, false
local bMatch: any = nil
Memory.MapUpdate = function(...)
	local a, b = realUpdate(...)
	updates += 1
	if updates == 2 and not inside then -- A's second claim is done
		inside = true
		Party.QueueForMatch(x, "e", 1)
		bMatch = Party.PollMatch("e", 2) or false
	end
	return a, b
end
local aMatch = Party.PollMatch("e", 2)
Memory.MapUpdate = realUpdate
local eSeen = partiesIn({ aMatch or false, bMatch or false })
check(
	aMatch ~= nil and eSeen[x] ~= nil,
	"test setup: server A did not take X (test needs an update)"
)
check(
	(eSeen[x] or 0) <= 1,
	"a party queued again during another server's match went to two matches"
)

-- A party's queue time runs out on time, even when polls keep claiming and releasing it.
Memory.MapSet("mm2_f", "s:f1", {
	partyId = "f1",
	jobId = "s",
	memberIds = { 1 },
	size = 1,
	placeId = 1,
	expireAt = os.time() + 3,
}, 3, 1)
Memory.MapSet("mm2_f", "busy:f2", {
	partyId = "f2",
	jobId = "busy",
	memberIds = { 2 },
	size = 1,
	placeId = 1,
	claim = "busy:1",
	claimUntil = os.time() + 60,
}, 120, 2)
Memory.MapSet(
	"mm2_f",
	"s:f3",
	{ partyId = "f3", jobId = "s", memberIds = { 3 }, size = 1, placeId = 1 },
	120,
	3
)
Memory.MapUpdate = function(map: string, key: string, transform: any, ttl: number)
	if key == "s:f3" then -- f3 was claimed by another server just now
		return true, nil
	end
	return realUpdate(map, key, transform, ttl)
end
Party.PollMatch("f", 2)
Memory.MapUpdate = realUpdate
task.wait(5)
-- f1's queue time is over: a new poll must not match it (MemoryStore may still hold it).
Memory.MapSet(
	"mm2_f",
	"s:f4",
	{ partyId = "f4", jobId = "s", memberIds = { 4 }, size = 1, placeId = 1 },
	120,
	4
)
local late = Party.PollMatch("f", 2)
check(
	not (late and partiesIn({ late }).f1),
	"a claim and release gave a party more time in the queue"
)

print(if #failed == 0 then "[Race] ok" else "[Race] FAIL: " .. table.concat(failed, " | "))
