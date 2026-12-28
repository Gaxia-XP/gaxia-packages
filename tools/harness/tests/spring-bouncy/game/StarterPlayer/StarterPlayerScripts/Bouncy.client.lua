local Gaxia = require(game:GetService("ReplicatedStorage").__GaxPkgs)

local failed: { string } = {}
local function check(ok: boolean, what: string)
	if not ok then
		table.insert(failed, what)
	end
end

local Spring = Gaxia.Spring
local function near(a: number, b: number, by: number): boolean
	return math.abs(a - b) <= by
end

-- 0 -> 1: a damping of 0.4 passes the target by exp(-pi * 0.4 / sqrt(1 - 0.4^2)) = 25%.
local bouncy = Spring.Bouncy(0, 3, 0.4)
bouncy.Target = 1
local top = 0
for _ = 1, 600 do
	top = math.max(top, bouncy:Update(1 / 240))
end
check(near(top, 1.254, 0.002), `overshoot {top}`)
check(near(bouncy.Current, 1, 1e-3) and near(bouncy.Velocity, 0, 1e-2), "did not settle")

-- Damping 1 (and more) never passes the target.
for _, damping in { 1, 3 } do
	local calm = Spring.Bouncy(0, 3, damping)
	calm.Target = 1
	local highest = 0
	for _ = 1, 600 do
		highest = math.max(highest, calm:Update(1 / 60))
	end
	check(highest <= 1 and near(highest, 1, 1e-3), `damping {damping} reached {highest}`)
end

-- One frame of 0.3 s ends where 18 frames of 1/60 s do, and where a very fine integration does.
local slow, fast, position, speed = Spring.Bouncy(2, 4, 0.3), Spring.Bouncy(2, 4, 0.3), 2, 10
slow:Impulse(10)
fast:Impulse(10)
slow.Target, fast.Target = 5, 5
slow:Update(0.3)
local w, h = 4 * 2 * math.pi, 1e-5
for _ = 1, 18 do
	fast:Update(1 / 60)
end
for _ = 1, 30000 do
	speed += (w * w * (5 - position) - 2 * 0.3 * w * speed) * h
	position += speed * h
end
check(near(slow.Current, fast.Current, 1e-6) and near(slow.Velocity, fast.Velocity, 1e-4), "depends on the frame rate")
check(near(slow.Current, position, 5e-3), `the formula gives {slow.Current}, the integration {position}`)

-- A frame of 10 s does not blow up.
slow:Update(10)
check(near(slow.Current, 5, 1e-3), "unstable on a long frame")

local vector = Spring.Bouncy(Vector3.zero)
vector:Impulse(Vector3.new(0, 10, 0))
check(vector:Update(1 / 60).Y > 0, "Vector3 impulse")
vector:Reset(Vector3.new(1, 2, 3))
check(vector:Update(1 / 60) == Vector3.new(1, 2, 3), "Reset")
check(Spring.Bouncy(Vector2.zero):Update(1 / 60) == Vector2.zero, "Vector2")
check(not pcall(Spring.Bouncy, CFrame.identity), "took a CFrame")
check(not pcall(Spring.Bouncy, 0, 0), "took frequency 0")

local old = Spring.new(0, 0.2)
check(old.SmoothTime == 0.2 and old.MaxSpeed == math.huge and (old :: any).Frequency == nil, "Spring.new changed")

print(if #failed == 0 then "[Bouncy] ok" else "[Bouncy] FAIL: " .. table.concat(failed, " | "))
