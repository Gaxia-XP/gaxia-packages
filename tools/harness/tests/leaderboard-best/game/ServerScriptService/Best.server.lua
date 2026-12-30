local DataStoreService = game:GetService("DataStoreService")
local Players = game:GetService("Players")
local GaxiaServer = require(game:GetService("ServerStorage").__GaxPkgs_Server)
local Leaderboard = GaxiaServer.Leaderboard

local failed: { string } = {}
local store = DataStoreService:GetOrderedDataStore("Waves")
local full = DataStoreService:GetOrderedDataStore("Full")

_G.fill = function()
	for userId, value in { [11] = 30, [12] = 20, [13] = 20, [14] = 10 } do
		store:SetAsync(tostring(userId), value)
	end
	for userId, value in { [1] = -30, [21] = -40, [22] = -25 } do
		DataStoreService:GetOrderedDataStore("Laps"):SetAsync(tostring(userId), value)
	end
	for i = 1, 100 do
		full:SetAsync(tostring(1000 + i), 100 + i)
	end
end
_G.record = function(userId, value)
	Leaderboard.Record("Waves", userId, value)
end
_G.stored = function(label, userId, want)
	local got = store:GetAsync(tostring(userId))
	if got ~= want then
		table.insert(failed, `{label}: stored {got}, expected {want}`)
	end
end
-- `want`: "rank:userId:value[*]" of each row, then "=own/rank".
_G.board = function(label, board, options, want)
	local player = Players:GetPlayerByUserId(1) :: Player
	local b = Leaderboard.GetBoard(board, player, options)
	local parts = {}
	for i, row in b.rows do
		parts[i] = `{row.rank}:{row.userId}:{row.value}{if row.mine then "*" else ""}`
		local name = if row.mine then player.DisplayName else row.name
		if row.name ~= name or row.name == "" then
			table.insert(failed, `{label}: name {row.name}`)
		end
	end
	local got = `{if b.failed then "failed " else ""}{table.concat(parts, " ")} ={b.value}/{b.rank}`
	if got ~= want then
		table.insert(failed, `{label}: {got}, expected {want}`)
	end
end
_G.finish = function()
	print(if #failed == 0 then "[Best] ok" else "[Best] FAIL: " .. table.concat(failed, " | "))
end
