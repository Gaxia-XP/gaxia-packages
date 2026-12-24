-- (full-balance-and-trade-remove) Prints "[Money] ok" when every check passed, or one "[Money] FAIL: …" line per failed check.
local Players = game:GetService("Players")
local GaxiaServer = require(game:GetService("ServerStorage").__GaxPkgs_Server)
local Economy, Trade, Raid, Vault, Item = GaxiaServer.Economy, GaxiaServer.Trade, GaxiaServer.Raid, GaxiaServer.Vault, GaxiaServer.Item
local Data, Protection, Cooldown = GaxiaServer.Data, GaxiaServer.Protection, GaxiaServer.Cooldown

local failures: { string } = {}
local function check(ok: boolean, what: string): ()
	if not ok then
		table.insert(failures, what)
	end
end

while #Players:GetPlayers() < 2 do
	task.wait(0.1)
end
local a, b = Players:GetPlayers()[1], Players:GetPlayers()[2]
Data.WaitFor(a, 30)
Data.WaitFor(b, 30)

local MAX = Economy.GetMaxBalance()

-- Economy.Transfer
for _, case in { { have = MAX - 30, ok = false }, { have = MAX, ok = false }, { have = MAX - 100, ok = true } } do
	Economy.Set(a, "Coins", 500)
	Economy.Set(b, "Coins", case.have)
	local ok = Economy.Transfer(a, b, "Coins", 100)
	check(ok == case.ok, `Transfer into {case.have} returned {ok}`)
	local moved = if case.ok then 100 else 0
	check(Economy.Get(a, "Coins") == 500 - moved and Economy.Get(b, "Coins") == case.have + moved, `Transfer into {case.have}: {Economy.Get(a, "Coins")}/{Economy.Get(b, "Coins")}`)
end
-- a balance above a lowered cap is not cut down by a refused transfer
Economy.Set(a, "Coins", 500)
Economy.Set(b, "Coins", 5000)
GaxiaServer.EConfig.Set("Economy.MaxBalance", 1000)
check(Economy.Transfer(a, b, "Coins", 100) == false, "Transfer into an over-cap balance succeeded")
check(Economy.Get(a, "Coins") == 500 and Economy.Get(b, "Coins") == 5000, `over cap: {Economy.Get(a, "Coins")}/{Economy.Get(b, "Coins")}`)
GaxiaServer.EConfig.Set("Economy.MaxBalance", MAX)

-- Raid loot: a takes from b. b's vault is worth 1000, so the loot is 100 (LootFraction 0.1).
Vault.SetItemValue("Gem", 100)
Item.Give(b, "Gem", 10)
Vault.Deposit(b, "Gem", 10)
local function raid(have: number): number
	Protection.Clear(b)
	Cooldown.Clear(`Raid:{a.UserId}`)
	Data.Set(a, "Coins", have)
	Economy.Set(b, "Coins", 500)
	local id = Raid.Start(a, b) :: string
	local _, summary = Raid.Resolve(id, true)
	return summary.loot
end
for _, case in { { have = 0, loot = 100 }, { have = MAX - 30, loot = 30 }, { have = MAX, loot = 0 }, { have = MAX - 30.5, loot = 30 }, { have = MAX + 50, loot = 0 } } do
	local loot = raid(case.have)
	check(loot == case.loot, `raid at {case.have}: loot {loot}, expected {case.loot}`)
	check(Economy.Get(b, "Coins") == 500 - case.loot, `raid at {case.have}: defender has {Economy.Get(b, "Coins")}`)
	check(Economy.Get(a, "Coins") == case.have + case.loot, `raid at {case.have}: attacker has {Economy.Get(a, "Coins")}`)
end

-- Trade.RemoveItem / RemoveCurrency
local id = Trade.Request(a, b) :: string
Trade.AddItem(a, id, "Gem", 10)
Trade.AddCurrency(a, id, "Coins", 10)
local function offer()
	return (Trade.GetTrade(id) :: any).offers[a.UserId]
end
for _, bad in { -5, -0.5, 0, 0.5, 0 / 0, -math.huge, "1" :: any } do
	Trade.Confirm(a, id)
	check(Trade.RemoveItem(a, id, "Gem", bad) == false, `RemoveItem({bad}) returned true`)
	check(Trade.RemoveCurrency(a, id, "Coins", bad) == false, `RemoveCurrency({bad}) returned true`)
	check(offer().items.Gem == 10 and offer().currencies.Coins == 10, `Remove({bad}) changed the offer to {offer().items.Gem}/{offer().currencies.Coins}`)
	check(Trade.IsConfirmed(a, id), `a refused Remove({bad}) cleared the confirmation`)
end
check(Trade.RemoveItem(a, id, "Gem", 3) and offer().items.Gem == 7, "RemoveItem(3) did not take 3")
check(Trade.RemoveCurrency(a, id, "Coins", 3) and offer().currencies.Coins == 7, "RemoveCurrency(3) did not take 3")
check(Trade.RemoveItem(a, id, "Gem") and offer().items.Gem == nil, "RemoveItem() did not take all")
check(Trade.RemoveCurrency(a, id, "Coins") and offer().currencies.Coins == nil, "RemoveCurrency() did not take all")
Trade.Cancel(a, id)

if #failures == 0 then
	print("[Money] ok")
else
	for _, f in failures do
		print(`[Money] FAIL: {f}`)
	end
end
