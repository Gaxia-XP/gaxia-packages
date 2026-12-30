--!strict
-- ─────────────────────────────────────────────────────────────
-- DailyQuests.lua
-- Location: ReplicatedStorage/__GaxPkgs/Shared/DailyQuests
-- Purpose : A few quests a day for each player, drawn from the game's own list: one from each
--           tier (easy, medium, hard). Which ones follows from the player, the day and what the
--           player can do, so every server gives the same quests without asking anybody.
--           Pure: no services, no saving, no paying. The game keeps the list of quests in the
--           player's data and pays when Track says that one is done.
--           (Quest, on the server, is the other kind: quests that the game starts one by one.)
-- ─────────────────────────────────────────────────────────────

local DailyQuests = {}

local SECONDS_A_DAY = 24 * 60 * 60

-- A quest as it is saved. What it needs and pays is kept with it, so a later version of the
-- game that asks for more changes no quest of today.
export type Quest = {
	id: string, -- the name of its kind, and after a colon what it is about: "with:archer"
	have: number,
	need: number,
	pays: number,
}

-- One kind of quest. `context` is whatever tells what the player can do and `event` is whatever
-- your game reports: both are your own, and go from Pick and Track to these functions as they are.
export type Kind = {
	-- How much it takes, or nil while this player cannot do it.
	Need: (context: any) -> number?,
	-- How much further an event brings it (0 = not at all). `about` is the part after the colon.
	Adds: (event: any, about: string?) -> number,
	-- One quest for each of these instead of a single one (each unit the player has, for example).
	About: ((context: any) -> { string })?,
}

export type Tier = {
	Pays: number, -- what a quest of this tier pays
	Kinds: { string }, -- names in Kinds
}

export type Options = {
	Kinds: { [string]: Kind },
	Tiers: { Tier }, -- one quest a day from each, in this order
}

export type DailyQuestSet = {
	Pick: (self: DailyQuestSet, userId: number, day: number, context: any, before: { Quest }?) -> { Quest },
	Track: (self: DailyQuestSet, list: { Quest }, event: any) -> ({ Quest }, { Quest }),
}

-- The number of the day, counted from 1970, for Pick. The day changes at `resetHour` UTC
-- (default 0, which is 07:00 in Thailand). `now` defaults to os.time().
function DailyQuests.Day(resetHour: number?, now: number?): number
	return ((now or os.time()) - (resetHour or 0) * 3600) // SECONDS_A_DAY
end

-- The kind of a quest and what it is about: "with:archer" gives "with", "archer".
function DailyQuests.ReadId(id: string): (string, string?)
	local parts = string.split(id, ":")
	return parts[1], parts[2]
end

-- True once a quest needs nothing more.
function DailyQuests.IsDone(quest: Quest): boolean
	return quest.have >= quest.need
end

-- What the finished quests of a list pay together.
function DailyQuests.Paid(list: { Quest }): number
	local sum = 0
	for _, quest in list do
		sum += if DailyQuests.IsDone(quest) then quest.pays else 0
	end
	return sum
end

-- A number from 1 to `count`, always the same one for a player, a day and a tier.
local function draw(userId: number, day: number, tier: number, count: number): number
	local n = (userId % 1000003 * 7919 + day * 104729 + tier * 15485863) % 2147483646 + 1
	for _ = 1, 3 do
		n = n * 48271 % 2147483647
	end
	return n % count + 1
end

-- The quests of one game: its kinds and its tiers.
function DailyQuests.new(options: Options): DailyQuestSet
	local kinds, tiers = options.Kinds, options.Tiers
	for i, tier in tiers do
		for _, name in tier.Kinds do
			assert(kinds[name] ~= nil, `DailyQuests: tier {i} names the kind "{name}", which is not in Kinds`)
			assert(string.find(name, ":", 1, true) == nil, `DailyQuests: the kind "{name}" has a colon in its name`)
		end
	end

	local set = {}

	-- The quests of a day: one from each tier that has any for this player. Those of `before` (the
	-- day before) do not come again at once, unless the player can do no other. Same arguments, same
	-- quests. Pick once when the day changes and save the list: it can change with the context.
	function set.Pick(_self: any, userId: number, day: number, context: any, before: { Quest }?): { Quest }
		local old: { [string]: boolean } = {}
		local yesterday: { Quest } = before or {}
		for _, quest in yesterday do
			old[quest.id] = true
		end
		local list: { Quest } = {}
		for tier, said in tiers do
			local new: { Quest } = {}
			local all: { Quest } = {}
			local function add(id: string, need: number): ()
				local quest = { id = id, have = 0, need = need, pays = said.Pays }
				table.insert(all, quest)
				if not old[id] then
					table.insert(new, quest)
				end
			end
			for _, name in said.Kinds do
				local kind = kinds[name]
				local need = kind.Need(context)
				if need and kind.About then
					for _, about in kind.About(context) do
						add(`{name}:{about}`, need)
					end
				elseif need then
					add(name, need)
				end
			end
			local from = if #new > 0 then new else all
			if #from > 0 then
				table.insert(list, from[draw(userId, day, tier, #from)])
			end
		end
		return list
	end

	-- The list after something happened, and those quests that are done with it: pay each of them now.
	-- The given list is not changed; the same table comes back when nothing got further, so
	-- `new ~= list` tells whether there is something to save. A quest whose kind the game no
	-- longer has stays as it is.
	function set.Track(_self: any, list: { Quest }, event: any): ({ Quest }, { Quest })
		local new: { Quest } = list
		local finished: { Quest } = {}
		for i, quest in list do
			local name, about = DailyQuests.ReadId(quest.id)
			local kind = kinds[name]
			local adds = if kind and not DailyQuests.IsDone(quest) then kind.Adds(event, about) else 0
			if adds > 0 then
				new = if new == list then table.clone(list) else new
				new[i] = { id = quest.id, have = quest.have + adds, need = quest.need, pays = quest.pays }
				if DailyQuests.IsDone(new[i]) then
					table.insert(finished, new[i])
				end
			end
		end
		return new, finished
	end

	return set
end

return DailyQuests
