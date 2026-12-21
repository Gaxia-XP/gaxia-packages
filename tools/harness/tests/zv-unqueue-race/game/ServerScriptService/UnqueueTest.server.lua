local GaxiaServer = require(game:GetService("ServerStorage").__GaxPkgs_Server)
local Party, Memory = GaxiaServer.Party, GaxiaServer.Memory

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
-- Queued = a poll could still take it (not gone, not marked left by Unqueue).
local function queued(mode: string, partyId: string): boolean
	local v = Memory.MapGet(`mm2_{mode}`, `{game.JobId}:{partyId}`)
	return v ~= nil and v.left ~= true
end

local nextUserId = 100
local function setup(mode: string): (string, string)
	nextUserId += 2
	local a = Party.Create({ UserId = nextUserId, Name = mode .. "A" } :: any) :: string
	local b = Party.Create({ UserId = nextUserId + 1, Name = mode .. "B" } :: any) :: string
	Party.QueueForMatch(a, mode, 1)
	Party.QueueForMatch(b, mode, 1)
	return a, b
end

-- At each step of a poll, party A's server calls Unqueue(A).
local realGet, realRemove, realUpdate = Memory.MapGet, Memory.MapRemove, Memory.MapUpdate
local steps: { [string]: (string, () -> ()) -> () } = {
	-- after the poll's last check, before it removes the parties
	afterCheck = function(mode, unqueue)
		local gets = 0
		Memory.MapGet = function(...)
			local v = realGet(...)
			gets += 1
			if gets == 2 then
				Memory.MapGet = realGet
				unqueue()
			end
			return v
		end
	end,
	-- while the poll removes the parties
	duringRemove = function(mode, unqueue)
		Memory.MapRemove = function(...)
			Memory.MapRemove = realRemove
			unqueue()
			return realRemove(...)
		end
	end,
	-- after the poll's first claim
	afterClaim = function(mode, unqueue)
		Memory.MapUpdate = function(...)
			local ok, v = realUpdate(...)
			Memory.MapUpdate = realUpdate
			unqueue()
			return ok, v
		end
	end,
}
for _, name in { "afterClaim", "afterCheck", "duringRemove" } do
	local hook = steps[name]
	local a, b = setup(name)
	local left: boolean? = nil
	hook(name, function()
		left = Party.Unqueue(a, name) ~= false
	end)
	local match = Party.PollMatch(name, 2)
	Memory.MapGet, Memory.MapRemove, Memory.MapUpdate = realGet, realRemove, realUpdate
	check(left ~= nil, `{name}: test setup: Unqueue was not called`)
	check(
		not (left and has(match, a)),
		`{name}: Unqueue said the party left, but it is in the match`
	)
	check(
		left or has(match, a),
		`{name}: Unqueue said the party is being matched, but no match has it`
	)
	if left then
		check(not queued(name, a), `{name}: the party is still queued after Unqueue`)
	end
	if not has(match, b) then
		local again = Party.PollMatch(name, 1)
		check(has(again, b) or queued(name, b), `{name}: the other party was lost`)
	end
end

-- No poll running: Unqueue removes the party and says so.
local a = setup("plain")
check(
	Party.Unqueue(a, "plain") ~= false and not queued("plain", a),
	"a plain Unqueue did not remove the party"
)

-- 1. Unqueue said "being matched", then the match fell apart (another party changed).
local c, d = setup("fallsApart")
local cAnswer: any = nil
Memory.MapGet = function(...) -- the poll's final check starts: both changes come first
	Memory.MapGet = realGet
	cAnswer = table.pack(Party.Unqueue(c, "fallsApart"))
	Party.Join({ UserId = 9001, Name = "Extra" } :: any, d)
	Party.QueueForMatch(d, "fallsApart", 1)
	return realGet(...)
end
local apart = Party.PollMatch("fallsApart", 2)
Memory.MapGet = realGet
check(
	cAnswer ~= nil and cAnswer[1] == false and apart == nil,
	"test setup: the match did not fall apart after 'being matched'"
)
check(
	not queued("fallsApart", c),
	"Unqueue said 'being matched', no match formed, and the party is still queued"
)

-- 2. The server that took party E died: E can still leave the queue.
local e = setup("deadTaker")
local eKey = `{game.JobId}:{e}`
realUpdate("mm2_deadTaker", eKey, function(current: any)
	current.claim, current.taken = "dead:tok", true
	current.claimUntil = os.time() + 30 -- runs out long before the party's queue time
	return current, os.time()
end, 120)
Party.Unqueue(e, "deadTaker")
check(
	not queued("deadTaker", e) or Memory.MapGet("mm2_deadTaker", eKey).taken == true,
	"test setup"
)
task.wait(35)
local x = setup("deadTaker2")
Memory.MapSet(
	"mm2_deadTaker",
	"s:solo",
	{ partyId = "solo", jobId = "s", memberIds = { 1 }, size = 1, placeId = 1 },
	120,
	os.time() + 1
)
check(
	not has(Party.PollMatch("deadTaker", 2), e),
	"a party that asked to leave was matched after the dead server's claim ran out"
)

-- 3. The party is queued again right after Unqueue marked it.
local f = setup("requeue")
Memory.MapUpdate = function(...)
	local ok, v = realUpdate(...)
	Memory.MapUpdate = realUpdate
	Party.QueueForMatch(f, "requeue", 1)
	return ok, v
end
Party.Unqueue(f, "requeue")
Memory.MapUpdate = realUpdate
check(queued("requeue", f), "Unqueue removed the entry QueueForMatch wrote right after it")

-- 4. Many parties cancel: their rows must not hide newer parties from PollMatch (it reads 50 rows).
for i = 1, 55 do
	local id = Party.Create({ UserId = 20000 + i, Name = `Quit{i}` } :: any) :: string
	Party.QueueForMatch(id, "window", 1)
	Party.Unqueue(id, "window")
end
local g, h = setup("window")
local windowMatch = Party.PollMatch("window", 2)
check(
	has(windowMatch, g) and has(windowMatch, h),
	"parties that cancelled hide newer parties from PollMatch"
)

-- 5. The player presses Cancel twice while the match is being made.
local i1, i2 = setup("twice")
local answers: { any } = {}
Memory.MapGet = function(...)
	Memory.MapGet = realGet
	answers[1] = table.pack(Party.Unqueue(i1, "twice"))
	answers[2] = table.pack(Party.Unqueue(i1, "twice"))
	return realGet(...)
end
local twiceMatch = Party.PollMatch("twice", 2)
Memory.MapGet = realGet
check(
	answers[1] ~= nil and answers[1][1] == false,
	"test setup: the first Unqueue did not say 'being matched'"
)
check(
	not (answers[2] and answers[2][1] ~= false and has(twiceMatch, i1)),
	"a second Unqueue said the party left, but it is in the match"
)

-- 6. The claim runs out while the server is being reserved; then Unqueue says the party left.
local j1, j2 = setup("lapsed")
local Teleport = GaxiaServer.Teleport
local realReserve = Teleport.ReserveServer
local lapsedLeft: boolean? = nil
Teleport.ReserveServer = function(placeId: number)
	Teleport.ReserveServer = realReserve
	realUpdate("mm2_lapsed", `{game.JobId}:{j1}`, function(current: any)
		current.claimUntil = os.time() - 1 -- as if reserving took longer than the claim
		return current, nil
	end, 120)
	lapsedLeft = Party.Unqueue(j1, "lapsed") ~= false
	return realReserve(placeId)
end
local lapsedMatch = Party.PollMatch("lapsed", 2)
Teleport.ReserveServer = realReserve
check(lapsedLeft ~= nil, "test setup: Unqueue was not called during the reserve")
check(
	not (lapsedLeft and has(lapsedMatch, j1)),
	"after the claim ran out, Unqueue said the party left, but it is in the match"
)

print(if #failed == 0 then "[Unqueue] ok" else "[Unqueue] FAIL: " .. table.concat(failed, " | "))
