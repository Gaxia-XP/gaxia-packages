--!strict
-- ─────────────────────────────────────────────────────────────
-- Module:   CameraRigMath
-- Location: ReplicatedStorage/__GaxPkgs/Shared/CameraRigMath
-- Purpose:  Pure maths of the fixed-angle camera rig (Gaxia.Camera.StartRig):
--           the distance that frames a world width, pixels to studs for a pan,
--           the pan bounds and the camera CFrame. No services, so the headless
--           harness can test it.
-- ─────────────────────────────────────────────────────────────

-- ── Types ──

export type Bounds = { Min: Vector3, Max: Vector3 }

-- ── Constants ──
local MIN_PAN_PITCH : number = 1 -- degrees; below this a vertical drag does not pan forward (no divide by ~0)

local CameraRigMath = {}

-- The camera distance at which viewWidth studs fit across the screen, for a vertical
-- field of view fovDeg (degrees) and a screen aspect (width / height).
function CameraRigMath.BaseDistance(viewWidth: number, fovDeg: number, aspect: number): number
	return (viewWidth / 2) / (math.tan(math.rad(fovDeg) / 2) * aspect)
end

-- Turns a screen drag (pixels) into a ground move in studs, so the ground follows the finger.
-- X is along the camera's right, Y is forward along the ground. Forward is 0 when pitchDeg < 1.
function CameraRigMath.PanStuds(screenDelta: Vector2, distance: number, fovDeg: number, viewportY: number, pitchDeg: number): Vector2
	local k = 2 * distance * math.tan(math.rad(fovDeg) / 2) / viewportY
	local x = -screenDelta.X * k
	local y = 0
	if pitchDeg >= MIN_PAN_PITCH then
		y = screenDelta.Y * k / math.sin(math.rad(pitchDeg))
	end
	return Vector2.new(x, y)
end

-- Clamps the focus's X and Z into bounds and keeps its Y. Equal Min and Max on one axis pins it.
function CameraRigMath.Clamp(focus: Vector3, bounds: Bounds): Vector3
	return Vector3.new(
		math.clamp(focus.X, bounds.Min.X, bounds.Max.X),
		focus.Y,
		math.clamp(focus.Z, bounds.Min.Z, bounds.Max.Z)
	)
end

-- The camera CFrame distance studs from focus, looking at it: pitchDeg degrees down from
-- horizontal (0 = side view, 90 = straight down), turned yawDeg degrees about the Y axis.
function CameraRigMath.CameraCFrame(focus: Vector3, pitchDeg: number, yawDeg: number, distance: number): CFrame
	local rotation = CFrame.Angles(0, math.rad(yawDeg), 0) * CFrame.Angles(-math.rad(pitchDeg), 0, 0)
	return CFrame.new(focus - rotation.LookVector * distance) * rotation
end

return CameraRigMath
