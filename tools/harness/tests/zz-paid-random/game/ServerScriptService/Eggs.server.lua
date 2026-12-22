local Players = game:GetService("Players")
local GaxiaServer = require(game:GetService("ServerStorage").__GaxPkgs_Server)
local Pet, Loot, Economy, EConfig = GaxiaServer.Pet, GaxiaServer.Loot, GaxiaServer.Economy, GaxiaServer.EConfig

local failed = false
local function check(step: string, got: any, want: any)
	if got ~= want then
		failed = true
		warn(`[PaidRandom] {step}: got {tostring(got)}, want {tostring(want)}`)
	end
end
local function find(name: string): any
	return Players:FindFirstChild(name)
end
local ROUNDED = ". Chances are rounded and may not add up to exactly 100%."

Pet.RegisterEgg({ id = "FreeEgg", cost = 10, paid = false, panel = true, pets = { { petId = "pet_Cat", weight = 1 } } })
Loot.DefineTable("Chest", {
	{ Item = "A", Weight = 2 }, { Item = "B", Weight = 1 }, { Item = "A", Weight = 1 }, { Item = "C", Weight = 0, Pity = 3 },
})
check("odds of a table", Loot.DescribeOdds("Chest"), "A 75%, B 25%, C 0% (sure within 3)" .. ROUNDED)
check("odds of an unknown table", Loot.DescribeOdds("Nope"), "")
Loot.DefineTable("Tiny", { { Item = "Common", Weight = 999999 }, { Item = "Rare", Weight = 1 } })
check("tiny odds", Loot.DescribeOdds("Tiny"), "Common 99.9999%, Rare 0.0001%" .. ROUNDED)
Loot.DefineTable("NoWeight", { { Item = "X", Weight = 0 }, { Item = "Y", Weight = 0 } })
check("no weights", Loot.DescribeOdds("NoWeight"), "X 100%, Y 0%" .. ROUNDED)

_G.coins = function(who: string, amount: number)
	Economy.Set(find(who), "Coins", amount)
end
_G.buy = function(who: string, egg: string, want: string, coinsLeft: number)
	local ok, result = Pet.BuyEgg(find(who), egg)
	check(`{who} buys {egg}`, if ok then "bought" else result, want)
	check(`Coins of {who} after {egg}`, Economy.Get(find(who), "Coins"), coinsLeft)
end
_G.paidEggs = function(on: boolean)
	EConfig.Set("Pets.PaidEggs", on)
end
_G.pity = function(who: string)
	local player = find(who)
	check("fresh", Loot.DescribeOdds("Chest", player), "A 75%, B 25%, C 0% (sure within 3)" .. ROUNDED)
	Loot.Roll(player, "Chest")
	check("one miss", Loot.DescribeOdds("Chest", player), "A 75%, B 25%, C 0% (sure within 2)" .. ROUNDED)
	Loot.Roll(player, "Chest")
	check("next is sure", Loot.DescribeOdds("Chest", player), "A 0%, B 0%, C 100%" .. ROUNDED)
	local drop: any = Loot.Roll(player, "Chest")
	check("the sure roll", drop.Item, "C")
	check("after it", Loot.DescribeOdds("Chest", player), "A 75%, B 25%, C 0% (sure within 3)" .. ROUNDED)
end
-- The promise "sure within N" must hold on every roll, also with several pity items.
_G.promises = function(who: string)
	local player = find(who)
	Loot.DefineTable("Many", {
		{ Item = "Common", Weight = 100 }, { Item = "P1", Weight = 5, Pity = 3 }, { Item = "P2", Weight = 1, Pity = 3 },
		{ Item = "P3", Weight = 0, Pity = 10 }, { Item = "P3", Weight = 0, Pity = 12 },
	})
	local deadline: { [string]: number } = {}
	for roll = 1, 3000 do
		local sureItem: string? = nil
		for _, odds in Loot.GetOdds("Many", player) do
			if odds.GuaranteedIn then
				local by = roll + odds.GuaranteedIn - 1
				deadline[odds.Item] = math.min(deadline[odds.Item] or by, by)
			end
			if odds.Chance == 1 then
				sureItem = odds.Item
			end
		end
		local drop: any = Loot.Roll(player, "Many")
		if sureItem then
			check("the item shown at 100%", drop.Item, sureItem)
		end
		deadline[drop.Item] = nil
		for item, by in deadline do
			check(`{item} promised by roll {by}, now {roll}`, by > roll, true)
		end
	end
end
_G.finish = function()
	if not failed then
		print("[PaidRandom] ok")
	end
end
