-- (trade-caps-and-remove-count) Prints "[Caps] ok" when every check passed, or one "[Caps] FAIL: …" line per failed check.
local Players = game:GetService("Players")
local GaxiaServer = require(game:GetService("ServerStorage").__GaxPkgs_Server)
local Inventory, Trade, Item, Economy = GaxiaServer.Inventory, GaxiaServer.Trade, GaxiaServer.Item, GaxiaServer.Economy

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
GaxiaServer.Data.WaitFor(a, 30)
GaxiaServer.Data.WaitFor(b, 30)

-- Inventory.Remove
Inventory.DefineItem("Potion", { Stackable = true })
Inventory.Add(a, "Potion", { Count = 10 })
local function potions(): number
	local inst = Inventory.Get(a, "s_Potion")
	return if inst then inst.count else 0
end
check(Inventory.Remove(a, "s_Potion", "1" :: any) == false and potions() == 10, "Remove(\"1\") was not refused")
for _, bad in { -5, -0.5, 0, 0.5, 0 / 0, -math.huge } do
	check(Inventory.Remove(a, "s_Potion", bad) == false, `Remove({bad}) returned true`)
	check(potions() == 10, `Remove({bad}) changed the stack to {potions()}`)
end
check(Inventory.Remove(a, "s_Potion", 3) == true and potions() == 7, "Remove(3) did not take 3")
check(Inventory.Remove(a, "s_Potion") == true and potions() == 0, "Remove() did not take the stack")

-- Trade against the caps
local MAX_ITEMS = GaxiaServer.EConfig.Get("Inventory.MaxItemCount", 999999)
local MAX_COINS = 1000000000
local function setGems(p: Player, n: number): ()
	Item.Remove(p, "Gem", Item.Count(p, "Gem"))
	if n > 0 then
		Item.Give(p, "Gem", n)
	end
end
local function swap(setup: (string) -> ()): boolean
	local id = Trade.Request(a, b) :: string
	setup(id)
	Trade.Confirm(a, id)
	local ok = Trade.Confirm(b, id)
	return ok
end

for _, have in { MAX_ITEMS - 3, MAX_ITEMS } do
	setGems(a, 10)
	setGems(b, have)
	Economy.Set(a, "Coins", 0)
	Economy.Set(b, "Coins", 100)
	local ok = swap(function(id)
		Trade.AddItem(a, id, "Gem", 10)
		Trade.AddCurrency(b, id, "Coins", 50)
	end)
	check(ok == false, `item trade into {have} succeeded`)
	check(Item.Count(a, "Gem") == 10 and Item.Count(b, "Gem") == have, `item trade into {have}: gems {Item.Count(a, "Gem")}/{Item.Count(b, "Gem")}`)
	check(Economy.Get(a, "Coins") == 0 and Economy.Get(b, "Coins") == 100, `item trade into {have}: coins moved`)
end

for _, have in { MAX_COINS - 30, MAX_COINS } do
	setGems(a, 0)
	setGems(b, 5)
	Economy.Set(a, "Coins", 100)
	Economy.Set(b, "Coins", have)
	local ok = swap(function(id)
		Trade.AddCurrency(a, id, "Coins", 100)
		Trade.AddItem(b, id, "Gem", 5)
	end)
	check(ok == false, `coin trade into {have} succeeded`)
	check(Economy.Get(a, "Coins") == 100 and Economy.Get(b, "Coins") == have, `coin trade into {have}: coins {Economy.Get(a, "Coins")}/{Economy.Get(b, "Coins")}`)
	check(Item.Count(a, "Gem") == 0 and Item.Count(b, "Gem") == 5, `coin trade into {have}: gems moved`)
end

-- A trade that exactly fills the cap still works, also when the recipient gives the same item away.
setGems(a, 10)
setGems(b, MAX_ITEMS - 10)
check(swap(function(id)
	Trade.AddItem(a, id, "Gem", 10)
end), "a trade that exactly fills the cap was refused")
check(Item.Count(b, "Gem") == MAX_ITEMS, "exact fill: wrong count")
setGems(a, 10)
setGems(b, MAX_ITEMS)
check(swap(function(id)
	Trade.AddItem(a, id, "Gem", 10)
	Trade.AddItem(b, id, "Gem", 10)
end), "a like-for-like swap at the cap was refused")
check(Item.Count(a, "Gem") == 10 and Item.Count(b, "Gem") == MAX_ITEMS, "like-for-like: wrong counts")

-- A balance or stack already above a lowered cap is left alone by a refused trade, on either side.
local Data, EConfig = GaxiaServer.Data, GaxiaServer.EConfig
setGems(a, 5)
setGems(b, 500)
Economy.Set(a, "Coins", 5000)
Economy.Set(b, "Coins", 5000)
EConfig.Set("Economy.MaxBalance", 1000)
EConfig.Set("Inventory.MaxItemCount", 100)
check(not swap(function(id)
	Trade.AddCurrency(a, id, "Coins", 100)
end), "coins into an over-cap balance succeeded")
check(not swap(function(id)
	Trade.AddItem(a, id, "Gem", 1)
end), "an item into an over-cap stack succeeded")
check(Economy.Get(a, "Coins") == 5000 and Economy.Get(b, "Coins") == 5000, `over cap: coins {Economy.Get(a, "Coins")}/{Economy.Get(b, "Coins")}`)
check(Item.Count(a, "Gem") == 5 and Item.Count(b, "Gem") == 500, `over cap: gems {Item.Count(a, "Gem")}/{Item.Count(b, "Gem")}`)
-- an offer larger than the current item cap moves nothing
check(not swap(function(id)
	Trade.AddItem(b, id, "Gem", 300)
end), "an offer above the item cap succeeded")
check(Item.Count(a, "Gem") == 5 and Item.Count(b, "Gem") == 500, `offer above cap: gems {Item.Count(a, "Gem")}/{Item.Count(b, "Gem")}`)
EConfig.Set("Economy.MaxBalance", MAX_COINS)
EConfig.Set("Inventory.MaxItemCount", MAX_ITEMS)

-- Game code that moves or tops up the coins as they arrive does not make the trade fail.
Data.Set(b, "Coins", 63)
Economy.Set(a, "Coins", 100)
local bank = 0
local connection = Economy.OnTransaction:Connect(function(player: Player, currency: string, amount: number, _new: number, kind: string)
	if player == b and currency == "Coins" and kind == "add" and Economy.Spend(b, "Coins", amount) then
		bank += amount
	end
end)
check(swap(function(id)
	Trade.AddCurrency(a, id, "Coins", 100)
end), "a trade with an auto-banking listener failed")
connection:Disconnect()
check(bank == 100 and Economy.Get(a, "Coins") == 0 and Economy.Get(b, "Coins") == 63, `auto-bank: a {Economy.Get(a, "Coins")} b {Economy.Get(b, "Coins")} bank {bank}`)

-- a fractional balance written by game code is not mistaken for a partial delivery
Data.Set(b, "Coins", 63.7)
Economy.Set(a, "Coins", 100)
check(swap(function(id)
	Trade.AddCurrency(a, id, "Coins", 100)
end), "a trade into a fractional balance failed")

if #failures == 0 then
	print("[Caps] ok")
else
	for _, f in failures do
		print(`[Caps] FAIL: {f}`)
	end
end
