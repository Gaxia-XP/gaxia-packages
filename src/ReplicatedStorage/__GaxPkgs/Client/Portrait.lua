--!strict
-- ─────────────────────────────────────────────────────────────
-- Module:   Portrait
-- Location: ReplicatedStorage/__GaxPkgs/Client/Portrait
-- Purpose:  A 3D picture of a model in a ViewportFrame, for shop cards, inventories and
--           unit buttons: always in the middle, always filling the frame, whatever the
--           size of the model or the shape of the card. Showing the same thing again costs
--           nothing, and a slow load never replaces what was asked for after it.
--
-- Access  : Gaxia.Portrait  (client)
--   Gaxia.Portrait.Show(card.Viewport, ReplicatedStorage.Items.Lantern)
--   Gaxia.Portrait.Show(card.Viewport, unitModel, { Fit = "Body", Yaw = 25 })
-- ─────────────────────────────────────────────────────────────
local RunService = game:GetService("RunService")

-- ── Types ──

export type Fit = "Bounds" | "Body"

export type Options = {
	-- "Bounds" (default) frames the whole model. "Body" frames only the character: a long weapon or big wings
	-- stick out of the picture instead of making the character small.
	Fit: Fit?,
	Yaw: number?, -- degrees the camera goes round the model; 0 = from the front, positive = towards its right side (default 30)
	Pitch: number?, -- degrees the camera looks down (default 15)
	FieldOfView: number?, -- default 30; small = flat, like an icon
	Margin: number?, -- share of the frame left free around the model (default 0.08)
	-- What the picture shows, as text. The same Key as before changes nothing. Needed with a function,
	-- or when Prepare paints the same model differently. Default: the model itself
	Key: string?,
	Prepare: ((copy: Instance) -> ())?, -- changes the copy before it is shown: colours, a hidden part
}

export type PortraitType = {
	Show : (viewport: ViewportFrame, source: (Model | BasePart) | (() -> Instance?), options: Options?) -> boolean,
	Clear : (viewport: ViewportFrame) -> (),
}

-- Client-only: pictures are drawn on the player's own screen.
if not RunService:IsClient() then
	return ({} :: any) :: PortraitType
end

-- ── Constants ──
local BODY_PARTS : { [string]: boolean } = {}
for _, name in {
	"Head", "Torso", "Left Arm", "Right Arm", "Left Leg", "Right Leg", -- R6
	"UpperTorso", "LowerTorso", "LeftUpperArm", "LeftLowerArm", "LeftHand", "RightUpperArm", "RightLowerArm", "RightHand",
	"LeftUpperLeg", "LeftLowerLeg", "LeftFoot", "RightUpperLeg", "RightLowerLeg", "RightFoot",
} do
	BODY_PARTS[name] = true
end

-- ── State (per ViewportFrame; forgotten with it) ──
type Shown = { key: any, ready: boolean, world: WorldModel?, refit: RBXScriptConnection? } -- not ready: `world` is still the picture before
type Point = { at: Vector3, radius: number }
local shown : { [ViewportFrame]: Shown } = setmetatable({}, { __mode = "k" }) :: any

local Portrait = {}

-- ── Helpers ──

-- The middle of the box around some parts, along the axes of `frame`.
local function middleOf(parts: { BasePart }, frame: CFrame): CFrame
	local low, high = Vector3.one * math.huge, Vector3.one * -math.huge
	for _, part in parts do
		local place = frame:ToObjectSpace(part.CFrame)
		local half = part.Size / 2
		local r, u, l = place.RightVector * half.X, place.UpVector * half.Y, place.LookVector * half.Z
		local reach = Vector3.new(math.abs(r.X) + math.abs(u.X) + math.abs(l.X), math.abs(r.Y) + math.abs(u.Y) + math.abs(l.Y), math.abs(r.Z) + math.abs(u.Z) + math.abs(l.Z))
		low = low:Min(place.Position - reach)
		high = high:Max(place.Position + reach)
	end
	return frame * CFrame.new((low + high) / 2)
end

-- What the camera frames: the parts that count, and their middle, turned like the model.
local function framed(thing: Instance, fit: Fit): ({ BasePart }, CFrame)
	local parts : { BasePart } = {}
	local body : { BasePart } = {}
	local function add(part: BasePart): ()
		if part.Transparency < 1 then
			table.insert(parts, part)
			if part.Parent == thing and BODY_PARTS[part.Name] then
				table.insert(body, part)
			end
		end
	end
	if thing:IsA("BasePart") then
		add(thing)
	end
	for _, child in thing:GetDescendants() do
		if child:IsA("BasePart") then
			add(child)
		end
	end
	local frame = if thing:IsA("PVInstance") then thing:GetPivot() else CFrame.identity
	local counted = if fit == "Body" and #body > 0 then body else parts
	return counted, if #counted > 0 then middleOf(counted, frame) else frame
end

-- The points that must be in the picture, as the camera sees them from the middle: the corners of
-- every part, and the middle of every ball with its radius.
local function pointsOf(parts: { BasePart }, eye: CFrame): { Point }
	local points : { Point } = {}
	for _, part in parts do
		local place = eye:ToObjectSpace(part.CFrame)
		if part:IsA("Part") and part.Shape == Enum.PartType.Ball then
			table.insert(points, { at = place.Position, radius = math.min(part.Size.X, part.Size.Y, part.Size.Z) / 2 })
			continue
		end
		local half = part.Size / 2
		for i = 0, 7 do
			local corner = Vector3.new(if i % 2 == 0 then half.X else -half.X, if i // 2 % 2 == 0 then half.Y else -half.Y, if i < 4 then half.Z else -half.Z)
			table.insert(points, { at = (place * CFrame.new(corner)).Position, radius = 0 })
		end
	end
	return points
end

-- How far back from the middle the camera must stand to have all points in the picture.
local function distanceFor(points: { Point }, fieldOfView: number, aspect: number): number
	local tanUp = math.tan(math.rad(fieldOfView) / 2)
	local tanSide = tanUp * math.max(aspect, 0.01)
	local roundUp, roundSide = math.sqrt(1 + tanUp * tanUp), math.sqrt(1 + tanSide * tanSide) -- a ball touches the edge with its side
	local distance = 0
	for _, point in points do
		-- the camera looks along -Z: a point with a positive Z is nearer to it
		distance = math.max(distance,
			point.at.Z + (math.abs(point.at.X) + point.radius * roundSide) / tanSide,
			point.at.Z + (math.abs(point.at.Y) + point.radius * roundUp) / tanUp)
	end
	return distance
end

-- ── Public API ──

-- Empties the picture.
function Portrait.Clear(viewport: ViewportFrame): ()
	local entry = shown[viewport]
	shown[viewport] = nil
	if entry then
		if entry.refit then
			entry.refit:Disconnect()
		end
		if entry.world then
			entry.world:Destroy()
		end
	end
	local camera = viewport:FindFirstChild("GaxiaPortraitCamera")
	if camera then
		camera:Destroy()
	end
end

-- Shows a copy of a model or part in the ViewportFrame. `source` may be a function that returns the
-- model and may wait (a load); then give a Key too, and this waits (yields) with it. Returns true when
-- the picture shows it, and false when there was nothing to show or something else was asked for
-- meanwhile. The copy has no scripts or sounds.
function Portrait.Show(viewport: ViewportFrame, source: (Model | BasePart) | (() -> Instance?), options: Options?): boolean
	local o : Options = options or {}
	assert(type(source) ~= "function" or o.Key ~= nil, "[Portrait] Show with a function needs options.Key")
	local key : any = o.Key or source
	local before = shown[viewport]
	if before and before.key == key then
		return before.ready -- false while the first call still loads it
	end
	local entry : Shown = { key = key, ready = false, world = nil, refit = nil }
	if before then
		-- the old picture stays until the new one is ready
		entry.world, entry.refit = before.world, before.refit
	end
	shown[viewport] = entry

	local original : Instance? = nil
	if type(source) == "function" then
		local ok, result = pcall(source :: () -> Instance?)
		if ok then
			original = result
		else
			task.spawn(error, `[Portrait] loading "{key}": {result}`, 0)
		end
		if shown[viewport] ~= entry then
			return false -- a later Show or Clear won
		end
	else
		original = source :: Instance
	end
	Portrait.Clear(viewport)
	if original == nil then
		return false
	end
	entry.world, entry.refit = nil, nil
	shown[viewport] = entry

	local archivable = original.Archivable
	original.Archivable = true -- a player's character is not, and Clone would return nil
	local copy = original:Clone()
	original.Archivable = archivable
	for _, child in copy:GetDescendants() do
		if child:IsA("LuaSourceContainer") or child:IsA("Sound") then
			child:Destroy()
		elseif child:IsA("BasePart") then
			child.Anchored = true
		end
	end
	if copy:IsA("BasePart") then
		copy.Anchored = true
	end
	if o.Prepare then
		o.Prepare(copy)
	end

	local world = Instance.new("WorldModel") -- a character's clothes show only inside one
	world.Name = "GaxiaPortrait"
	copy.Parent = world
	world.Parent = viewport
	local camera = Instance.new("Camera")
	camera.Name = "GaxiaPortraitCamera"
	camera.FieldOfView = o.FieldOfView or 30
	camera.Parent = viewport
	viewport.CurrentCamera = camera

	local parts, center = framed(copy, o.Fit or "Bounds")
	-- From the front: the model looks along its -Z, so the camera stands there and looks back.
	local view = CFrame.Angles(0, math.pi - math.rad(o.Yaw or 30), 0) * CFrame.Angles(-math.rad(o.Pitch or 15), 0, 0)
	local points = pointsOf(parts, center * view)
	local room = 1 - math.clamp(o.Margin or 0.08, 0, 0.45) * 2
	local function refit(): ()
		local frame = viewport.AbsoluteSize
		local aspect = if frame.X > 0 and frame.Y > 0 then frame.X / frame.Y else 1
		-- `room` narrows the picture: what fills the narrower one leaves the margin free.
		local narrow = math.deg(2 * math.atan(math.tan(math.rad(camera.FieldOfView) / 2) * room))
		camera.CFrame = center * view * CFrame.new(0, 0, distanceFor(points, narrow, aspect))
		camera.Focus = center
	end
	refit()
	entry.world, entry.ready = world, true
	-- A card gets its size a moment after it is made, and again when the screen turns.
	entry.refit = viewport:GetPropertyChangedSignal("AbsoluteSize"):Connect(refit)
	return true
end

return Portrait :: PortraitType
