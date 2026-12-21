-- (round-client) Server side: "Plot_1" (Player1, Wave 5 s → Rest 2 s, looping with waves) and
-- "Other" (no players). Counts attribute writes on Round_Plot_1 and prints "[Writes] ok" when the
-- server wrote only at boundaries, or one "[Writes] FAIL: …" line per failed check.
-- It also logs Plot_1's boundaries on workspace attributes, for the client to compare with:
-- Plot1Phase = "phase|wave|serverTime", Plot1Boundaries = how many boundaries so far.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local GaxiaServer = require(game:GetService("ServerStorage").__GaxPkgs_Server)
local Round = GaxiaServer.Round

local FRAME = 1 / 60 + 1e-6

local failures: { string } = {}
local function check(ok: boolean, what: string): ()
	if not ok then
		table.insert(failures, what)
	end
end

local function now(): number
	return workspace:GetServerTimeNow()
end

local lastBoundary = -math.huge
local boundaries = 0
local function boundary(): ()
	lastBoundary = now()
	boundaries += 1
	workspace:SetAttribute("Plot1Boundaries", boundaries)
end

local writes = 0
local strayWrites = 0
local function countWrites(folder: Instance): ()
	folder.AttributeChanged:Connect(function(key: string)
		writes += 1
		if now() - lastBoundary > FRAME then
			strayWrites += 1
			table.insert(failures, `{key} written at {now()} with no boundary since {lastBoundary}`)
		end
	end)
end

local function plotDef(players: { Player }): any
	return {
		name = "Plot_1",
		players = players,
		phases = {
			{ name = "Wave", length = 5 },
			{ name = "Rest", length = 2, nextPhase = "Wave", nextWave = true },
		},
	}
end

local other = Round.new({
	name = "Other",
	endWhenEmpty = false,
	phases = { { name = "Run", length = 3, nextPhase = "Run", nextWave = true } },
})
other:Start()

local function waitUntil(t: number, started: number): ()
	task.wait(math.max(0, t - (now() - started)))
end

local player1 = Players:WaitForChild("Player1") :: Player
local player2 = Players:WaitForChild("Player2") :: Player
local started = now()

local plot = Round.new(plotDef({ player1 }))
plot.PhaseChanged:Connect(function(phase: string, wave: number)
	boundary()
	workspace:SetAttribute("Plot1Phase", `{phase}|{wave}|{now()}`)
end)
plot:Start()
local folder = ReplicatedStorage:FindFirstChild("GaxiaState") and ReplicatedStorage.GaxiaState:FindFirstChild("Round_Plot_1")
check(folder ~= nil, "Round_Plot_1 was not created at Start")
if folder then
	countWrites(folder)
	check(folder:GetAttribute("Phase") == "Wave", `Phase is {folder:GetAttribute("Phase")}`)
	check(folder:GetAttribute("Wave") == 1, `Wave is {folder:GetAttribute("Wave")}`)
	check(folder:GetAttribute("Frozen") == false, `Frozen is {folder:GetAttribute("Frozen")}`)
	check(folder:GetAttribute("Result") == "", `Result is {folder:GetAttribute("Result")}`)
	check(folder:GetAttribute("Players") == tostring(player1.UserId), `Players is {folder:GetAttribute("Players")}`)
	local endsAt = folder:GetAttribute("EndsAt")
	check(typeof(endsAt) == "number" and math.abs(endsAt - (now() + 5)) < 0.01, `EndsAt is {endsAt}`)
end
local otherFolder = ReplicatedStorage.GaxiaState:FindFirstChild("Round_Other")
check(otherFolder ~= nil and otherFolder:GetAttribute("Players") == "", "Round_Other has players or is missing")

-- A player change while no phase changes (seconds after Start: Wave 0-5, Rest 5-7, Wave 7-12,
-- Rest 12-14, each up to a CheckInterval late).
waitUntil(8.5, started)
boundary()
plot:AddPlayer(player2)
if folder then
	check(folder:GetAttribute("Players") == `{player1.UserId},{player2.UserId}`, `Players after AddPlayer: {folder:GetAttribute("Players")}`)
end
waitUntil(10, started)
boundary()
plot:RemovePlayer(player2)

-- End: Result is written, the container lives about 2 s more, the name is blocked meanwhile.
waitUntil(13, started)
boundary()
plot:End("won")
if folder then
	check(folder.Parent ~= nil and folder:GetAttribute("Result") == "won", "Result was not written at End")
end
local ok, err = pcall(Round.new, plotDef({ player1 }))
check(not ok and string.find(tostring(err), "Plot_1", 1, true) ~= nil, `the name was free during teardown: {err}`)
check(Round.Get("Plot_1") == nil, "Round.Get returns an ended round")
local endedAt = now()
local again: any = nil
while again == nil and now() - endedAt < 4 do
	task.wait(0.1)
	local okNew, round = pcall(Round.new, plotDef({ player1 }))
	if okNew then
		again = round
	end
end
local waited = now() - endedAt
check(again ~= nil, "Plot_1 could not be created again within 4 s")
check(waited >= 1.9 and waited <= 2.3, `the name was freed {waited} s after End`)
if folder then
	check(folder.Parent == nil, "the old container still exists when the name is free")
end
if again then
	again:Start()
	-- End with no result: Result is "ended" at once, before the container goes.
	task.wait(1)
	local newFolder = ReplicatedStorage.GaxiaState:FindFirstChild("Round_Plot_1")
	again:End()
	check(newFolder ~= nil and newFolder:GetAttribute("Result") == "ended", "End() with no result did not write Result \"ended\"")
end

check(writes > 0, "no writes counted")
check(other:IsRunning(), "Other stopped")
if #failures == 0 then
	print("[Writes] ok")
else
	for _, f in failures do
		print(`[Writes] FAIL: {f}`)
	end
end
