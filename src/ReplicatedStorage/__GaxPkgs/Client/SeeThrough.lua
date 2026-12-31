--!strict
-- ─────────────────────────────────────────────────────────────
-- Module:   SeeThrough
-- Location: ReplicatedStorage/__GaxPkgs/Client/SeeThrough
-- Purpose:  Walls and roofs that stand between the camera and the player turn glassy, and solid again
--           when they no longer do. Only parts with the tag take part: tag each part, a tagged Model is
--           left out. For cameras that a script moves
--           (Gaxia.Camera.StartRig); with Roblox's own camera, StarterPlayer.DevCameraOcclusionMode =
--           Invisicam does the same without this. It changes LocalTransparencyModifier only, so the
--           parts' own Transparency stays, and other players see nothing of it.
-- ─────────────────────────────────────────────────────────────

local CollectionService = game:GetService("CollectionService")
local Players           = game:GetService("Players")
local RunService        = game:GetService("RunService")
local Workspace         = game:GetService("Workspace")

-- ── Types ──

export type Options = {
	-- What must stay visible, asked every frame (default: the player's HumanoidRootPart). For a long body
	-- return more than one: a part fades when it hides any of them.
	Points: (() -> { Vector3 })?,
	Tag: string?, -- CollectionService tag of the parts that may fade (default "SeeThrough")
	Transparency: number?, -- how glassy (default 0.85)
	Speed: number?, -- the rate of 1 - exp(-rate·dt) (default 14)
}

export type SeeThroughType = {
	Start: (options: Options?) -> () -> (),
	IsBetween: (part: BasePart, from: Vector3, to: Vector3) -> boolean,
}

if not RunService:IsClient() then
	return ({} :: any) :: SeeThroughType
end

-- ── Constants ──
local BIND_NAME : string = "GaxiaSeeThrough"
local PRIORITY  : number = Enum.RenderPriority.Camera.Value + 2 -- after the camera and Gaxia's rig
local AXES      : { Vector3 } = { Vector3.xAxis, Vector3.yAxis, Vector3.zAxis }
local SETTLED   : number = 0.001 -- so near its goal that it is set to it

-- ── State ──
local stopCurrent : (() -> ())? = nil

local SeeThrough = {}

-- Whether the straight line between two points goes through the part's box.
function SeeThrough.IsBetween(part: BasePart, from: Vector3, to: Vector3): boolean
	local a = part.CFrame:PointToObjectSpace(from)
	local way = part.CFrame:PointToObjectSpace(to) - a
	local half = part.Size / 2
	local enter, leave = 0, 1 -- the share of the line that is inside every pair of faces so far
	for _, axis in AXES do
		local start, along, reach = a:Dot(axis), way:Dot(axis), half:Dot(axis)
		if math.abs(along) < 1e-6 then
			if math.abs(start) > reach then
				return false
			end
			continue
		end
		local one, other = (-reach - start) / along, (reach - start) / along
		enter = math.max(enter, math.min(one, other))
		leave = math.min(leave, math.max(one, other))
	end
	return enter <= leave
end

-- The height of the part's highest corner.
local function topOf(part: BasePart): number
	local cf, half = part.CFrame, part.Size / 2
	return cf.Position.Y + math.abs(cf.RightVector.Y) * half.X + math.abs(cf.UpVector.Y) * half.Y + math.abs(cf.LookVector.Y) * half.Z
end

local function hides(part: BasePart, camera: Vector3, points: { Vector3 }): boolean
	if part:GetAttribute("SeeThrough") == "Under" then
		local top = topOf(part)
		for _, point in points do
			if point.Y >= top then
				return false
			end
		end
	end
	for _, point in points do
		if SeeThrough.IsBetween(part, camera, point) then
			return true
		end
	end
	return false
end

-- A picture on a part (Decal, Texture) has a transparency of its own.
local function show(part: BasePart, transparency: number): ()
	part.LocalTransparencyModifier = transparency
	for _, child in part:GetChildren() do
		if child:IsA("Decal") then
			child.LocalTransparencyModifier = transparency
		end
	end
end

local function ownRoot(): { Vector3 }
	local character = Players.LocalPlayer.Character
	local root = if character then character:FindFirstChild("HumanoidRootPart") else nil
	return if root and root:IsA("BasePart") then { root.Position } else {}
end

-- Starts fading the tagged parts, also ones tagged later, and returns stop(), which makes them solid
-- again. Tag a floor or a roof that a player can stand on too, and give it the attribute SeeThrough =
-- "Under": it fades only while every point is below its top. Starting again replaces the options.
function SeeThrough.Start(options: Options?): () -> ()
	if stopCurrent then
		stopCurrent()
	end
	local opts: Options = options or {}
	local tag, glass, speed = opts.Tag or "SeeThrough", opts.Transparency or 0.85, opts.Speed or 14
	local pointsOf: () -> { Vector3 } = opts.Points or ownRoot
	local shown: { [BasePart]: number } = {}

	local function add(instance: Instance): ()
		if instance:IsA("BasePart") and shown[instance] == nil then
			shown[instance] = 0
		end
	end
	local function remove(instance: Instance): ()
		local part = instance :: BasePart
		if shown[part] ~= nil then
			shown[part] = nil
			show(part, 0)
		end
	end
	local connections = {
		CollectionService:GetInstanceAddedSignal(tag):Connect(add),
		CollectionService:GetInstanceRemovedSignal(tag):Connect(remove),
	}
	for _, instance in CollectionService:GetTagged(tag) do
		add(instance)
	end

	RunService:BindToRenderStep(BIND_NAME, PRIORITY, function(dt: number)
		local camera = (Workspace.CurrentCamera :: Camera).CFrame.Position
		local points = pointsOf()
		local share = 1 - math.exp(-speed * dt)
		for part, before in shown do
			local goal = if hides(part, camera, points) then glass else 0
			if before == goal then
				continue
			end
			local now = before + (goal - before) * share
			if math.abs(goal - now) < SETTLED then
				now = goal
			end
			shown[part] = now
			show(part, now)
		end
	end)

	local function stop(): ()
		if stopCurrent ~= stop then
			return -- already stopped, or replaced by a later Start
		end
		stopCurrent = nil
		RunService:UnbindFromRenderStep(BIND_NAME)
		for _, connection in connections do
			connection:Disconnect()
		end
		for part in shown do
			show(part, 0)
		end
		table.clear(shown)
	end
	stopCurrent = stop
	return stop
end

return SeeThrough :: SeeThroughType
