local Gaxia = require(game:GetService("ReplicatedStorage").__GaxPkgs)

local failed: { string } = {}
local function check(ok: boolean, what: string)
	if not ok then
		table.insert(failed, what)
	end
end

local Smoother = Gaxia.Smoother
local DT = 1 / 60
local X = Vector3.xAxis

local steady = Smoother.new()
for i = 0, 30 do
	local at = X * (i * 16 * DT)
	check((steady:Step(at, X * 16, DT) - at).Magnitude < 1e-3, `steady motion was changed at frame {i}`)
end

for _, size in { 3, 7.9 } do
	for _, dt in { 1 / 60, 1 / 30 } do
		local s = Smoother.new()
		local last = s:Step(Vector3.zero, Vector3.zero, dt)
		for _ = 1, 60 do
			local now = s:Step(X * size, Vector3.zero, dt)
			check((now - last).Magnitude <= 1, `a correction of {size} moved {(now - last).Magnitude} in one frame`)
			last = now
		end
		check((last - X * size).Magnitude < 0.1, `a correction of {size} did not end at the real place`)
	end
end

local restart = Smoother.new()
restart:Step(Vector3.zero, Vector3.zero, DT)
check(restart:Step(X * 40, Vector3.zero, DT) == X * 40, "a restart was smoothed")

for part = 0.1, 0.9, 0.2 do -- how far into the frame the floor comes
	local s = Smoother.new()
	s:Step(Vector3.new(0, 36 * DT * part, 0), Vector3.new(0, -36, 0), DT)
	for _ = 1, 5 do
		check(s:Step(Vector3.zero, Vector3.zero, DT).Y > -1e-3, "a landing showed below the floor")
	end
end

local moving = Smoother.new()
moving:Step(Vector3.zero, X * 16, DT)
local shown = moving:Step(Vector3.new(16 * DT, 0, 3), X * 16, DT)
check(shown.Z > 0.1 and shown.Z < 0.8, `a correction while moving shows {shown.Z}`)
moving:Clear()
check(moving:Step(X * 6, Vector3.zero, DT) == X * 6, "Clear kept an offset")

local wide = Smoother.new({ RestartDistance = 100, MaxPerFrame = 2 })
wide:Step(Vector3.zero, Vector3.zero, DT)
local first = wide:Step(X * 40, Vector3.zero, DT).X
check(math.abs(first - 2) < 1e-3, `options: the first frame shows {first}, not 2`)
local still = Smoother.new({ MinJump = 5 })
still:Step(Vector3.zero, Vector3.zero, DT)
check(still:Step(X * 4, Vector3.zero, DT) == X * 4, "MinJump was ignored")
check(still:Step(X * 4, Vector3.zero, 0) == X * 4, "a frame of 0 s")

-- a thing whose speed is never told does not leave its drawing behind for good
local untold, most = Smoother.new(), 0
for i = 0, 300 do
	most = math.max(most, (untold:Step(X * i, Vector3.zero, DT) - X * i).Magnitude)
end
check(most <= 8, `the drawing fell {most} studs behind`)

print(if #failed == 0 then "[SmootherTest] ok" else "[SmootherTest] FAIL: " .. table.concat(failed, " | "))
