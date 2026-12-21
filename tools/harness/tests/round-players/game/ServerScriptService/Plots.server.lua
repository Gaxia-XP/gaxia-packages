-- (round-players) One round per player ("Plot_1"…"Plot_6"), each with its own timing; prints
-- "[Plots] ok" when every check passed, or one "[Plots] FAIL: …" line per failed check.
local Players = game:GetService("Players")
local GaxiaServer = require(game:GetService("ServerStorage").__GaxPkgs_Server)
local Round = GaxiaServer.Round

GaxiaServer.Config.Round.MaxRounds = 8

local failures: { string } = {}
local function check(ok: boolean, what: string): ()
	if not ok then
		table.insert(failures, what)
	end
end

local started = workspace:GetServerTimeNow()
local plots: { [number]: any } = {}
local createdAt: { [number]: number } = {}
local removed: { [string]: number } = {}
local endedWith: { [string]: any } = {}
local joined: { [string]: Player } = {}

local function plotDef(i: number, players: { Player }): any
	return {
		name = `Plot_{i}`,
		players = players,
		onPlayerRemoved = function(round: any, _player: Player)
			removed[round.name] = (removed[round.name] or 0) + 1
		end,
		phases = {
			{ name = "Wave", length = 3 + i, nextPhase = "Rest" },
			{ name = "Rest", length = 1, nextPhase = "Wave", nextWave = true },
		},
	}
end

local function track(round: any): ()
	round.Ended:Connect(function(result: any)
		endedWith[round.name] = result
	end)
end

Players.PlayerAdded:Connect(function(player: Player)
	local i = tonumber(string.sub(player.Name, 2))
	if i == nil then
		return
	end
	joined[player.Name] = player
	local round = Round.new(plotDef(i, { player }))
	track(round)
	plots[i] = round
	createdAt[i] = workspace:GetServerTimeNow()
	round:Start()
end)

-- A round that must survive everybody leaving.
local keeper = Round.new({
	name = "Keeper",
	endWhenEmpty = false,
	phases = { { name = "Run" } },
})
keeper:Start()
Players.PlayerAdded:Connect(function(player: Player)
	if player.Name == "P1" or player.Name == "P2" then
		keeper:AddPlayer(player)
	end
end)

task.spawn(function()
	-- 1. Each round has its own wave count (cycle = 4 + i seconds, up to 0.5 s late per cycle).
	task.wait(20 - (workspace:GetServerTimeNow() - started))
	local waves: { number } = {}
	for i = 1, 6 do
		local round = plots[i]
		if round == nil then
			check(false, `Plot_{i} was not created`)
		else
			local elapsed = workspace:GetServerTimeNow() - createdAt[i]
			local cycle = 4 + i
			local lo = 1 + math.floor(elapsed / (cycle + 0.55))
			local hi = 1 + math.floor(elapsed / cycle)
			waves[i] = round.wave
			check(round.wave >= lo and round.wave <= hi, `Plot_{i} wave {round.wave} not in {lo}..{hi} after {elapsed}s`)
			check(round:IsRunning(), `Plot_{i} is not running`)
		end
	end
	check(waves[1] ~= nil and waves[6] ~= nil and waves[1] > waves[6], "Plot_1 and Plot_6 are on the same wave")

	-- 2. A live name cannot be used twice; after End and 3 s it can.
	local ok, err = pcall(Round.new, { name = "Plot_1", phases = { { name = "A" } } })
	check(not ok and string.find(tostring(err), "Plot_1", 1, true) ~= nil, `duplicate name: ok={ok} err={err}`)
	plots[1]:End("manual")
	task.wait(3)
	local ok2, again = pcall(Round.new, { name = "Plot_1", phases = { { name = "A" } } })
	check(ok2, `Plot_1 not free after End: {again}`)
	if ok2 then
		again:End()
	end

	-- 3. P3 left at t=20.5: callback once, round ended "empty", the others still run.
	check(removed["Plot_3"] == 1, `onPlayerRemoved Plot_3 ran {removed["Plot_3"]} times`)
	check(endedWith["Plot_3"] == "empty", `Plot_3 ended with {tostring(endedWith["Plot_3"])}`)
	check(Round.Get("Plot_3") == nil, "Plot_3 is still registered")
	for _, i in { 2, 4, 5, 6 } do
		check(Round.Get(`Plot_{i}`) == plots[i] and plots[i]:IsRunning(), `Plot_{i} was affected by P3 leaving`)
	end
	check(endedWith["Plot_2"] == nil, "Plot_2 ended")

	-- 3b. A player who already left is skipped by the players option and by AddPlayer.
	local gone = joined["P3"]
	local ghost = Round.new({ name = "Ghost", players = { gone }, phases = { { name = "A" } } })
	ghost:Start()
	check(#ghost:GetPlayers() == 0, `players option kept a player who left ({#ghost:GetPlayers()})`)
	ghost:AddPlayer(gone)
	check(#ghost:GetPlayers() == 0, `AddPlayer kept a player who left ({#ghost:GetPlayers()})`)
	ghost:AddPlayer(joined["P2"])
	check(#ghost:GetPlayers() == 1, `AddPlayer skipped a player in the game ({#ghost:GetPlayers()})`)
	ghost:End()

	-- 4. MaxRounds = 8: fill up, the next one errors, ending one frees a slot.
	local fillers: { any } = {}
	local n = 0
	while #Round.All() < 8 do
		n += 1
		table.insert(fillers, Round.new({ name = `Fill_{n}`, phases = { { name = "A" } } }))
	end
	local okMax, errMax = pcall(Round.new, { name = "Over", phases = { { name = "A" } } })
	check(not okMax, "the 9th round was created")
	check(string.find(tostring(errMax), "MaxRounds", 1, true) ~= nil, `MaxRounds error text: {errMax}`)
	fillers[1]:End()
	local okFree, over = pcall(Round.new, { name = "Over", phases = { { name = "A" } } })
	check(okFree, `no slot after End: {over}`)
	if okFree then
		over:End()
	end
	for _, f in fillers do
		f:End()
	end

	-- 5. Everybody left at t=24: the keeper still runs, with no players.
	task.wait(3)
	check(keeper:IsRunning(), "Keeper stopped when its players left")
	check(#keeper:GetPlayers() == 0, `Keeper still lists {#keeper:GetPlayers()} players`)
	keeper:End()

	if #failures == 0 then
		print("[Plots] ok")
	else
		for _, f in failures do
			print(`[Plots] FAIL: {f}`)
		end
	end
end)
