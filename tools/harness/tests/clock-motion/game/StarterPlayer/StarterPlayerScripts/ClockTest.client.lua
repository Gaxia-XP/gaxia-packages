local Gaxia = require(game:GetService("ReplicatedStorage").__GaxPkgs)

local failed: { string } = {}
local function check(ok: boolean, what: string)
	if not ok then
		table.insert(failed, what)
	end
end

local ClockMotion = Gaxia.ClockMotion
local BASE, BY = Vector3.new(60, 7, -151), Vector3.new(11, 0, 0)
local function near(a: Vector3, b: Vector3): boolean
	return (a - b).Magnitude < 1e-3
end

-- by default it stands a quarter of the period at each end: here from 0 s to 4 s, and from 8 s to 12 s
for _, t in { 0.01, 2, 3.99, 16.01, 162 } do
	check(near(ClockMotion.Swing(BASE, BY, 16, t), BASE), `not at the base at {t}`)
	check(near(ClockMotion.Swing(BASE, BY, 16, t + 8), BASE + BY), `not at the far end at {t + 8}`)
end
check(near(ClockMotion.Swing(BASE, BY, 16, 6), BASE + BY / 2), "not half way at 6 s")
check(near(ClockMotion.Swing(BASE, BY, 16, 2, 8), BASE + BY), "the phase does not move it on")
check(not near(ClockMotion.Swing(BASE, BY, 16, 0.5, 0, 0), BASE), "rest 0 still rests")
check(near(ClockMotion.Swing(BASE, BY, 16, 0, 0, 0), BASE), "rest 0 never reaches the base")
check(near(ClockMotion.Swing(BASE, BY, 16, 0.01, 0, 5), BASE), "a rest that is too long broke it")

check(ClockMotion.SwingVelocity(BASE, BY, 16, 2, 1 / 60).Magnitude < 1e-3, "it has a speed while it rests")
local at, speed = ClockMotion.Swing(BASE, BY, 16, 6 - 1 / 60), ClockMotion.SwingVelocity(BASE, BY, 16, 6, 1 / 60)
check(speed.X > 1 and near(at + speed / 60, ClockMotion.Swing(BASE, BY, 16, 6)), "the speed does not lead to the next place")

check(ClockMotion.IsOn(2, 1.5, 0) and ClockMotion.IsOn(2, 1.5, 1.99) and ClockMotion.IsOn(2, 1.5, 3.51), "off when it should be on")
check(not ClockMotion.IsOn(2, 1.5, 2.01) and not ClockMotion.IsOn(2, 1.5, 3.49), "on when it should be off")
check(ClockMotion.IsOn(2, 1.5, 0.99, 1) and not ClockMotion.IsOn(2, 1.5, 1.01, 1), "the phase does not move the pulse on")
check(ClockMotion.SwingVelocity(BASE, BY, 16, 6, 0) == Vector3.zero, "a step of 0 s")

print(if #failed == 0 then "[ClockTest] ok" else "[ClockTest] FAIL: " .. table.concat(failed, " | "))
