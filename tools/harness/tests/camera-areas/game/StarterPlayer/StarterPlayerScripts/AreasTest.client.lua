local Gaxia = require(game:GetService("ReplicatedStorage").__GaxPkgs)

local failed: { string } = {}
local function check(ok: boolean, what: string)
	if not ok then
		table.insert(failed, what)
	end
end

local CollectionService = game:GetService("CollectionService")
local RunService = game:GetService("RunService")
local Camera, CameraRigMath = Gaxia.Camera, Gaxia.CameraRigMath

local function near(a: number, b: number, by: number?): boolean
	return math.abs(a - b) <= (by or 1e-3)
end
local function area(x: number, attributes: { [string]: number }): Part
	local p = Instance.new("Part")
	p.Anchored, p.Size, p.Position = true, Vector3.new(20, 1, 20), Vector3.new(x, 0, 0)
	for name, value in attributes do
		p:SetAttribute(name, value)
	end
	return p
end
local function frame()
	RunService.RenderStepped:Wait()
	task.wait()
end

-- the maths: area a covers x -10..10, area b x 20..40
local a, b = area(0, { Yaw = 350, Zoom = 20 }), area(30, { Yaw = 10, Pitch = 60, Zoom = 40 })
local function viewAt(x: number)
	return CameraRigMath.AreaView({ a, b }, Vector3.new(x, 0, 0), 10)
end
local inA, middle, inB, nowhere = viewAt(0), viewAt(15), viewAt(30), viewAt(200)
check(inA.Yaw ~= nil and near(math.cos(math.rad(inA.Yaw)), math.cos(math.rad(350))) and inA.Zoom == 20, "inside a")
check(inA.Pitch == nil, "an attribute that is not there was made up")
check(inB.Yaw ~= nil and near(inB.Yaw, 10) and inB.Pitch == 60 and inB.Zoom == 40, "inside b")
check(middle.Yaw ~= nil and near(middle.Yaw, 0) and near(middle.Zoom or 0, 30) and middle.Pitch == 60, `half way: yaw {middle.Yaw}, zoom {middle.Zoom}`)
-- a U-turn: opposite yaws turn step by step too
local out, back = area(0, { Yaw = 0 }), area(30, { Yaw = 180 })
local before: number? = nil
for x = 10, 20, 0.5 do
	local yaw = CameraRigMath.AreaView({ out, back }, Vector3.new(x, 0, 0), 10).Yaw
	check(yaw ~= nil and (before == nil or math.abs(CameraRigMath.ShortTurn(yaw - before)) < 15), `a U-turn jumps from {before} to {yaw} at {x}`)
	before = yaw
end
-- three areas that overlap: the yaw does not jump where one of them stops counting, in any order
local left, right, side = area(0, { Yaw = 170 }), area(0, { Yaw = -170 }), area(30, { Yaw = 0 })
for _, order in { { left, right, side }, { side, left, right }, { right, side, left } } do
	local last = CameraRigMath.AreaView(order, Vector3.new(9, 0, 0), 10).Yaw :: number
	check(math.abs(CameraRigMath.ShortTurn(last - 180)) < 0.01, `170 and -170 give {last}`)
	for x = 9, 13, 0.25 do
		local yaw = CameraRigMath.AreaView(order, Vector3.new(x, 0, 0), 10).Yaw :: number
		check(math.abs(CameraRigMath.ShortTurn(yaw - last)) < 20, `three areas: a jump from {last} to {yaw} at {x}`)
		last = yaw
	end
end
check(nowhere.Yaw == nil and nowhere.Pitch == nil and nowhere.Zoom == nil, "far from every area")
local high = CameraRigMath.AreaView({ a }, Vector3.new(0, 500, 0), 10)
check(high.Zoom == 20, "the height counts")
check(CameraRigMath.AreaView({ a }, Vector3.new(12, 0, 0), 10).Zoom == 20, "just outside one area")
check(CameraRigMath.AreaView({ a }, Vector3.new(10, 0, 0), 0).Zoom == 20, "blend 0 on the edge")
check(CameraRigMath.AreaView({ a }, Vector3.new(11, 0, 0), 0).Zoom == nil, "blend 0 outside")

-- live, without smoothing
for _, part in { a, b } do
	CollectionService:AddTag(part, "CameraArea")
	part.Parent = workspace
end
local at = Vector3.zero
Camera.StartRig({
	Pitch = 30, Yaw = 90, Zoom = { Min = 5, Max = 35, Start = 10 }, UsePointer = false,
	Follow = function() return at end, Areas = {},
})
frame()
local camera = workspace.CurrentCamera
check(near(math.cos(math.rad(Camera.GetYaw() - 350)), 1), `yaw {Camera.GetYaw()} in area a`)
check(Camera.GetZoom() == 20 and near((camera.CFrame.Position - at).Magnitude, 20), "zoom of area a")
check(near(math.deg(math.asin(-camera.CFrame.LookVector.Y)), 30, 0.01), "the pitch of the config is gone")
at = Vector3.new(30, 0, 0)
frame()
check(near(Camera.GetYaw(), 10) and Camera.GetZoom() == 35, `area b: yaw {Camera.GetYaw()}, zoom {Camera.GetZoom()} (Max is 35)`)
-- a drag goes along the ground as the area shows it: yaw 10 and pitch 60, not the config's 90 and 30
local from = Camera.GetFocus()
Camera.Pan(Vector2.new(0, 10))
local moved = Camera.GetFocus() - from
local studs = CameraRigMath.PanStuds(Vector2.new(0, 10), 35, 40, camera.ViewportSize.Y, 60)
check(near(moved.Magnitude, studs.Y) and near(moved.Unit:Dot(CFrame.Angles(0, math.rad(10), 0).LookVector), 1), `a drag moved {moved}`)
at = Vector3.new(500, 0, 0)
frame()
check(near(Camera.GetYaw(), 10) and near(math.deg(math.asin(-camera.CFrame.LookVector.Y)), 60, 0.01), "outside every area it does not keep the last view")
Camera.StopRig()

-- smoothing also turns the camera over time; a jump longer than SnapDistance is shown at once
at = Vector3.zero
Camera.StartRig({
	Pitch = 30, Yaw = 0, Zoom = { Min = 5, Max = 50, Start = 10 }, UsePointer = false, Smoothing = 5, SnapDistance = 40,
	Follow = function() return at end, Areas = { Tag = "CameraArea", Blend = 5 },
})
check(near(math.cos(math.rad(Camera.GetYaw() - 350)), 1), "it does not start with the view of its area")
a:SetAttribute("Yaw", 30)
frame()
local yaw = CameraRigMath.ShortTurn(Camera.GetYaw())
check(yaw > -9.99 and yaw < 5, `the yaw went to {yaw} in one frame`)
at = Vector3.new(30, 0, 0)
for _ = 1, 240 do
	RunService.RenderStepped:Wait()
end
task.wait()
check(near(Camera.GetYaw(), 10, 0.1), `the yaw ends at {Camera.GetYaw()}`)
at = Vector3.new(-30, 0, 0)
frame()
check(near((camera.CFrame.Position + camera.CFrame.LookVector * Camera.GetZoom()).X, -30, 0.5), "a long jump was smoothed")
Camera.StopRig()

-- without Areas nothing changes: the yaw of the config, and smoothing over any distance
at = Vector3.zero
Camera.StartRig({ Pitch = 30, Yaw = 45, Zoom = { Min = 5, Max = 50, Start = 10 }, UsePointer = false, Smoothing = 5, Follow = function() return at end })
at = Vector3.new(500, 0, 0)
frame()
check(Camera.GetYaw() == 45 and camera.CFrame.Position.X < 300, "a rig without the new options behaves differently")
Camera.StopRig()

print(if #failed == 0 then "[AreasTest] ok" else "[AreasTest] FAIL: " .. table.concat(failed, " | "))
