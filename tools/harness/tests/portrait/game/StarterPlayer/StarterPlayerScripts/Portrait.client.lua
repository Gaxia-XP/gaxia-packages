local Gaxia = require(game:GetService("ReplicatedStorage").__GaxPkgs)
local Portrait = Gaxia.Portrait
local failed: { string } = {}
local function check(ok: boolean, what: string)
	if not ok then
		table.insert(failed, what)
	end
end
local screen = Instance.new("ScreenGui")
screen.Parent = game:GetService("Players").LocalPlayer:WaitForChild("PlayerGui")
local function viewport(width: number, height: number): ViewportFrame
	local v = Instance.new("ViewportFrame")
	v.Size = UDim2.fromOffset(width, height)
	v.Parent = screen
	return v
end
local function part(name: string, position: Vector3, size: Vector3, parent: Instance?): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Size = size
	p.CFrame = CFrame.new(position)
	p.Parent = parent
	return p
end

-- How far the corners of the parts reach in the picture: 1 = the edge of the frame.
local function reach(v: ViewportFrame, names: { string }?): number
	local camera = v.CurrentCamera :: Camera
	local tanUp = math.tan(math.rad(camera.FieldOfView) / 2)
	local tanSide = tanUp * v.AbsoluteSize.X / v.AbsoluteSize.Y
	local most = 0
	for _, thing in v:GetDescendants() do
		if thing:IsA("BasePart") and (names == nil or table.find(names, thing.Name)) then
			for i = 0, 7 do
				local sign = Vector3.new(if i % 2 == 0 then 1 else -1, if i // 2 % 2 == 0 then 1 else -1, if i // 4 == 0 then 1 else -1)
				local at = camera.CFrame:PointToObjectSpace((thing.CFrame * CFrame.new(thing.Size / 2 * sign)).Position)
				most = math.max(most, if at.Z >= 0 then 99 else math.max(math.abs(at.X) / tanSide, math.abs(at.Y) / tanUp) / -at.Z)
			end
		end
	end
	return most
end

for _, size in { Vector3.new(4, 4, 4), Vector3.new(1, 30, 1), Vector3.new(40, 2, 3), Vector3.new(0.2, 0.2, 9) } do
	for _, frame in { Vector2.new(100, 100), Vector2.new(300, 60), Vector2.new(60, 300) } do
		for _, yaw in { 0, 30, 200 } do
			local v = viewport(frame.X, frame.Y)
			local thing = part("Thing", Vector3.new(500, 20, -30), size)
			thing.CFrame *= CFrame.Angles(0.3, 1, 2)
			check(Portrait.Show(v, thing, { Yaw = yaw, Pitch = 25 }), "Show said no")
			local r = reach(v)
			check(r <= 0.93 and r > 0.4, `{size} in {frame} at {yaw}: reaches {r}`)
			v:Destroy()
		end
	end
end

-- The model fills the picture: something touches the margin, whatever the angle. A ball counts as round.
do
	local v = viewport(100, 100)
	local crate = part("Crate", Vector3.zero, Vector3.new(4, 4, 4))
	Portrait.Show(v, crate)
	check(reach(v) > 0.83 and reach(v) < 0.85, `a crate reaches {reach(v)}`)
	local ball = part("Ball", Vector3.new(9, 9, 9), Vector3.new(6, 6, 6))
	ball.Shape = Enum.PartType.Ball
	Portrait.Show(v, ball, { Yaw = 50 })
	local camera = v.CurrentCamera :: Camera
	local far = (camera.CFrame.Position - ball.Position).Magnitude
	local edge = math.tan(math.asin(3 / far)) / math.tan(math.rad(camera.FieldOfView) / 2)
	check(math.abs(edge - 0.84) < 0.001, `a ball reaches {edge}`)
	v:Destroy()
end

-- The front: a nose on the -Z side is nearer to the camera than the back.
local v = viewport(100, 100)
local statue = Instance.new("Model")
statue.PrimaryPart = part("Block", Vector3.zero, Vector3.new(4, 4, 4), statue)
part("Nose", Vector3.new(0, 0, -2.5), Vector3.one, statue)
Portrait.Show(v, statue, { Yaw = 0, Pitch = 0 })
local camera = v.CurrentCamera :: Camera
check(camera.CFrame.Position.Z < -3 and math.abs(camera.CFrame.Position.X) < 0.01 and camera.CFrame.LookVector.Z > 0.99, "not from the front")

-- The same thing again builds nothing; the card changes its shape.
local world = v:FindFirstChildOfClass("WorldModel")
Portrait.Show(v, statue)
check(v:FindFirstChildOfClass("WorldModel") == world and v.CurrentCamera == camera, "built again")
v.Size = UDim2.fromOffset(40, 200)
task.wait(0.1)
check(reach(v) <= 0.93, `after a resize: {reach(v)}`)

-- A character with a long weapon.
local fighter = Instance.new("Model")
fighter.PrimaryPart = part("HumanoidRootPart", Vector3.zero, Vector3.new(2, 2, 1), fighter);
(fighter.PrimaryPart :: Part).Transparency = 1
part("UpperTorso", Vector3.zero, Vector3.new(2, 2, 1), fighter)
part("Head", Vector3.new(0, 1.6, 0), Vector3.new(1.2, 1.2, 1.2), fighter)
part("RightFoot", Vector3.new(0.5, -2.5, 0), Vector3.new(1, 0.4, 1), fighter)
local spear = Instance.new("Tool")
spear.Parent = fighter
part("Handle", Vector3.new(1.5, 0, 0), Vector3.new(0.2, 30, 0.2), spear)
local code = Instance.new("LocalScript")
code.Parent = fighter
local body = viewport(100, 100)
Portrait.Show(body, fighter, { Fit = "Body" })
local BODY = { "UpperTorso", "Head", "RightFoot" }
check(reach(body, BODY) > 0.6 and reach(body, BODY) <= 0.93, `Body: the character reaches {reach(body, BODY)}`)
check(reach(body, { "Handle" }) > 1, "Body: the spear should stick out")
check(body:FindFirstChildWhichIsA("LuaSourceContainer", true) == nil, "a script in the picture")
local bounds = viewport(100, 100)
Portrait.Show(bounds, fighter)
check(reach(bounds) <= 0.93 and reach(bounds, BODY) < 0.4, "Bounds: all of it")

-- Prepare paints the copy, not the original; another Key shows it anew.
local painted = viewport(100, 100)
local function red(copy: Instance)
	(copy :: Part).Color = Color3.new(1, 0, 0)
end
local plain = part("Plain", Vector3.zero, Vector3.one)
Portrait.Show(painted, plain, { Key = "plain" })
Portrait.Show(painted, plain, { Key = "red", Prepare = red })
local copy = painted:FindFirstChild("Plain", true) :: Part
check(copy.Color == Color3.new(1, 0, 0) and plain.Color ~= Color3.new(1, 0, 0), "Prepare")
local count = 0
for _, thing in painted:GetChildren() do
	count += if thing:IsA("WorldModel") or thing:IsA("Camera") then 1 else 0
end
check(count == 2, `{count} worlds and cameras after a change`)

-- Slow loads: the last one asked for wins, whichever comes first.
local slow = viewport(100, 100)
local answers: { [string]: boolean } = {}
local function load(name: string, seconds: number)
	task.spawn(function()
		answers[name] = Portrait.Show(slow, function(): Instance?
			task.wait(seconds)
			return part(name, Vector3.zero, Vector3.one)
		end, { Key = name })
	end)
end
load("first", 1)
load("second", 0.3)
task.wait(1.5)
check(slow:FindFirstChild("second", true) ~= nil and slow:FindFirstChild("first", true) == nil, "a late load replaced the picture")
check(answers.first == false and answers.second == true, "the answers")
load("third", 0.5)
check(not Portrait.Show(slow, function(): Instance?
	return nil
end, { Key = "third" }), "the picture before counts as the one that still loads")
Portrait.Clear(slow)
task.wait(1)
check(slow:FindFirstChildOfClass("WorldModel") == nil, "Clear did not stop a load")
check(not Portrait.Show(slow, function(): Instance?
	error("no such model")
end, { Key = "broken" }), "a failed load said yes")

print(if #failed == 0 then "[Portrait] ok" else "[Portrait] FAIL: " .. table.concat(failed, " | "))
