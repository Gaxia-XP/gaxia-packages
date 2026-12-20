local Players = game:GetService("Players")
local Gaxia = require(game:GetService("ReplicatedStorage").__GaxPkgs)
local Net = Gaxia.Net

local function anyTable(value: any): boolean
	return type(value) == "table"
end

Net.Server.RegisterEvent(
	"Spam",
	{ schema = anyTable, rate = 10, burst = 20, handler = function() end }
)
for i = 1, 8 do
	Net.Server.RegisterEvent(
		"Rotate" .. i,
		{ schema = anyTable, rate = 10, burst = 20, handler = function() end }
	)
end
Net.Server.RegisterEvent("Slow", {
	schema = anyTable,
	rate = 10,
	burst = 20,
	concurrency = 2,
	handler = function()
		task.wait(3)
	end,
})
Net.Server.RegisterFunction("Work", {
	schema = anyTable,
	handler = function(_context, payload)
		return payload.n
	end,
})

Players.PlayerRemoving:Connect(function(player)
	if player.Name ~= "Abuser" then
		return
	end
	local running = Net.Server.GetMetrics("Slow").inFlight
	task.wait(5)
	local spam, slow = Net.Server.GetMetrics("Spam"), Net.Server.GetMetrics("Slow")
	local rotated = 0
	for i = 1, 8 do
		rotated += Net.Server.GetMetrics("Rotate" .. i).accepted
	end
	-- Bursts: 20 per RPC, 100 for all of a player's RPCs together (8 x 20 = 160 without it).
	local ok = spam.received == 2000
		and spam.accepted >= 10
		and spam.accepted <= 22
		and rotated >= 80
		and rotated <= 105
		and slow.accepted == 4
		and (slow.reasons.BUSY or 0) > 0
		and running == 2
		and slow.inFlight == 0
	print(
		`[Load] {if ok then "ok" else "FAIL"}: spam {spam.accepted}/{spam.received}, rotate {rotated}/400, slow {slow.accepted} (busy {slow.reasons.BUSY or 0}), running at leave {running}, after {slow.inFlight}`
	)
end)
