--!strict
-- ─────────────────────────────────────────────────────────────
-- Module:   DashMath
-- Location: ReplicatedStorage/__GaxPkgs/Shared/DashMath
-- Purpose:  Pure maths of the dash (Gaxia.Dash): how much of a dash's speed the
--           walls ahead leave. No services: the caller passes the wall check in,
--           so the headless harness can test it.
-- ─────────────────────────────────────────────────────────────

-- ── Types ──

-- A wall ahead: its level normal (length 1, pointing back at the body) and the free studs in front of it.
export type Wall = { Normal: Vector3, Gap: number }

-- ── Constants ──
local APPROACH  : number = 20 -- 1/s; a body never closes more than this share of the gap per second
local MAX_WALLS : number = 3  -- walls looked at per frame: a corner has two, the third stops the back and forth

local DashMath = {}

-- How far ahead (studs) a wall starts to slow a dash of this speed down.
function DashMath.LookAhead(speed: number): number
	return speed / APPROACH
end

-- A wall's surface normal without its height, or nil for ground, ramps up to maxSlopeDeg and ceilings.
function DashMath.WallNormal(normal: Vector3, maxSlopeDeg: number): Vector3?
	if normal.Y >= math.cos(math.rad(maxSlopeDeg)) then
		return nil
	end
	local level = Vector3.new(normal.X, 0, normal.Z)
	return if level.Magnitude > 0.05 then level.Unit else nil
end

-- Takes away the part of `velocity` that runs into the wall faster than the gap allows; the part
-- along the wall stays, so the body slides.
function DashMath.Limit(velocity: Vector3, wall: Wall): Vector3
	local into = -velocity:Dot(wall.Normal)
	local allowed = math.max(0, wall.Gap) * APPROACH
	return if into > allowed then velocity + wall.Normal * (into - allowed) else velocity
end

-- The velocity left after every wall in its way. findWall(velocity) returns the first wall ahead, or nil.
function DashMath.Slide(velocity: Vector3, findWall: (velocity: Vector3) -> Wall?): Vector3
	for _ = 1, MAX_WALLS do
		if velocity.Magnitude < 0.1 then
			return Vector3.zero
		end
		local wall = findWall(velocity)
		if not wall then
			return velocity
		end
		local limited = DashMath.Limit(velocity, wall)
		if limited == velocity then
			return velocity
		end
		velocity = limited
	end
	return velocity
end

return DashMath
