local Gaxia = require(game:GetService("ReplicatedStorage").__GaxPkgs)
local M = Gaxia.BreakableMath

local failed: { string } = {}
local function check(ok: boolean, what: string)
	if not ok then
		table.insert(failed, what)
	end
end
local function box(x: number, y: number, z: number, size: Vector3?): { frame: CFrame, size: Vector3 }
	return { frame = CFrame.new(x, y, z), size = size or Vector3.new(4, 4, 4) }
end

local a = box(0, 0, 0)
for _, turn in { CFrame.identity, CFrame.Angles(0, math.rad(37), 0), CFrame.Angles(0.4, 1.1, -0.3) } do
	local function touch(b: any, gap: number?): boolean
		-- the whole pair turned and moved: the answer must not change, nor with the two swapped
		local move = CFrame.new(100, -20, 7) * turn
		local first = { frame = move * a.frame, size = a.size }
		local second = { frame = move * b.frame, size = b.size }
		local answer = M.FacesTouch(first, second, gap or 0.1)
		check(answer == M.FacesTouch(second, first, gap or 0.1), "not the same the other way round")
		return answer
	end
	check(touch(box(4, 0, 0)) and touch(box(0, 4, 0)) and touch(box(0, 0, -4)), "neighbours on each side")
	check(touch(box(4.08, 0, 0)), "a gap of 0.08")
	check(not touch(box(4.3, 0, 0)), "a gap of 0.3")
	check(not touch(box(4, 4, 0)) and not touch(box(4, 0, 4)) and not touch(box(4, 4, 4)), "edge to edge, corner to corner")
	check(touch(box(4, 2, 0)), "half a side")
	check(touch(box(2.5, 0, 0, Vector3.new(1, 12, 12))), "a thin wall")
	check(touch(box(0, -2.5, 0, Vector3.new(500, 1, 500))), "a floor much bigger than the box")
	check(touch(box(3, 0, 0)), "boxes that overlap a little")
	check(not touch(box(40, 0, 0)), "far away")
end
check(not M.FacesTouch(a, { frame = CFrame.new(5.2, 0, 0) * CFrame.Angles(0, math.rad(45), 0), size = Vector3.new(4, 4, 4) }, 0.1), "a turned box whose edge is 0.4 away")

-- A ball: radius 1, a wall 0.2 thick at x = 10.
local wall = box(10, 0, 0, Vector3.new(0.2, 20, 20))
for _, speed in { 3, 12, 60, 400 } do
	local share, at = M.Reach(wall, Vector3.zero, Vector3.new(speed, 0, 0), 1)
	if speed < 8 then
		check(share == nil, "reached a wall that is too far")
	else
		check(share ~= nil and at ~= nil and math.abs(at.X - 9.9) < 1e-3, `a step of {speed} studs jumps over the wall`)
		check(share ~= nil and math.abs(share * speed - 8.9) < 0.6, "touches at the wrong moment")
	end
end
check(M.Reach(wall, Vector3.zero, Vector3.new(0, 60, 0), 1) == nil, "a ball that flies past")
check(M.Reach(wall, Vector3.new(9.5, 0, 0), Vector3.zero, 1) == 0, "a ball that touches already")
check((M.NearestPoint(wall, Vector3.new(10.05, 3, 0)) - Vector3.new(10.05, 3, 0)).Magnitude < 1e-3, "a point inside")

-- a - b - c   d - e
local graph = { a = { b = true }, b = { a = true, c = true }, c = { b = true }, d = { e = true }, e = { d = true } } :: { [string]: { [string]: any } }
local held = M.Connected({ "a" }, function(item: string)
	return graph[item]
end)
check(held.a and held.b and held.c and not held.d and not held.e, "what hangs together")

print(if #failed == 0 then "[BreakableMath] ok" else "[BreakableMath] FAIL: " .. table.concat(failed, " | "))
