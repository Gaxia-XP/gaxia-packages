-- (round-phases) Each case runs its own round at the same time; the script prints
-- "[Round] ok" when every check passed, or one "[Round] FAIL: …" line per failed check.
local GaxiaServer = require(game:GetService("ServerStorage").__GaxPkgs_Server)
local Round = GaxiaServer.Round

local CHECK = 0.25 -- Config.Round.CheckInterval
local TOLERANCE = CHECK + 0.02 -- one check interval, plus a frame

local failures: { string } = {}
local running = 0

local function now(): number
	return workspace:GetServerTimeNow()
end

local function check(ok: boolean, what: string): ()
	if not ok then
		table.insert(failures, what)
	end
end

-- `t` is `want`, or up to one check later per phase boundary before it.
local function near(t: number?, want: number, boundaries: number?): boolean
	return t ~= nil and t >= want - 0.02 and t <= want + (boundaries or 1) * CHECK + 0.02
end

local function case(name: string, fn: () -> ()): ()
	running += 1
	task.spawn(function()
		local ok, err = pcall(fn)
		if not ok then
			table.insert(failures, `{name}: {err}`)
		end
		running -= 1
	end)
end

-- 1. Phases A(2) → B(3), then the round ends by itself.
case("order", function()
	local seen: { string } = {}
	local reasons: { string } = {}
	local endedAt: number? = nil
	local endedWith: any = "unset"
	local r = Round.new({ name = "Order", phases = { { name = "A", length = 2 }, { name = "B", length = 3 } } })
	local t0 = now()
	r.PhaseChanged:Connect(function(phase: string, _wave: number, reason: string)
		table.insert(seen, phase)
		table.insert(reasons, reason)
	end)
	r.Ended:Connect(function(result: any)
		endedAt = now() - t0
		endedWith = result
	end)
	r:Start()
	check(r.phase == "A" and r:IsRunning(), "order: A is the phase right after Start")
	task.wait(6)
	check(table.concat(seen, ",") == "A,B", `order: PhaseChanged A,B (got {table.concat(seen, ",")})`)
	check(reasons[2] == "time", `order: B starts because A's time ran out (got {tostring(reasons[2])})`)
	check(near(endedAt, 5, 2), `order: Ended at about 5 s (got {tostring(endedAt)})`)
	check(endedWith == nil, `order: Ended with nil (got {tostring(endedWith)})`)
	check(not r:IsRunning(), "order: IsRunning is false after the end")
end)

-- 2. endWhen true at 1 s on a 10 s phase: reason "done"; the next one times out: reason "time".
case("done", function()
	local t0 = now()
	local starts: { [string]: number } = {}
	local reasons: { [string]: string } = {}
	local exits: { [string]: string } = {}
	local r = Round.new({
		name = "Done",
		phases = {
			{
				name = "P",
				length = 10,
				endWhen = function()
					return now() - t0 >= 1
				end,
				onExit = function(_r, reason: string)
					exits.P = reason
				end,
			},
			{
				name = "Q",
				length = 1,
				onExit = function(_r, reason: string)
					exits.Q = reason
				end,
			},
			{ name = "R", length = 1 },
		},
	})
	r.PhaseChanged:Connect(function(phase: string, _wave: number, reason: string)
		starts[phase] = now() - t0
		reasons[phase] = reason
	end)
	r:Start()
	task.wait(4)
	check(near(starts.Q, 1), `done: Q starts at about 1 s (got {tostring(starts.Q)})`)
	check(reasons.Q == "done" and exits.P == "done", `done: P ends "done" (got {tostring(reasons.Q)}, {tostring(exits.P)})`)
	check(reasons.R == "time" and exits.Q == "time", `done: Q ends "time" (got {tostring(reasons.R)}, {tostring(exits.Q)})`)
end)

-- 3. A loop Wave(1) → Rest(1, back to Wave, next wave); the game ends it with "lost".
case("loop", function()
	local exitReason: string? = nil
	local exitPhase: string? = nil
	local endedWith: any = "unset"
	local r = Round.new({
		name = "Loop",
		phases = {
			{
				name = "Wave",
				length = 1,
				onExit = function(rr, reason: string)
					exitReason = reason
					exitPhase = rr.phase
				end,
			},
			{
				name = "Rest",
				length = 1,
				nextPhase = "Wave",
				nextWave = true,
				onExit = function(rr, reason: string)
					exitReason = reason
					exitPhase = rr.phase
				end,
			},
		},
	})
	r.Ended:Connect(function(result: any)
		endedWith = result
	end)
	r:Start()
	-- Wave 4 starts at 6 s, up to one check later per boundary (6): it holds at 7.6 s.
	task.wait(7.6)
	check(r.wave == 4, `loop: wave 4 after about 6 s (got {r.wave} {r.phase})`)
	local current = r.phase
	exitReason = nil
	r:End("lost")
	check(exitReason == "end" and exitPhase == current, `loop: onExit of {current} gets "end" (got {tostring(exitReason)} {tostring(exitPhase)})`)
	check(endedWith == "lost", `loop: Ended gets "lost" (got {tostring(endedWith)})`)
	check(not r:IsRunning(), "loop: not running after End")
end)

-- 4. An onEnter that errors: the round moves on with reason "error".
case("boom", function()
	local t0 = now()
	local fAt: number? = nil
	local fReason: string? = nil
	local r = Round.new({
		name = "Boom",
		phases = {
			{
				name = "E",
				length = 5,
				onEnter = function()
					error("boom")
				end,
			},
			{ name = "F", length = 1 },
		},
	})
	r.PhaseChanged:Connect(function(phase: string, _wave: number, reason: string)
		if phase == "F" then
			fAt = now() - t0
			fReason = reason
		end
	end)
	r:Start()
	task.wait(2)
	check(fReason == "error", `boom: F starts with reason "error" (got {tostring(fReason)})`)
	check(fAt ~= nil and fAt <= TOLERANCE, `boom: F starts within a check (got {tostring(fAt)})`)
end)

-- 5. An onEnter that yields 5 s on a 1 s phase: the phase still ends at 1 s; its late
--    calls on the dead handle do nothing.
case("yield", function()
	local t0 = now()
	local zAt: number? = nil
	local lateCurrent: boolean? = nil
	local r = Round.new({
		name = "Yield",
		phases = {
			{
				name = "Y",
				length = 1,
				onEnter = function(_r, phase)
					task.wait(5)
					lateCurrent = phase:IsCurrent()
					phase:Next()
					phase:End("late")
				end,
			},
			{ name = "Z", length = 10 },
		},
	})
	r.PhaseChanged:Connect(function(phase: string)
		if phase == "Z" then
			zAt = now() - t0
		end
	end)
	r:Start()
	task.wait(6)
	check(near(zAt, 1), `yield: Z starts at about 1 s (got {tostring(zAt)})`)
	check(lateCurrent == false, "yield: the handle is not current after its phase")
	check(r:IsRunning() and r.phase == "Z", `yield: late handle calls did nothing (got {r.phase})`)
	r:End()
end)

-- 6. A handle kept from wave 1, used at wave 2, does nothing.
case("handle", function()
	local kept: any = nil
	local r = Round.new({
		name = "Handle",
		phases = {
			{
				name = "Wave",
				length = 1,
				onEnter = function(rr, phase)
					if rr.wave == 1 then
						kept = phase
					end
				end,
			},
			{ name = "Rest", length = 1, nextPhase = "Wave", nextWave = true },
		},
	})
	r:Start()
	task.wait(2.75)
	check(r.wave == 2 and r.phase == "Wave", `handle: wave 2 at 2.75 s (got {r.wave} {r.phase})`)
	local endsAt = r.endsAt
	check(kept ~= nil and kept:IsCurrent() == false, "handle: the wave 1 handle is not current")
	kept:Next()
	check(r.wave == 2 and r.phase == "Wave" and r.endsAt == endsAt, "handle: Next on the old handle did nothing")
	kept:End("late")
	check(r:IsRunning(), "handle: End on the old handle did nothing")
	r:End()
end)

-- 7. End inside onEnter: onExit once, Ended once.
case("endInEnter", function()
	local exits = 0
	local exitReason: string? = nil
	local ends = 0
	local onEnds = 0
	local r = Round.new({
		name = "EndInEnter",
		phases = {
			{
				name = "X",
				length = 5,
				onEnter = function(rr)
					rr:End("x")
				end,
				onExit = function(_r, reason: string)
					exits += 1
					exitReason = reason
				end,
			},
		},
		onEnd = function()
			onEnds += 1
		end,
	})
	r.Ended:Connect(function()
		ends += 1
	end)
	r:Start()
	task.wait(1)
	check(exits == 1 and exitReason == "end", `endInEnter: onExit once with "end" (got {exits} {tostring(exitReason)})`)
	check(ends == 1 and onEnds == 1, `endInEnter: Ended and onEnd once (got {ends} {onEnds})`)
	check(not r:IsRunning(), "endInEnter: not running")
end)

-- 8. A 0-length phase hands over on the next check; a loop of two 0-length phases
--    advances at most once per check.
case("zero", function()
	local t0 = now()
	local z1At: number? = nil
	local r = Round.new({ name = "Zero", phases = { { name = "Z0", length = 0 }, { name = "Z1", length = 1 } } })
	r.PhaseChanged:Connect(function(phase: string)
		if phase == "Z1" then
			z1At = now() - t0
		end
	end)
	r:Start()
	check(r.phase == "Z0", "zero: still Z0 in the frame it started")
	task.wait(0.5)
	check(z1At ~= nil and z1At > 0 and z1At <= TOLERANCE, `zero: Z1 starts on the next check (got {tostring(z1At)})`)

	local changes = 0
	local spin = Round.new({
		name = "Spin",
		phases = { { name = "L1", length = 0, nextPhase = "L2" }, { name = "L2", length = 0, nextPhase = "L1" } },
	})
	spin.PhaseChanged:Connect(function()
		changes += 1
	end)
	spin:Start()
	task.wait(2)
	spin:End()
	-- 1 for the start, then at most one per 0.25 s check over 2 s.
	check(changes >= 5 and changes <= 1 + 2 / 0.25, `zero: a 0-length loop advances once per check (got {changes} changes in 2 s)`)
end)

-- 9. r.trove is cleaned when the phase ends; r.roundTrove when the round ends.
case("troves", function()
	local phasePart: Part? = nil
	local roundPart: Part? = nil
	local r = Round.new({
		name = "Troves",
		phases = {
			{
				name = "T1",
				length = 1,
				onEnter = function(rr)
					local a = Instance.new("Part")
					a.Parent = workspace
					phasePart = rr.trove:Add(a)
					local b = Instance.new("Part")
					b.Parent = workspace
					roundPart = rr.roundTrove:Add(b)
				end,
			},
			{ name = "T2", length = 1 },
		},
	})
	r:Start()
	task.wait(1.5)
	check(phasePart ~= nil and phasePart.Parent == nil, "troves: the phase's Part is destroyed when the phase ends")
	check(roundPart ~= nil and roundPart.Parent == workspace, "troves: the roundTrove Part survives the phase")
	task.wait(1.25)
	check(not r:IsRunning(), "troves: the round ended after T2")
	check(roundPart ~= nil and roundPart.Parent == nil, "troves: the roundTrove Part is destroyed at End")
end)

-- 10. GoTo from onExit picks the next phase (and wave) instead of the default.
case("gotoInExit", function()
	local seen: { string } = {}
	local r = Round.new({
		name = "GotoInExit",
		phases = {
			{
				name = "Play",
				length = 1,
				onExit = function(rr, reason: string)
					if reason == "time" then
						rr:GoTo("Lose", 3)
					end
				end,
			},
			{ name = "Win", length = 5 },
			{ name = "Lose", length = 5 },
		},
	})
	r.PhaseChanged:Connect(function(phase: string)
		table.insert(seen, phase)
	end)
	r:Start()
	task.wait(1.75)
	check(table.concat(seen, ",") == "Play,Lose", `gotoInExit: Play then Lose (got {table.concat(seen, ",")})`)
	check(r.phase == "Lose" and r.wave == 3, `gotoInExit: in Lose at wave 3 (got {r.phase} {r.wave})`)
	r:End()
end)

-- 11. Every phase's clock starts when it starts: endsAt - start == length, and endsAt
--     is never earlier than the moment the phase started (no catching up after a stall).
case("clock", function()
	local lengths = { A = 1, B = 0.5, C = 0 }
	local bad: { string } = {}
	local count = 0
	local r = Round.new({
		name = "Clock",
		phases = {
			{ name = "A", length = 1 },
			{ name = "B", length = 0.5 },
			{ name = "C", length = 0, nextPhase = "A", nextWave = true },
		},
	})
	r.PhaseChanged:Connect(function(phase: string)
		count += 1
		local startedAt = now()
		local endsAt = r.endsAt
		if endsAt == nil or math.abs(endsAt - startedAt - lengths[phase]) > 1e-6 or endsAt < startedAt then
			table.insert(bad, `{phase}: endsAt {tostring(endsAt)} started {startedAt}`)
		end
	end)
	r:Start()
	task.wait(5)
	r:End()
	check(count >= 6, `clock: phases advanced (got {count})`)
	check(#bad == 0, `clock: endsAt = start + length ({table.concat(bad, "; ")})`)
end)

-- 12. A trove of an ended phase or round cleans anything added to it later, at once: a
--     late spawn through a dead handle's trove, or through r.trove after End from onExit.
case("deadTrove", function()
	local kept: any = nil
	local r = Round.new({
		name = "DeadTrove",
		phases = {
			{
				name = "D1",
				length = 0.5,
				onEnter = function(_r, phase)
					kept = phase
				end,
			},
			{ name = "D2", length = 5 },
		},
	})
	r:Start()
	task.wait(1)
	check(r.phase == "D2", `deadTrove: in D2 (got {r.phase})`)
	local late = Instance.new("Part")
	late.Parent = workspace
	kept.trove:Add(late)
	check(late.Parent == nil, "deadTrove: a Part added through a dead handle's trove is destroyed")
	local current = Instance.new("Part")
	current.Parent = workspace
	r.trove:Add(current)
	check(current.Parent == workspace, "deadTrove: the current phase's trove keeps what it gets")
	r:End()

	local e = Round.new({
		name = "EndInExit",
		phases = {
			{
				name = "X",
				length = 0.5,
				onExit = function(rr, reason: string)
					if reason == "time" then
						rr:End("lost")
					end
				end,
			},
			{ name = "Y", length = 5 },
		},
	})
	e:Start()
	task.wait(1)
	check(not e:IsRunning(), "deadTrove: End from onExit ended the round")
	local after = Instance.new("Part")
	after.Parent = workspace
	e.trove:Add(after)
	check(after.Parent == nil, "deadTrove: a Part added to r.trove after End (from onExit) is destroyed")
	local afterRound = Instance.new("Part")
	afterRound.Parent = workspace
	e.roundTrove:Add(afterRound)
	check(afterRound.Parent == nil, "deadTrove: a Part added to r.roundTrove after End is destroyed")
end)

task.wait(1)
while running > 0 do
	task.wait(0.5)
end
if #failures == 0 then
	print("[Round] ok")
else
	for _, failure in failures do
		print(`[Round] FAIL: {failure}`)
	end
end
