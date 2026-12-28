local Gaxia = require(game:GetService("ReplicatedStorage").__GaxPkgs)

local failed: { string } = {}
local function check(ok: boolean, what: string)
	if not ok then
		table.insert(failed, what)
	end
end

local Dash, DashMath = Gaxia.Dash, Gaxia.DashMath
local Players = game:GetService("Players")
type Plane = { normal: Vector3, at: number } -- the wall is where position:Dot(normal) == at

-- ── The maths, against flat walls, for a point body ──
local function run(start: Vector3, velocity: Vector3, walls: { Plane }, dt: number): (Vector3, number)
	local position, closest = start, math.huge
	for _ = 1, math.round(0.5 / dt) do
		position += DashMath.Slide(velocity, function(v: Vector3)
			local first: DashMath.Wall?, soonest = nil, math.huge
			for _, wall in walls do
				local gap, into = position:Dot(wall.normal) - wall.at, -v:Dot(wall.normal)
				if into > 1e-6 and gap / into < soonest and gap / into * v.Magnitude <= DashMath.LookAhead(v.Magnitude) then
					first, soonest = { Normal = wall.normal, Gap = gap }, gap / into
				end
			end
			return first
		end) * dt
		for _, wall in walls do
			closest = math.min(closest, position:Dot(wall.normal) - wall.at)
		end
	end
	return position, closest
end
local east: Plane = { normal = Vector3.new(-1, 0, 0), at = -10 } -- a wall at x = 10
local north: Plane = { normal = Vector3.new(0, 0, -1), at = -10 } -- a wall at z = 10

for _, dt in { 1 / 240, 1 / 60, 1 / 30 } do
	local free = run(Vector3.zero, Vector3.new(50, 0, 0), {}, dt)
	check(math.abs(free.X - 25) < 0.01, "slower in the open")
	local straight, gap = run(Vector3.zero, Vector3.new(50, 0, 0), { east }, dt)
	check(gap >= -1e-4 and straight.X > 9.5, `straight into a wall: x {straight.X}, gap {gap}`)
	local slide, slideGap = run(Vector3.zero, Vector3.new(35, 0, 35), { east }, dt)
	check(slideGap >= -1e-4 and math.abs(slide.Z - 17.5) < 0.01, `does not slide: {slide}`)
	local corner, cornerGap = run(Vector3.zero, Vector3.new(35, 0, 40), { east, north }, dt)
	check(cornerGap >= -1e-4 and corner.X > 9 and corner.Z > 9, `corner: {corner}, gap {cornerGap}`)
	local touching, touchGap = run(Vector3.new(10, 0, 0), Vector3.new(50, 0, 0), { east }, dt)
	check(touching.X == 10 and touchGap == 0, "pushes a wall it touches")
end
check(DashMath.Limit(Vector3.new(-50, 0, 0), { Normal = Vector3.new(-1, 0, 0), Gap = -1 }) == Vector3.new(-50, 0, 0), "cannot leave a wall")
check(DashMath.WallNormal(Vector3.yAxis, 60) == nil and DashMath.WallNormal(-Vector3.yAxis, 60) == nil, "ground or ceiling is a wall")
check(DashMath.WallNormal(Vector3.new(1, 1, 0).Unit, 60) == nil, "a 45 degree ramp is a wall")
local steep = DashMath.WallNormal(Vector3.new(1, 0.2, 0).Unit, 60)
check(steep ~= nil and (steep - Vector3.xAxis).Magnitude < 1e-4, "a leaning wall is not a wall")

-- ── The live dash ──
local player = Players.LocalPlayer
if not player.Character then
	check(Dash.Start() == false, "dashed without a character")
end
local character = player.Character or player.CharacterAdded:Wait()
local root = character:WaitForChild("HumanoidRootPart") :: BasePart
local humanoid = character:WaitForChild("Humanoid") :: Humanoid
task.wait(0.5)

check(not Dash.IsDashing(), "dashing before Start")
check(Dash.Start(Vector3.new(0, 9, -3), { Speed = 40, Time = 0.3 }), "Start refused")
local force = root:FindFirstChildWhichIsA("LinearVelocity", true) :: LinearVelocity
check(force ~= nil and (force.PlaneVelocity - Vector2.new(0, -40)).Magnitude < 1e-3, "wrong push")
task.wait(0.2)
check(Dash.IsDashing(), "ended early")
task.wait(0.15)
check(not Dash.IsDashing() and root:FindFirstChild("Gaxia_Dash") == nil, "did not end or clean up")

Dash.Start(Vector3.xAxis)
Dash.Start(Vector3.zAxis) -- replaces the first
local count = 0
for _, child in root:GetChildren() do
	count += if child.Name == "Gaxia_Dash" then 1 else 0
end
check(count == 1, `{count} pushes at once`)
Dash.Stop()
Dash.Stop()
check(not Dash.IsDashing() and root:FindFirstChild("Gaxia_Dash") == nil, "Stop left a push")

check(Dash.Start() and Dash.IsDashing(), "no direction: refused") -- straight ahead
Dash.Stop()
root.Anchored = true
check(not Dash.Start(Vector3.xAxis), "dashed while anchored")
root.Anchored = false
Dash.Start(Vector3.xAxis, { Time = 5 })
humanoid.Health = 0
task.wait(0.1)
check(not Dash.IsDashing(), "goes on after death")
check(not Dash.Start(Vector3.xAxis), "dashed while dead")

print(if #failed == 0 then "[Dash] ok" else "[Dash] FAIL: " .. table.concat(failed, " | "))
