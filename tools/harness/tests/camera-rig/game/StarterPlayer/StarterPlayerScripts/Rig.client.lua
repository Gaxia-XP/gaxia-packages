-- (camera-rig) Prints "[Rig] ok" when every check passed, or one "[Rig] FAIL: <case>" per failure.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Pkgs = ReplicatedStorage.__GaxPkgs
local CameraRigMath = require(Pkgs.Shared.CameraRigMath)
local Camera = require(Pkgs.Client.CameraController)

local failures: { string } = {}
local function check(ok: boolean, what: string): ()
	if not ok then
		table.insert(failures, what)
	end
end
local function near(a: number, b: number, eps: number?): boolean
	return math.abs(a - b) <= (eps or 1e-6)
end

-- ── Math ──

-- BaseDistance: the width seen at that distance is the view width.
for _, aspect in { 16 / 9, 4 / 3 } do
	local d = CameraRigMath.BaseDistance(60, 40, aspect)
	local seen = 2 * d * math.tan(math.rad(20)) * aspect
	check(near(seen, 60), `BaseDistance: width seen at aspect {aspect} is {seen}, not 60`)
end

-- PanStuds: X = -dx·2·distance·tan(fov/2)/viewportY.
do
	local s = CameraRigMath.PanStuds(Vector2.new(10, 0), 90, 40, 540, 50)
	local want = -10 * 2 * 90 * math.tan(math.rad(20)) / 540
	check(near(s.X, want), `PanStuds: X is {s.X}, want {want}`)
	check(near(s.Y, 0), "PanStuds: no vertical move gives Y 0")
	local f = CameraRigMath.PanStuds(Vector2.new(0, 10), 90, 40, 540, 50)
	local wantY = 10 * 2 * 90 * math.tan(math.rad(20)) / 540 / math.sin(math.rad(50))
	check(near(f.Y, wantY), `PanStuds: Y is {f.Y}, want {wantY}`)
end

-- PanStuds at pitch 0: finite, Y 0 (no divide by zero).
do
	local s = CameraRigMath.PanStuds(Vector2.new(10, 10), 90, 40, 540, 0)
	check(s.X == s.X and math.abs(s.X) < math.huge, "PanStuds pitch 0: X finite")
	check(s.Y == 0, `PanStuds pitch 0: Y is {s.Y}, want 0`)
end

-- Clamp keeps Y; equal Min/Max Z pins Z.
do
	local b = { Min = Vector3.new(-10, 0, 5), Max = Vector3.new(10, 0, 5) }
	local c = CameraRigMath.Clamp(Vector3.new(50, 7, -30), b)
	check(c == Vector3.new(10, 7, 5), `Clamp: got {c}, want (10, 7, 5)`)
	local inside = CameraRigMath.Clamp(Vector3.new(3, -2, 5), b)
	check(inside == Vector3.new(3, -2, 5), "Clamp: inside stays")
end

-- CameraCFrame looks at the focus from the distance.
do
	local focus = Vector3.new(5, 2, -3)
	for _, py in { { 50, 0 }, { 50, 135 }, { 90, 30 }, { 0, -45 } } do
		local cf = CameraRigMath.CameraCFrame(focus, py[1], py[2], 90)
		local toFocus = focus - cf.Position
		check(near(toFocus.Magnitude, 90, 1e-4), `CameraCFrame {py[1]}/{py[2]}: distance {toFocus.Magnitude}`)
		check(near(toFocus.Unit:Dot(cf.LookVector), 1, 1e-6), `CameraCFrame {py[1]}/{py[2]}: LookVector does not point at the focus`)
	end
	local cf = CameraRigMath.CameraCFrame(focus, 50, 0, 90)
	check(cf.Position.Y > focus.Y, "CameraCFrame: pitch 50 is above the focus")
end

-- ── Live ──

local cam = Workspace.CurrentCamera
local savedType = cam.CameraType
local savedFov = cam.FieldOfView

local changes: { number } = {}
Camera.RigChanged:Connect(function(_focus: Vector3, distance: number): ()
	table.insert(changes, distance)
end)

Camera.StartRig({ Pitch = 50, Yaw = 0, Focus = Vector3.zero, Zoom = { Min = 40, Max = 140, Start = 90 },
	Bounds = { Min = Vector3.new(-10, 0, -10), Max = Vector3.new(10, 0, 10) } })
RunService.RenderStepped:Wait()
task.wait()
check(Camera.IsRigRunning(), "live: IsRigRunning after StartRig")
check(cam.CameraType == Enum.CameraType.Scriptable, `live: CameraType is {cam.CameraType}`)
check(near((cam.CFrame.Position - Vector3.zero).Magnitude, 90, 1e-3), `live: camera is {cam.CFrame.Position.Magnitude} studs from the focus`)
check(near(cam.FieldOfView, 40), `live: FieldOfView is {cam.FieldOfView}, want 40`)
check(#changes > 0 and near(changes[#changes], 90, 1e-3), "live: RigChanged gave distance 90")
check(Camera.GetZoom() == 90, "live: GetZoom is 90")

-- Pan clamps to Bounds (a finger far to the left moves the focus to +X).
Camera.Pan(Vector2.new(-100000, 0))
local f = Camera.GetFocus()
check(near(f.X, 10) and near(f.Y, 0), `live: Pan clamped to Bounds, focus {f}`)
Camera.SetFocus(Vector3.new(0, 0, -50))
check(near(Camera.GetFocus().Z, -10), "live: SetFocus clamps to Bounds")

-- SetZoom clamps.
Camera.SetZoom(200)
check(Camera.GetZoom() == 140, `live: SetZoom(200) gives {Camera.GetZoom()}`)
Camera.SetZoom(1)
check(Camera.GetZoom() == 40, `live: SetZoom(1) gives {Camera.GetZoom()}`)

-- Shake while the rig runs raises no error.
Camera.Shake(2, 0.2)
for _ = 1, 20 do
	RunService.RenderStepped:Wait()
end
task.wait()

Camera.StopRig()
check(not Camera.IsRigRunning(), "live: IsRigRunning false after StopRig")
check(cam.CameraType == savedType, `live: StopRig restored CameraType ({cam.CameraType})`)
check(near(cam.FieldOfView, savedFov), `live: StopRig restored FOV ({cam.FieldOfView})`)

-- ViewWidth: zoom is a factor of the base distance for the viewport's aspect.
do
	Camera.StartRig({ Pitch = 60, Yaw = 45, Focus = Vector3.new(4, 0, 4), ViewWidth = 60, Zoom = { Min = 0.5, Max = 2, Start = 1 } })
	RunService.RenderStepped:Wait()
	task.wait()
	local vp = cam.ViewportSize
	local base = CameraRigMath.BaseDistance(60, 40, vp.X / vp.Y)
	check(Camera.GetZoom() == 1, "ViewWidth: GetZoom is the factor 1")
	check(near((cam.CFrame.Position - Vector3.new(4, 0, 4)).Magnitude, base, 1e-3), "ViewWidth: distance is the base distance")
	Camera.SetZoom(3)
	check(Camera.GetZoom() == 2, "ViewWidth: SetZoom clamps the factor to 2")
	Camera.StopRig()
end

-- UsePointer: a drag with no owner pans, an owned drag does not, Zoom multiplies the zoom; StopRig disconnects.
local pointerModule = Pkgs.Client:FindFirstChild("Pointer")
if pointerModule then
	local Pointer = require(pointerModule) :: any
	Camera.StartRig({ Pitch = 50, Yaw = 0, Focus = Vector3.zero, Zoom = { Min = 40, Max = 140, Start = 50 },
		Bounds = { Min = Vector3.new(-10, 0, -10), Max = Vector3.new(10, 0, 10) } })
	Pointer.Drag:Fire(Vector2.zero, Vector2.new(-100000, 0), "ghost")
	check(Camera.GetFocus() == Vector3.zero, "pointer: an owned drag does not pan")
	Pointer.Drag:Fire(Vector2.zero, Vector2.new(-100000, 0), nil)
	check(near(Camera.GetFocus().X, 10), "pointer: a drag with no owner pans (clamped)")
	Pointer.Zoom:Fire(2, Vector2.zero)
	check(Camera.GetZoom() == 100, `pointer: Zoom(2) gives {Camera.GetZoom()}, want 100`)
	Pointer.Zoom:Fire(2, Vector2.zero)
	check(Camera.GetZoom() == 140, "pointer: Zoom clamps to Max")
	Camera.StopRig()
	Camera.StartRig({ Pitch = 50, Yaw = 0, Focus = Vector3.zero, Zoom = { Min = 40, Max = 140, Start = 50 }, UsePointer = false })
	Pointer.Drag:Fire(Vector2.zero, Vector2.new(-100, 0), nil)
	check(Camera.GetFocus() == Vector3.zero, "pointer: UsePointer = false does not pan")
	Camera.StopRig()
	Pointer.Zoom:Fire(0.5, Vector2.zero)
	check(Camera.GetZoom() == 50, "pointer: StopRig disconnected Zoom")
end

-- A SetFOV tween started during the rig does not overwrite the FOV StopRig restored.
do
	local fovBefore = cam.FieldOfView
	Camera.StartRig({ Pitch = 50, Yaw = 0, Focus = Vector3.zero, Zoom = { Min = 40, Max = 140, Start = 90 } })
	Camera.SetFOV(fovBefore + 30, 0.3)
	task.wait(0.05)
	Camera.StopRig()
	task.wait(0.5)
	check(near(cam.FieldOfView, fovBefore), `fov tween: FOV is {cam.FieldOfView} after StopRig, want {fovBefore}`)
end

-- Zoom.Min > Zoom.Max errors before the camera is touched.
do
	local typeBefore, fovBefore = cam.CameraType, cam.FieldOfView
	local ok, err = pcall(Camera.StartRig, { Pitch = 50, Yaw = 0, Zoom = { Min = 140, Max = 40, Start = 90 } })
	check(not ok and string.find(tostring(err), "Zoom.Min", 1, true) ~= nil, `bad zoom: StartRig gave {ok}, {err}`)
	check(not Camera.IsRigRunning(), "bad zoom: rig is running")
	check(cam.CameraType == typeBefore and cam.FieldOfView == fovBefore, "bad zoom: StartRig changed the camera")
end

if #failures == 0 then
	print("[Rig] ok")
else
	for _, f in failures do
		print("[Rig] FAIL: " .. f)
	end
end
