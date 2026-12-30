local DataStoreService = game:GetService("DataStoreService")
local Players = game:GetService("Players")
local GaxiaServer = require(game:GetService("ServerStorage").__GaxPkgs_Server)
local Data = GaxiaServer.Data

-- What the game saved before Gaxia: { won = 3 }, and in a second store a number of coins.
local old = DataStoreService:GetDataStore("OldProgress")
local coins = DataStoreService:GetDataStore("OldCoins")
old:SetAsync("player_1", { won = 3 })
coins:SetAsync("player_1", 50)
old:SetAsync("player_4", "broken")

local failed: { string } = {}
local reads = { progress = 0, coins = 0 }
_G.answers = true -- false: the old stores do not answer
_G.finalScore = nil

Data.SetDefaults({ Won = 0, Wallet = 0, Score = 0 })
local first = Data.AddImport({
	Name = "OldProgress",
	EveryJoin = true,
	Read = function(player)
		reads.progress += 1
		assert(_G.answers, "503")
		return old:GetAsync("player_" .. player.UserId)
	end,
	Merge = function(data, value)
		data.Won = math.max(data.Won, value.won)
	end,
})
Data.AddImport({
	Name = "OldCoins",
	Read = function(player)
		reads.coins += 1
		assert(_G.answers, "503")
		return coins:GetAsync("player_" .. player.UserId)
	end,
	Merge = function(data, value)
		data.Wallet += value -- adds up: must run only once
	end,
})
if first ~= true or Data.AddImport({ Name = "OldCoins", Read = print, Merge = print }) ~= false or Data.AddImport({ Name = "x" } :: any) ~= false then
	table.insert(failed, "AddImport's own answers")
end

Data.OnReleasing:Connect(function(player, data)
	if _G.finalScore then
		if not Data.IsLoaded(player) or Data.Get(player, "Score") ~= data.Score then
			table.insert(failed, "OnReleasing: the data is closed already")
		end
		Data.Set(player, "Score", _G.finalScore)
	end
end)
local released = 0
Data.OnReleased:Connect(function(player)
	released += 1
	if Data.IsLoaded(player) or Data.Set(player, "Score", 999) then
		table.insert(failed, "OnReleased: the data is still open")
	end
end)

_G.setOld = function(userId, value)
	old:SetAsync("player_" .. userId, value)
end
-- `want`: nil = not loaded, or { Won, Wallet, Score }.
_G.expect = function(label, userId, want)
	local player = Players:GetPlayerByUserId(userId)
	local data = player and Data.Get(player)
	local got = if data then `{data.Won} {data.Wallet} {data.Score}` else "nothing"
	local text = if want then table.concat(want, " ") else "nothing"
	if got ~= text then
		table.insert(failed, `{label}: {got}, expected {text}`)
	end
end
_G.expectReads = function(label, progress, coinReads)
	if reads.progress ~= progress or reads.coins ~= coinReads then
		table.insert(failed, `{label}: {reads.progress} and {reads.coins} reads, expected {progress} and {coinReads}`)
	end
end
_G.finish = function()
	if released < 4 then
		table.insert(failed, `OnReleased fired {released} times`)
	end
	print(if #failed == 0 then "[Import] ok" else "[Import] FAIL: " .. table.concat(failed, " | "))
end
