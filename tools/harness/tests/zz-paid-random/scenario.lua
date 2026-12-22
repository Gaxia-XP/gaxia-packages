harness.advance(2)
harness.policy("fail")
harness.join("Free", 7001)
local no = harness.join("NoLoot", 7002)
harness.noPaidRandom(no, true)
harness.advance(5)
local function run(code)
	harness.runServer(code)
	harness.advance(1)
end
local function panelTexts(p)
	return harness.runClient(p, [[
		local Gaxia = require(game.ReplicatedStorage.__GaxPkgs)
		Gaxia.UI.PetController.Open()
		local gui = game.Players.LocalPlayer.PlayerGui
		local button = gui:FindFirstChild("BuyEgg", true)
		assert(not button.Visible or gui:FindFirstChild("EggOdds", true).Visible, "Buy button without the chances")
		task.wait(1)
		local buy, odds = gui:FindFirstChild("BuyEgg", true), gui:FindFirstChild("EggOdds", true)
		Gaxia.UI.PetController.Close()
		return buy.Text, buy.Active, odds.Visible and odds.Text
	]])
end

run([[_G.coins("Free", 1000) _G.coins("NoLoot", 1000)]])
-- Roblox gives no answer: nobody buys, nobody pays, and it is asked again later
run([[_G.buy("Free", "BasicEgg", "could not check your region, try again", 1000)]])
harness.policy("ok")
run([[_G.buy("Free", "BasicEgg", "bought", 900)]])
run([[_G.buy("NoLoot", "BasicEgg", "not available in your region", 1000)]])
run([[_G.buy("NoLoot", "FreeEgg", "bought", 990)]])

local text, active, odds = panelTexts(no)
assert(text == "Not in your region" and active == false, "restricted panel: " .. tostring(text))
text, active, odds = panelTexts("Free")
assert(text == "Buy Egg (100 Coins)" and active == true, "panel: " .. tostring(text))
assert(string.find(odds, "Cat 39.604%, Dog 29.703%", 1, true) and string.find(odds, "Dragon 0.49505% (sure within ", 1, true), "odds: " .. tostring(odds))

-- the game says Robux never buys Coins
run([[_G.paidEggs(false)]])
run([[_G.buy("NoLoot", "BasicEgg", "bought", 890)]])
run([[_G.pity("Free")]])
run([[_G.promises("Free")]])
run([[_G.finish()]])
