-- (round-debug / round-debug-live) The same script runs in Studio and outside it.
-- In Studio it prints "[Debug] ok" when every Debug tool worked; outside Studio it prints
-- "[Debug live] ok" when every tool returned false and changed nothing. Failures print
-- one "[Debug] FAIL: …" (or "[Debug live] FAIL: …") line each.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local GaxiaServer = require(game:GetService("ServerStorage").__GaxPkgs_Server)
local Gaxia = require(ReplicatedStorage.__GaxPkgs)
local Round = GaxiaServer.Round
local Debug = Round.Debug

local studio = RunService:IsStudio()
local tag = if studio then "[Debug]" else "[Debug live]"

local failures: { string } = {}
local function check(ok: boolean, what: string): ()
	if not ok then
		table.insert(failures, what)
	end
end

local function stateOf(name: string): any
	return Gaxia.State.Get(`Round_{name}`)
end

local reasons: { string } = {}
local round = Round.new({
	name = "Plot_1",
	phases = {
		{ name = "Prep", length = 20 },
		{ name = "Wave", length = 30, nextPhase = "Rest" },
		{ name = "Rest", length = 20 },
	},
})
round.PhaseChanged:Connect(function(_phase: string, _wave: number, reason: string)
	table.insert(reasons, reason)
end)
round:Start()

if studio then
	-- Skip: Prep → Wave, reason "skipped".
	check(Debug.Skip("Plot_1") == true, "Skip returned false")
	check(round.phase == "Wave", `Skip: phase is {round.phase}`)
	check(reasons[#reasons] == "skipped", `Skip: reason is {tostring(reasons[#reasons])}`)

	-- GoTo with a wave.
	check(Debug.GoTo("Plot_1", "Wave", 7) == true, "GoTo returned false")
	check(round.wave == 7, `GoTo: wave is {round.wave}`)
	check(stateOf("Plot_1"):Get("Wave") == 7, "GoTo: state Wave is not 7")
	check(Debug.GoTo("Plot_1", "Nope") == false, "GoTo of an unknown phase returned true")
	check(Debug.Skip("Nobody") == false, "Skip of an unknown round returned true")

	-- Freeze for 3 s: TimeLeft stays, Frozen and EndsAt (the time left) in the state;
	-- round.endsAt is nil while frozen; unfreeze resumes.
	-- (Wait for the player first: DebugHud.client.lua checks the frozen countdown.)
	local waited = 0
	while #game:GetService("Players"):GetPlayers() == 0 and waited < 5 do
		waited += task.wait()
	end
	check(Debug.Freeze("Plot_1", true) == true, "Freeze returned false")
	local left = round:TimeLeft()
	workspace:SetAttribute("FrozenLeft", left)
	check(stateOf("Plot_1"):Get("Frozen") == true, "Freeze: Frozen is not true")
	check(math.abs(stateOf("Plot_1"):Get("EndsAt") - left) < 0.01, `Freeze: EndsAt is {stateOf("Plot_1"):Get("EndsAt")}, not the time left {left}`)
	check(round.endsAt == nil, "Freeze: round.endsAt is not nil")
	task.wait(3)
	check(math.abs(round:TimeLeft() - left) < 0.01, `Freeze: TimeLeft moved from {left} to {round:TimeLeft()}`)
	check(Debug.Freeze("Plot_1", false) == true, "unfreeze returned false")
	check(stateOf("Plot_1"):Get("Frozen") == false, "unfreeze: Frozen is not false")
	check(math.abs(round:TimeLeft() - left) < 0.05, `unfreeze: TimeLeft is {round:TimeLeft()}, was {left}`)
	local endsAt = stateOf("Plot_1"):Get("EndsAt")
	check(math.abs(endsAt - (workspace:GetServerTimeNow() + left)) < 0.05, "unfreeze: EndsAt is not now + time left")
	task.wait(1)
	check(left - round:TimeLeft() > 0.9, "unfreeze: the clock did not run again")

	-- A frozen phase does not end on time.
	Debug.SetLengths("Plot_1", { Rest = 1 })
	Debug.GoTo("Plot_1", "Rest")
	check(round:TimeLeft() > 0.9 and round:TimeLeft() <= 1.01, `SetLengths: Rest has {round:TimeLeft()} s`)
	Debug.Freeze("Plot_1", true)
	task.wait(1.6)
	check(round.phase == "Rest", `a frozen phase ended: {round.phase}`)
	Debug.Freeze("Plot_1", false)

	-- SetLengths({Wave = 1}) shortens the next Wave (not the running phase).
	Debug.SetLengths("Plot_1", { Wave = 1 })
	Debug.GoTo("Plot_1", "Prep")
	check(round:TimeLeft() > 19, "SetLengths changed a phase that did not ask for it")
	Debug.Skip("Plot_1") -- Prep → Wave
	check(round.phase == "Wave" and round:TimeLeft() <= 1.01, `SetLengths: Wave has {round:TimeLeft()} s`)
	task.wait(1.6)
	check(round.phase == "Rest" and reasons[#reasons] == "time", `Wave did not end on time: {round.phase} / {reasons[#reasons]}`)
else
	local phase, wave = round.phase, round.wave
	check(Debug.Skip("Plot_1") == false, "Skip returned true")
	check(Debug.GoTo("Plot_1", "Wave", 7) == false, "GoTo returned true")
	check(Debug.Freeze("Plot_1", true) == false, "Freeze returned true")
	check(Debug.SetLengths("Plot_1", { Prep = 1 }) == false, "SetLengths returned true")
	task.wait(1.5)
	check(round.phase == phase and round.wave == wave, "the round changed")
	check(round:TimeLeft() > 17, `Prep was shortened: {round:TimeLeft()}`)
	check(stateOf("Plot_1"):Get("Frozen") == false, "Frozen changed")
	check(#reasons == 1 and reasons[1] == "", "PhaseChanged fired again")
end

round:End()
if #failures == 0 then
	print(`{tag} ok`)
else
	for _, f in failures do
		print(`{tag} FAIL: {f}`)
	end
end
