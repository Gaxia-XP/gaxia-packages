-- (round-client) Client side, Player1 only: watches "Plot_1" through Gaxia.Round and prints
-- "[Hud] ok" when every check passed, or one "[Hud] FAIL: …" line per failed check.
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Gaxia = require(game:GetService("ReplicatedStorage").__GaxPkgs)
local Round = Gaxia.Round

if Players.LocalPlayer.Name ~= "Player1" then
	return
end

local FRAME = 1 / 60 + 1e-6

local failures: { string } = {}
local function check(ok: boolean, what: string): ()
	if not ok then
		table.insert(failures, what)
	end
end

local finished = false
local function finish(): ()
	if finished then
		return
	end
	finished = true
	if #failures == 0 then
		print("[Hud] ok")
	else
		for _, f in failures do
			print(`[Hud] FAIL: {f}`)
		end
	end
end
task.delay(17, function()
	check(false, "did not finish in time")
	finish()
end)

local function now(): number
	return workspace:GetServerTimeNow()
end

-- The server's last boundary of Plot_1: phase, wave, server time.
local function serverLog(): (string?, number?, number?)
	local log = workspace:GetAttribute("Plot1Phase")
	if typeof(log) ~= "string" then
		return nil, nil, nil
	end
	local phase, wave, t = string.match(log, "^(%w+)|(%d+)|(.+)$")
	return phase, tonumber(wave), tonumber(t)
end

local view = Round.Watch("Plot_1")
check(view ~= nil, "Watch(\"Plot_1\") returned nil")
if view == nil then
	finish()
	return
end
check(view.name == "Plot_1", `view.name is {view.name}`)
local mine = Round.Mine()
check(#mine == 1 and mine[1] == view, `Mine() has {#mine} views`)
check(Round.Watch("Plot_1") == view, "a second Watch returned another view")

-- Phase and wave follow the server within one frame.
local lagging = false
local follow = RunService.Heartbeat:Connect(function()
	local phase, wave, t = serverLog()
	if phase == nil or lagging then
		return
	end
	local state = view:Get()
	if (state.phase ~= phase or state.wave ~= wave) and now() - (t :: number) > FRAME then
		lagging = true
		check(false, `view shows {state.phase}/{state.wave}, server {phase}/{wave} since {t}`)
	end
end)

-- Changed once per boundary, never with nothing changed.
local baseline = workspace:GetAttribute("Plot1Boundaries") or 0
local changed = 0
local function keyOf(state: any): string
	return `{state.phase}|{state.wave}|{state.endsAt}|{state.frozen}|{table.concat(state.players, ",")}`
end
local lastKey = keyOf(view:Get())
local lastPhase = `{view:Get().phase}|{view:Get().wave}`
local timedWave = false
view.Changed:Connect(function(state: any)
	changed += 1
	local key = keyOf(state)
	check(key ~= lastKey, `Changed fired with nothing changed: {key}`)
	lastKey = key
	local phase, wave, t = serverLog()
	local phaseKey = `{state.phase}|{state.wave}`
	if phaseKey ~= lastPhase and phase == state.phase and wave == state.wave then
		check(now() - (t :: number) <= FRAME, `Changed fired {now() - (t :: number)} s after the server changed phase`)
	end
	lastPhase = phaseKey
	if state.phase == "Wave" and not timedWave then
		timedWave = true
		task.delay(1, function()
			local left = view:TimeLeft()
			check(math.abs(left - 4) <= 0.1, `TimeLeft 1 s into Wave is {left}`)
		end)
	end
end)

local endedWith: string? = nil
view.Ended:Connect(function(result: string)
	check(endedWith == nil, "Ended fired twice")
	endedWith = result
	follow:Disconnect()
	local boundaries = workspace:GetAttribute("Plot1Boundaries") or 0
	-- every boundary after the view was made, except End itself
	check(changed == boundaries - baseline - 1, `Changed fired {changed} times for {boundaries - baseline - 1} boundaries`)
	check(changed >= 4, `only {changed} Changed`)
	check(timedWave, "no Wave phase was timed")
end)

Round.Added:Connect(function(name: string)
	if name ~= "Plot_1" or endedWith == nil then
		return -- the first Plot_1 (when the client was faster than the server)
	end
	check(endedWith == "won", `Ended fired with {endedWith}`)
	task.spawn(function()
		local fresh = Round.Watch("Plot_1")
		check(fresh ~= nil and fresh ~= view, "Watch after Added did not return a new view")
		if fresh then
			local state = fresh:Get()
			check(state.phase == "Wave" and state.wave == 1, `the new round shows {state.phase}/{state.wave}`)
			local again = Round.Mine()
			check(#again == 1 and again[1] == fresh, `Mine() after the restart has {#again} views`)
			-- The server ends it with no result: Ended("ended") while the container still exists.
			fresh.Ended:Connect(function(result: string)
				check(result == "ended", `Ended after End() fired with "{result}"`)
				local gaxiaState = game:GetService("ReplicatedStorage"):FindFirstChild("GaxiaState")
				check(gaxiaState ~= nil and gaxiaState:FindFirstChild("Round_Plot_1") ~= nil, "Ended after End() fired only when the container went")
				finish()
			end)
		else
			finish()
		end
	end)
end)
