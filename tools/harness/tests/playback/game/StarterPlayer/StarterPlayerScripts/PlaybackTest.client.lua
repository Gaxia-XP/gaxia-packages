local Playback = require(game:GetService("ReplicatedStorage").__GaxPkgs).Playback
local failures: { string } = {}
local function check(ok: boolean, what: string): ()
	if not ok then
		table.insert(failures, what)
	end
end
local function near(a: number, b: number): boolean
	return math.abs(a - b) < 1e-6
end
type Snap = { t: number, round: number?, rate: number?, events: { any }?, x: number }

-- The client's clock is 1000 s ahead of the server's; messages take 0.05 s. x = 10 t.
local function snap(t: number, more: { [string]: any }?): Snap
	local s: any = more or {}
	s.t, s.x = t, t * 10
	return s
end
local function x(p: any, real: number): number
	local s = p:Sample(real)
	return s.older.x + (s.newer.x - s.older.x) * s.alpha
end

do -- smooth, and a message that comes late moves nothing
	local p = Playback.new({ Delay = 0.2 })
	check(p:Sample(1000) == nil, "nothing before the first")
	for i = 0, 3 do
		p:Push(snap(i / 10), 1000 + i / 10 + 0.05)
	end
	check(near(x(p, 1000.4), 1.5), "between two snapshots")
	p:Push(snap(0.4), 1000.58) -- 0.13 s late
	check(near(x(p, 1000.6), 3.5), "a late message")
	check(near(x(p, 1009), 4), "holds still past the newest")
	check(near(x(p, 1000.6), 4), "never back in time")
end
do -- events: once, when due, with their age
	local p = Playback.new({
		Delay = 0.2,
		Due = function(event, s)
			return s.t - (event.early or 0), event.name .. "!"
		end,
	})
	p:Push(snap(0), 1000)
	p:Push(snap(0.1, { events = { { name = "hit" }, { name = "shot", early = 0.1 } } }), 1000.1)
	check(#p.pending == 2 and p.pending[2].extra == "shot!", "pending")
	local s = p:Sample(1000.25)
	check(#s.due == 1 and s.due[1].event.name == "shot" and near(s.due[1].age, 0.05) and s.due[1].extra == "shot!", "the early one first")
	check(#p:Sample(1000.26).due == 0, "only once")
	check(#p:Sample(1000.31).due == 1 and #p.pending == 0, "then the other")
end
do -- rounds
	local p = Playback.new({ Delay = 0 })
	p:Push(snap(5, { round = 1 }), 1005)
	check(p:Sample(1005).roundChanged == false, "the first round replaces nothing")
	p:Push(snap(6, { round = 2 }), 1006)
	check(p:Sample(1006).roundChanged and not p:Sample(1006).roundChanged, "a new round, told once")
	p:Stop()
	p:Push(snap(7, { round = 2 }), 1007)
	check(p:Sample(1007) == nil, "after Stop nothing more of that round")
	p:Push(snap(8, { round = 3 }), 1008)
	check(p:Sample(1008).roundChanged, "the next one")
end
do -- twice as fast, then paused, then on: play time never jumps
	local p = Playback.new({ Delay = 0.2 })
	local serverT, real, last = 0, 1000, -math.huge
	local function run(seconds: number, rate: number)
		for i = 1, seconds * 20 do
			real += 0.05
			serverT += 0.05 * rate
			p:Push(snap(serverT, { rate = rate }), real)
			local s = p:Sample(real)
			check(s.playTime >= last and s.playTime - last < 0.16 or last == -math.huge, `a jump at rate {rate}: {s.playTime - last}`)
			last = s.playTime
		end
	end
	run(2, 1)
	run(2, 2)
	check(p:GetRate() == 2 and math.abs(last - (serverT - 0.2)) < 0.11, "twice as fast keeps up")
	local before = p:Now(real)
	run(2, 0)
	check(#p.buffer <= 6, `a pause piles up {#p.buffer} snapshots`)
	check(near(p:Now(real), p:Now(real + 5)) and p:Now(real) - before < 0.11, "paused stands still")
	run(1, 1)
	check(math.abs(last - (serverT - 0.2)) < 0.11, "and goes on")
end

print(if #failures == 0 then "[Playback] ok" else "[Playback] FAIL: " .. table.concat(failures, " | "))
