local M = require(game:GetService("ReplicatedStorage").__GaxPkgs).HitboxMath
local failed = 0
local function check(what: string, got: any, want: any)
	if got ~= want then
		failed += 1
		print(`[HitboxMath] FAIL: {what}: got {got}, want {want}`)
	end
end

local NAN = 0 / 0
local cube = Vector3.new(2, 2, 2)
local at = CFrame.new
local body = Vector3.new(4, 6, 4)

-- Overlap
check("0.1 stud into each other", M.BoxesOverlap(at(0, 0, 0), cube, at(1.9, 0, 0), cube), true)
check("0.1 stud apart", M.BoxesOverlap(at(0, 0, 0), cube, at(2.1, 0, 0), cube), false)
check("apart in height", M.BoxesOverlap(at(0, 0, 0), cube, at(0, 2.1, 0), cube), false)
check("far away", M.BoxesOverlap(at(0, 0, 0), cube, at(50, 0, 0), cube), false)
local turned = CFrame.Angles(0, math.rad(45), 0)
check("a turned box's corner reaches in", M.BoxesOverlap(at(0, 0, 0), cube, at(2.3, 0, 0) * turned, cube), true)
check("a turned box's corner stays out", M.BoxesOverlap(at(0, 0, 0), cube, at(2.5, 0, 0) * turned, cube), false)
-- Two long bars, crossed and each leaning: every face axis says "overlap", only an edge × edge axis tells them apart.
local bar = Vector3.new(10, 1, 1)
local barA = CFrame.Angles(math.rad(45), 0, 0)
local barB = CFrame.Angles(0, math.rad(90), 0) * CFrame.Angles(math.rad(45), 0, 0)
check("crossed bars 1.45 apart don't touch", M.BoxesOverlap(barA, bar, at(0, 1.45, 0) * barB, bar), false)
check("crossed bars 1.35 apart touch", M.BoxesOverlap(barA, bar, at(0, 1.35, 0) * barB, bar), true)
check("a small box inside a big one", M.BoxesOverlap(at(0, 0, 0), Vector3.new(20, 20, 20), at(3, 3, 3), cube), true)
check("NaN position", M.BoxesOverlap(at(NAN, 0, 0), cube, at(0, 0, 0), cube), false)

-- Sweep
local blade = Vector3.new(0.2, 6, 6)
check("a thin blade can't jump over a body", M.SweptOverlap(at(-9, 0, 0), at(9, 0, 0), blade, at(0, 0, 0), at(0, 0, 0), body), true)
check("a small fast bullet can't jump over a body", M.SweptOverlap(at(-9.5, 0, 0), at(9.5, 0, 0), Vector3.new(0.2, 0.2, 0.2), at(0, 0, 0), at(0, 0, 0), Vector3.new(1, 1, 1)), true)
check("a body can't jump over a blade", M.SweptOverlap(at(0, 0, 0), at(0, 0, 0), blade, at(-9, 0, 0), at(9, 0, 0), body), true)
check("a 25 stud jump is a teleport", M.SweptOverlap(at(-12.5, 0, 0), at(12.5, 0, 0), blade, at(0, 0, 0), at(0, 0, 0), body), false)
check("a teleport onto the body still hits", M.SweptOverlap(at(-25, 0, 0), at(0, 0, 0), blade, at(0, 0, 0), at(0, 0, 0), body), true)
check("moving side by side never meets", M.SweptOverlap(at(0, 0, 0), at(18, 0, 0), blade, at(5, 0, 0), at(23, 0, 0), body), false)
check("passing 0.5 stud beside the body", M.SweptOverlap(at(-9, 0, 5.5), at(9, 0, 5.5), blade, at(0, 0, 0), at(0, 0, 0), body), false)
check("standing still and overlapping", M.SweptOverlap(at(0, 0, 0), at(0, 0, 0), blade, at(1, 0, 0), at(1, 0, 0), body), true)

-- Cooldown
local ok, nextAt = M.NextSwing(0, 10, 0.5)
check("first swing", ok, true)
check("next swing time", nextAt, 10.5)
check("0.2 s early", (M.NextSwing(10.5, 10.3, 0.5)), false)
check("0.05 s early", (M.NextSwing(10.5, 10.45, 0.5)), true)
local now, first = 0, 0
nextAt = 0
for i = 1, 100 do
	now = if i == 1 then 0 else nextAt - 0.1
	local allowed
	allowed, nextAt = M.NextSwing(nextAt, now, 0.5)
	check(`early swing {i}`, allowed, true)
end
check("early swings don't add up", now - first >= 49.4 - 1e-6, true)
check("NaN now", (M.NextSwing(0, NAN, 0.5)), false)

-- Hit window: delay 0.2, duration 0.15, rewind 0.5
local function window(client: number, server: number): string
	return M.InHitWindow(client, server, 0.2, 0.15, 0.5)
end
check("in the window", window(0.25, 0.3), "ok")
check("client early", window(0.14, 0.3), "early")
check("client just in", window(0.16, 0.3), "ok")
check("client last moment", window(0.44, 0.5), "ok")
check("client late", window(0.46, 0.5), "late")
check("server early", window(0.25, 0.09), "early")
check("server just in", window(0.25, 0.11), "ok")
check("server last moment", window(0.25, 0.84), "ok")
check("server late", window(0.25, 0.86), "late")
check("client NaN", window(NAN, 0.3), "late")
check("server NaN", window(0.25, NAN), "late")

-- Position gap
check("small gap", M.GapAllowed(5, 0, 6, 0.5), true)
check("big gap, standing", M.GapAllowed(7, 0, 6, 0.5), false)
check("the same gap, running", M.GapAllowed(13, 16, 6, 0.5), true)
check("NaN gap", M.GapAllowed(NAN, 16, 6, 0.5), false)

if failed == 0 then
	print("[HitboxMath] ok")
end
