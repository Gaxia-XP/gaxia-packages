local DailyQuests = require(game:GetService("ReplicatedStorage").__GaxPkgs).DailyQuests
local failures: { string } = {}
local function check(ok: boolean, what: string): ()
	if not ok then
		table.insert(failures, what)
	end
end
type Can = { level: number, units: { string } }
type Event = { what: string, unit: string? }
local set = DailyQuests.new({
	Kinds = {
		kills = {
			Need = function(can: Can)
				return if can.level > 3 then 60 else 30
			end,
			Adds = function(event: Event)
				return if event.what == "kill" then 1 else 0
			end,
		},
		waves = {
			Need = function(): number?
				return 5
			end,
			Adds = function(event: Event)
				return if event.what == "wave" then 1 else 0
			end,
		},
		with = {
			Need = function(): number?
				return 1
			end,
			About = function(can: Can)
				return can.units
			end,
			Adds = function(event: Event, about: string?)
				return if event.what == "win" and event.unit == about then 1 else 0
			end,
		},
		boss = {
			Need = function(can: Can): number?
				return if can.level >= 10 then 1 else nil
			end,
			Adds = function()
				return 0
			end,
		},
	},
	Tiers = { { Pays = 20, Kinds = { "kills", "waves" } }, { Pays = 30, Kinds = { "with" } }, { Pays = 50, Kinds = { "boss" } } },
})
local can: Can = { level = 1, units = { "archer", "knight" } }

local function ids(list: { any }): string
	local out = {}
	for i, q in list do
		out[i] = q.id
	end
	return table.concat(out, " ")
end

local seen: { [string]: boolean } = {}
for day = 100, 160 do
	local list = set:Pick(77, day, can)
	check(ids(list) == ids(set:Pick(77, day, can)), "the same twice")
	check(#list == 2 and list[1].pays == 20 and list[2].pays == 30, "one from each tier he can do")
	local again = set:Pick(77, day + 1, can, list)
	check(again[1].id ~= list[1].id and again[2].id ~= list[2].id, `day {day}: yesterday's again`)
	seen[list[1].id], seen[list[2].id] = true, true
end
check(seen.kills and seen.waves and seen["with:archer"] and seen["with:knight"], "all come up in two months")
local lonely = set:Pick(1, 5, { level = 10, units = { "archer" } }, { { id = "with:archer", have = 1, need = 1, pays = 30 } })
check(#lonely == 3 and lonely[2].id == "with:archer" and lonely[2].have == 0, "yesterday's when there is no other")
check(lonely[3].id == "boss", "a hard one once he can")

local list = { { id = "waves", have = 3, need = 5, pays = 20 }, { id = "with:knight", have = 0, need = 1, pays = 30 }, { id = "gone", have = 0, need = 1, pays = 9 } }
local same, none = set:Track(list, { what = "win", unit = "archer" })
check(same == list and #none == 0, "nothing new: the same table")
local further = set:Track(list, { what = "wave" })
check(further ~= list and further[1].have == 4 and list[1].have == 3, "further, and the given table as it was")
local done, finished = set:Track(further, { what = "wave" })
check(#finished == 1 and finished[1].id == "waves" and DailyQuests.IsDone(done[1]), "finished")
local after, more = set:Track(done, { what = "wave" })
check(after == done and #more == 0, "a finished one counts no more")
check(DailyQuests.Paid(done) == 20, "Paid")
check(DailyQuests.ReadId("with:knight") == "with" and select(2, DailyQuests.ReadId("with:knight")) == "knight", "ReadId")
check(DailyQuests.Day(0, 86400 * 3) == 3 and DailyQuests.Day(0, 86400 * 3 - 1) == 2, "Day")
check(DailyQuests.Day(5, 86400 * 3 + 5 * 3600 - 1) == 2 and DailyQuests.Day(5, 86400 * 3 + 5 * 3600) == 3, "Day with a reset hour")
check(not pcall(DailyQuests.new, { Kinds = {}, Tiers = { { Pays = 1, Kinds = { "nope" } } } }), "a tier with an unknown kind")

print(if #failures == 0 then "[Daily] ok" else "[Daily] FAIL: " .. table.concat(failures, " | "))
