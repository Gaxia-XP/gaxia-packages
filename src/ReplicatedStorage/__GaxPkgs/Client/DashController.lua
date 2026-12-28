--!strict
-- ─────────────────────────────────────────────────────────────
-- Module:   DashController
-- Location: ReplicatedStorage/__GaxPkgs/Client/DashController
-- Purpose:  A quick dash for this player's own character. It looks ahead every
--           physics step: before a wall it slows down and slides along it, so
--           the character does not hit the wall and bounce back.
--           It only moves the character. Cooldown, stamina, sound and dust are
--           the game's. The server's anti-cheat sees a fast character: see
--           playbooks/game/dash-and-cartoon-effects.md.
-- ─────────────────────────────────────────────────────────────

-- ── Services ──
local Players    = game:GetService("Players")
local RunService = game:GetService("RunService")
local Workspace  = game:GetService("Workspace")

-- ── Dependencies ──
local DashMath = require(script.Parent.Parent.Shared.DashMath)

-- ── Types ──

export type DashOptions = {
	Speed : number?, -- studs per second (default 50)
	Time  : number?, -- seconds (default 0.25)
}

export type DashControllerType = {
	Start     : (direction: Vector3?, options: DashOptions?) -> boolean,
	Stop      : () -> (),
	IsDashing : () -> boolean,
}

-- Client-only: a player's client moves its own character.
if not RunService:IsClient() then
	return ({} :: any) :: DashControllerType
end

-- ── Constants ──
local DEFAULT_SPEED : number = 50
local DEFAULT_TIME  : number = 0.25
local FORCE         : number = 2400 -- per unit of mass: reaches dash speed within a frame or two
local SKIN          : number = 0.2  -- studs kept free between the body and a wall
local MAX_RAMP      : number = 60   -- degrees; steeper ground stops a dash like a wall (or the humanoid's own MaxSlopeAngle)
local CORE          : number = 0.4  -- radius of the thin check, for a body that already touches a wall

-- ── State ──
local endCurrent : (() -> ())? = nil -- cleans up the dash that is running

local DashController = {}

-- ── Helpers ──

local function level(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

-- Returns the wall check of one dash: the first wall ahead of `root` for a velocity.
local function wallFinder(character: Model, root: BasePart, humanoid: Humanoid): (velocity: Vector3) -> DashMath.Wall?
	local params = RaycastParams.new()
	params.FilterDescendantsInstances = { character }
	params.RespectCanCollide = true
	params.CollisionGroup = root.CollisionGroup
	params.IgnoreWater = true
	local radius = math.max(root.Size.X, root.Size.Z) / 2
	local corner = math.sqrt(root.Size.X ^ 2 + root.Size.Z ^ 2) / 2 -- turned 45 degrees, a square body reaches this far
	local maxRamp = math.min(humanoid.MaxSlopeAngle, MAX_RAMP)

	local function look(velocity: Vector3, castRadius: number): DashMath.Wall?
		local direction = velocity.Unit
		local reach = DashMath.LookAhead(velocity.Magnitude) + SKIN + (corner - castRadius) * 3
		local hit = Workspace:Spherecast(root.Position, castRadius, direction * reach, params)
		local normal = hit and DashMath.WallNormal(hit.Normal, maxRamp)
		if not hit or not normal then
			return nil
		end
		-- How far the body reaches towards this wall, the way it is turned now.
		local cframe = root.CFrame
		local body = (math.abs(normal:Dot(cframe.RightVector)) * root.Size.X + math.abs(normal:Dot(cframe.LookVector)) * root.Size.Z) / 2
		return { Normal = normal, Gap = hit.Distance * -direction:Dot(normal) - (math.max(body, radius) - castRadius) - SKIN }
	end

	return function(velocity: Vector3): DashMath.Wall?
		-- A sphere cast misses what the sphere already overlaps, such as the wall the player leans
		-- on: the thin one still sees it.
		return look(velocity, radius) or look(velocity, math.min(CORE, radius))
	end
end

-- ── Start ──
-- Dashes this player's character. direction: a world direction (its height is ignored); without it,
-- where the player is steering, or straight ahead when standing still. Falling and jumping go on.
-- Returns false when there is nobody to dash: no character, dead, sitting or anchored.
-- A dash that is still running is replaced.
function DashController.Start(direction: Vector3?, options: DashOptions?): boolean
	local character = Players.LocalPlayer.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local root = humanoid and humanoid.RootPart
	if not character or not humanoid or not root then
		return false
	end
	if humanoid.Health <= 0 or humanoid.SeatPart or root.Anchored then
		return false
	end
	local heading = level(direction or humanoid.MoveDirection)
	if heading.Magnitude < 0.05 then
		heading = level(root.CFrame.LookVector)
	end
	if heading.Magnitude < 0.05 then
		return false
	end

	DashController.Stop()
	local speed = if options and options.Speed then options.Speed else DEFAULT_SPEED
	local left = if options and options.Time then options.Time else DEFAULT_TIME
	local velocity = heading.Unit * speed
	local findWall = wallFinder(character, root, humanoid)

	local attachment = Instance.new("Attachment")
	attachment.Name = "Gaxia_Dash"
	local force = Instance.new("LinearVelocity")
	force.Attachment0 = attachment
	force.RelativeTo = Enum.ActuatorRelativeTo.World
	force.VelocityConstraintMode = Enum.VelocityConstraintMode.Plane -- the height stays free
	force.PrimaryTangentAxis = Vector3.xAxis
	force.SecondaryTangentAxis = Vector3.zAxis
	force.ForceLimitMode = Enum.ForceLimitMode.Magnitude
	force.MaxForce = root.AssemblyMass * FORCE

	local function aim(): ()
		local v = DashMath.Slide(velocity, findWall)
		force.PlaneVelocity = Vector2.new(v.X, v.Z)
	end
	aim()
	force.Parent = attachment
	attachment.Parent = root

	-- Counted in simulated time, so a dash covers the same distance at any frame rate.
	local steps = RunService.PreSimulation:Connect(function(dt: number)
		if left < dt / 2 or humanoid.Health <= 0 or not root:IsDescendantOf(Workspace) then
			DashController.Stop()
			return
		end
		left -= dt
		aim()
	end)
	endCurrent = function()
		steps:Disconnect()
		attachment:Destroy() -- with the force under it
	end
	return true
end

-- ── Stop ──
-- Ends the dash now (the player got hit). Does nothing when none is running.
function DashController.Stop(): ()
	local finish = endCurrent
	endCurrent = nil
	if finish then
		finish()
	end
end

-- ── IsDashing ──
-- True while a dash is running.
function DashController.IsDashing(): boolean
	return endCurrent ~= nil
end

return DashController :: DashControllerType
