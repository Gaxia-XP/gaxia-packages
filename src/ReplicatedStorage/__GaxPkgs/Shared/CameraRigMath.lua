--!strict
-- ─────────────────────────────────────────────────────────────
-- Module:   CameraRigMath
-- Location: ReplicatedStorage/__GaxPkgs/Shared/CameraRigMath
-- Purpose:  Pure maths of the fixed-angle camera rig (Gaxia.Camera.StartRig):
--           the distance that frames a world width, pixels to studs for a pan,
--           the pan bounds, the areas that turn the view and the camera CFrame. No services, so the headless
--           harness can test it.
-- ─────────────────────────────────────────────────────────────

-- ── Types ──

export type Bounds = { Min: Vector3, Max: Vector3 }

-- What the areas around a point ask for; nil where none of them says anything.
export type View = { Pitch: number?, Yaw: number?, Zoom: number? }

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

-- An angle in degrees between -180 and 180: the short way round.
function CameraRigMath.ShortTurn(degrees: number): number
	return (degrees + 180) % 360 - 180
end

type WeightedYaw = { yaw: number, weight: number }

-- The average of angles the short way round. The heaviest counts first, so an angle whose weight goes to
-- 0 changes nothing when it drops out.
local function averageYaw(yaws: { WeightedYaw }): number?
	table.sort(yaws, function(a: WeightedYaw, b: WeightedYaw): boolean
		if a.weight ~= b.weight then
			return a.weight > b.weight
		end
		return a.yaw < b.yaw
	end)
	local yaw, total = 0, 0
	for _, entry in yaws do
		local turn = CameraRigMath.ShortTurn(entry.yaw - yaw)
		if total > 0 and math.abs(turn) > 179.999 then
			turn = if yaw % 360 < 180 then 180 else -180 -- opposite: the same side from either of the two
		end
		total += entry.weight
		yaw += turn * entry.weight / total
	end
	return if total > 0 then CameraRigMath.ShortTurn(yaw) else nil
end

-- What the areas ask for at `at`. An area is a part with number attributes Pitch, Yaw (degrees) and Zoom,
-- each optional. It counts fully above and below its box (the height does not matter) and less and less up
-- to `blend` studs beside it, so between two areas the view changes smoothly. Yaws are averaged the
-- short way round: 350 and 10 give 0. Yaw is between -180 and 180. Where three or more
-- areas overlap whose yaws go all the way round, no average is smooth everywhere: keep those apart.
function CameraRigMath.AreaView(areas: { BasePart }, at: Vector3, blend: number): View
	local pitch, pitchTotal, zoom, zoomTotal = 0, 0, 0, 0
	local yaws: { WeightedYaw } = {}
	for _, area in areas do
		local p = area.CFrame:PointToObjectSpace(at)
		local dx = math.max(0, math.abs(p.X) - area.Size.X / 2)
		local dz = math.max(0, math.abs(p.Z) - area.Size.Z / 2)
		local distance = math.sqrt(dx * dx + dz * dz)
		local weight = if distance == 0 then 1 elseif distance < blend then 1 - distance / blend else 0
		if weight == 0 then
			continue
		end
		local p1, y1, z1 = area:GetAttribute("Pitch"), area:GetAttribute("Yaw"), area:GetAttribute("Zoom")
		if type(p1) == "number" then
			pitch += p1 * weight
			pitchTotal += weight
		end
		if type(y1) == "number" then
			table.insert(yaws, { yaw = y1, weight = weight })
		end
		if type(z1) == "number" then
			zoom += z1 * weight
			zoomTotal += weight
		end
	end
	return {
		Pitch = if pitchTotal > 0 then pitch / pitchTotal else nil,
		Yaw = averageYaw(yaws),
		Zoom = if zoomTotal > 0 then zoom / zoomTotal else nil,
	}
end

return CameraRigMath
