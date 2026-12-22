local GaxiaServer = require(game:GetService("ServerStorage").__GaxPkgs_Server)
local Monetization = GaxiaServer.Monetization

local PASS = 555
local bought, trials, failed = 0, 0, false
local boughtPasses: { [number]: number } = {}
Monetization.OnGamePassPurchased:Connect(function(_, passId)
	if passId == PASS then
		bought += 1
	end
	boughtPasses[passId] = (boughtPasses[passId] or 0) + 1
end)
Monetization.OnGamePassTrialStarted:Connect(function(_, passId)
	if passId == PASS then
		trials += 1
	end
end)

_G.expectBought = function(passId: number)
	if boughtPasses[passId] ~= 1 then
		failed = true
		warn(`[Pass] pass {passId} bought: purchase signals={boughtPasses[passId] or 0}, want 1`)
	end
end

_G.expect = function(step: string, access: boolean, purchased: boolean, boughtCount: number, trialCount: number)
	local player = game:GetService("Players"):GetPlayers()[1]
	local got = `access={Monetization.OwnsGamePass(player, PASS)} purchased={Monetization.HasPurchasedGamePass(player, PASS)} bought={bought} trials={trials}`
	local want = `access={access} purchased={purchased} bought={boughtCount} trials={trialCount}`
	if got ~= want then
		failed = true
		warn(`[Pass] {step}: got {got}, want {want}`)
	end
end
_G.finish = function()
	if not failed then
		print("[Pass] ok")
	end
end
