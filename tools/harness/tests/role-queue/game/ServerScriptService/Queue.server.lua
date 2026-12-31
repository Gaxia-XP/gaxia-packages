local Gaxia = require(game:GetService("ReplicatedStorage").__GaxPkgs)
local RoleQueue = Gaxia.RoleQueue

local failed: { string } = {}
local function check(ok: boolean, what: string)
	if not ok and not table.find(failed, what) then
		table.insert(failed, what)
	end
end
local function same(a: { any }, b: { any }): boolean
	return table.concat(a, ",") == table.concat(b, ",")
end

-- Every size of group and number of places: between two turns of one member, everybody else had one.
for members = 2, 7 do
	for needed = 1, 3 do
		local queue = RoleQueue.new({ Needed = needed })
		for i = 1, members do
			queue:Add(`m{i}`)
		end
		local turns: { [string]: number } = {}
		for round = 1, 40 do
			local preview = queue:Preview()
			local chosen = queue:Pick()
			check(same(preview, chosen), "Preview differs from Pick")
			check(#chosen == math.min(needed, members), `{#chosen} chosen of {needed}`)
			local seen: { [string]: boolean } = {}
			for _, name in chosen do
				check(not seen[name], "the same member twice in one Pick")
				seen[name] = true
				turns[name] = (turns[name] or 0) + 1
			end
			local least, most = math.huge, 0
			for i = 1, members do
				local count = turns[`m{i}`] or 0
				least, most = math.min(least, count), math.max(most, count)
			end
			check(most - least <= 1, `unfair with {members} members and {needed} places after {round} rounds: {least} to {most}`)
		end
	end
end

-- Whoever had a turn, leaves and comes back waits for the others.
type Member = { id: number, name: string }
for _ = 1, 30 do
	local queue = RoleQueue.new({
		Key = function(member: Member): any
			return member.id
		end,
	})
	for i = 1, 4 do
		queue:Add({ id = i, name = `p{i}` })
	end
	local first = queue:Pick()[1]
	queue:Remove(first)
	queue:Add({ id = first.id, name = first.name }) -- the same person, a new object
	local ids: { [number]: boolean } = {}
	for _ = 1, 3 do
		local id = queue:Pick()[1].id
		check(id ~= first.id, "leaving and coming back gave a second turn")
		check(not ids[id], "a second turn before everybody had one")
		ids[id] = true
	end
	-- somebody new still comes before those who had a turn
	queue:Pick()
	queue:Add({ id = 99, name = "new" })
	local position = 0
	for index, member in queue:GetMembers() do
		position = if member.id == 99 then index else position
	end
	check(position >= 1 and position <= 4, "a new member stands behind members who had a turn")
end

-- The last one waiting leaves: a new cycle, not an empty round.
local short = RoleQueue.new({ Needed = 1 })
short:Add("a")
short:Add("b")
local had = short:Pick()[1]
short:Remove(if had == "a" then "b" else "a")
short:Add("c")
check(short:Pick()[1] == "c", "the new one should be next")
check(short:Pick()[1] == had, "a new cycle should start")

-- Alone, with bots: every second round. Alone, without: every round.
local bots = { "bot1", "bot2", "bot3" }
local places = 1
local solo = RoleQueue.new({
	Needed = function()
		return places
	end,
	Fill = function(missing: number, chosen: { string }): { string }
		check(missing + #chosen == places, "Fill is asked for the wrong number")
		return bots -- more than needed
	end,
})
solo:Add("me")
solo:Add("me")
check(#solo:GetMembers() == 1, "added twice")
local record: { string } = {}
for _ = 1, 4 do
	table.insert(record, solo:Pick()[1])
end
check(same(record, { "bot1", "me", "bot1", "me" }), `alone with bots: {table.concat(record, " ")}`)
places = 3
check(same(solo:Pick(), { "bot1", "bot2", "bot3" }), "three places, alone, the round between")
check(same(solo:Pick(), { "me", "bot1", "bot2" }), "a real member comes before the bots")
local alone = RoleQueue.new()
alone:Add("me")
check(same(alone:Pick(), { "me" }) and same(alone:Pick(), { "me" }), "alone without stand-ins")
alone:Add("late")
check(alone:Pick()[1] == "late", "a turn taken alone counts when somebody joins")
alone:Remove("late")
alone:Remove("me")
alone:Remove("me")
check(#alone:Pick() == 0 and #alone:Preview() == 0, "an empty queue")

print(if #failed == 0 then "[RoleQueue] ok" else "[RoleQueue] FAIL: " .. table.concat(failed, " | "))
