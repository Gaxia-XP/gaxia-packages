--!strict
-- ─────────────────────────────────────────────────────────────
-- Module:   HitboxMath
-- Location: ReplicatedStorage/__GaxPkgs/Shared/HitboxMath
-- Purpose:  Pure maths of the hitboxes (Gaxia.Hitbox): boxes that overlap, boxes
--           that move, and the time and distance rules a hit must pass. No
--           services, so the headless harness can test it. NaN never passes.
-- ─────────────────────────────────────────────────────────────

-- ── Constants ──
local TELEPORT_DISTANCE : number = 20   -- studs in one step; more is a teleport, not a movement
local EARLY_SWING       : number = 0.1  -- s; jitter moves two arrivals this much closer together
local CLIENT_EARLY      : number = 0.05 -- s; about one frame at 20 FPS
local CLIENT_LATE       : number = 0.1
local SERVER_EARLY      : number = 0.1
local PARALLEL          : number = 1e-6 -- a cross product shorter than this has no direction

export type WindowResult = "ok" | "early" | "late"

local HitboxMath = {}

-- ── Boxes ──

-- True when two boxes at any angle overlap (separating axis test: two boxes are
-- apart when their shadows on one of 15 axes don't meet).
function HitboxMath.BoxesOverlap(a: CFrame, aSize: Vector3, b: CFrame, bSize: Vector3): boolean
	local between = b.Position - a.Position
	-- Cheap answer first: farther apart than both half diagonals. Written so NaN ends here.
	if not (between.Magnitude <= (aSize.Magnitude + bSize.Magnitude) / 2) then
		return false
	end
	local aAxes = { a.XVector, a.YVector, a.ZVector }
	local bAxes = { b.XVector, b.YVector, b.ZVector }
	local aHalf = { aSize.X / 2, aSize.Y / 2, aSize.Z / 2 }
	local bHalf = { bSize.X / 2, bSize.Y / 2, bSize.Z / 2 }

	local function apart(axis: Vector3): boolean
		local reach = 0
		for i = 1, 3 do
			reach += aHalf[i] * math.abs(aAxes[i]:Dot(axis)) + bHalf[i] * math.abs(bAxes[i]:Dot(axis))
		end
		return math.abs(between:Dot(axis)) > reach
	end

	for i = 1, 3 do
		if apart(aAxes[i]) or apart(bAxes[i]) then
			return false
		end
	end
	for i = 1, 3 do
		for j = 1, 3 do
			local axis = aAxes[i]:Cross(bAxes[j])
			if axis.Magnitude > PARALLEL and apart(axis) then
				return false
			end
		end
	end
	return true
end

-- True when two moving boxes overlap at some moment between their start (a0, b0)
-- and end (a1, b1). A jump of more than 20 studs is a teleport: only the end counts.
function HitboxMath.SweptOverlap(a0: CFrame, a1: CFrame, aSize: Vector3, b0: CFrame, b1: CFrame, bSize: Vector3): boolean
	if HitboxMath.BoxesOverlap(a1, aSize, b1, bSize) then
		return true
	end
	local aMove, bMove = a1.Position - a0.Position, b1.Position - b0.Position
	if not (aMove.Magnitude <= TELEPORT_DISTANCE and bMove.Magnitude <= TELEPORT_DISTANCE) then
		return false
	end
	-- Steps of half the smallest side of both boxes together: neither can pass the other in one.
	local both = aSize + bSize
	local step = math.min(both.X, both.Y, both.Z) / 2
	local steps = math.max(1, math.ceil((aMove - bMove).Magnitude / step))
	for i = 0, steps - 1 do
		if HitboxMath.BoxesOverlap(a0:Lerp(a1, i / steps), aSize, b0:Lerp(b1, i / steps), bSize) then
			return true
		end
	end
	return false
end

-- ── Time ──

-- May a player swing now, and when is the next swing? One may come 0.1 s early, but
-- that time is added to the next wait, so early swings never add up.
function HitboxMath.NextSwing(nextAt: number, now: number, cooldown: number): (boolean, number)
	if now >= nextAt - EARLY_SWING then
		return true, math.max(nextAt, now) + cooldown
	end
	return false, nextAt
end

-- Is a hit inside its swing's hit window? `clientElapsed` is the time since the swing
-- by the client's clock, `serverElapsed` by the server's.
function HitboxMath.InHitWindow(clientElapsed: number, serverElapsed: number, delay: number, duration: number, maxRewind: number): WindowResult
	if clientElapsed < delay - CLIENT_EARLY or serverElapsed < delay - SERVER_EARLY then
		return "early"
	elseif clientElapsed <= delay + duration + CLIENT_LATE and serverElapsed <= delay + duration + maxRewind then
		return "ok"
	end
	return "late"
end

-- ── Distance ──

-- May a player's reported position be this far from the server's own, at this speed?
function HitboxMath.GapAllowed(gap: number, speed: number, baseGap: number, lag: number): boolean
	return gap <= baseGap + speed * lag
end

return HitboxMath
