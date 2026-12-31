--!strict
-- ─────────────────────────────────────────────────────────────
-- BreakableMath.lua
-- Location: ReplicatedStorage/__GaxPkgs/Shared/BreakableMath
-- Purpose : The geometry and the bookkeeping behind GaxiaServer.Breakable, without the
--           physics engine: which boxes stand face to face, what a moving ball reaches
--           first, and what is still held up. Pure functions.
--
-- Access  : Gaxia.BreakableMath
-- ─────────────────────────────────────────────────────────────

export type Box = { frame: CFrame, size: Vector3 }

local BreakableMath = {}

local function axesOf(frame: CFrame): { Vector3 }
	return { frame.RightVector, frame.UpVector, frame.LookVector }
end

-- Whether two turned boxes overlap (separating axes).
local function overlap(a: CFrame, aHalf: Vector3, b: CFrame, bHalf: Vector3): boolean
	local aAxes, bAxes = axesOf(a), axesOf(b)
	local between = b.Position - a.Position
	local function apart(axis: Vector3): boolean
		local length = axis.Magnitude
		if length < 1e-4 then
			return false -- two parallel edges: the face axes already decide
		end
		local reach = aHalf.X * math.abs(aAxes[1]:Dot(axis)) + aHalf.Y * math.abs(aAxes[2]:Dot(axis)) + aHalf.Z * math.abs(aAxes[3]:Dot(axis))
			+ bHalf.X * math.abs(bAxes[1]:Dot(axis)) + bHalf.Y * math.abs(bAxes[2]:Dot(axis)) + bHalf.Z * math.abs(bAxes[3]:Dot(axis))
		return math.abs(between:Dot(axis)) > reach
	end
	for i = 1, 3 do
		if apart(aAxes[i]) or apart(bAxes[i]) then
			return false
		end
		for j = 1, 3 do
			if apart(aAxes[i]:Cross(bAxes[j])) then
				return false
			end
		end
	end
	return true
end

-- True when a face of one box lies against the other box, at most `gap` studs away. Boxes that meet
-- only at an edge or a corner don't count: nothing would hold them together.
function BreakableMath.FacesTouch(a: Box, b: Box, gap: number): boolean
	local reach = (a.size.Magnitude + b.size.Magnitude) / 2 + gap
	if (a.frame.Position - b.frame.Position).Magnitude > reach then
		return false
	end
	-- Grown along one of its axes and a little narrower along the others, box `a` reaches only what
	-- lies in front of that face.
	local half = a.size / 2
	local narrow = Vector3.new(math.max(half.X - 0.1, half.X * 0.8), math.max(half.Y - 0.1, half.Y * 0.8), math.max(half.Z - 0.1, half.Z * 0.8))
	local otherHalf = b.size / 2
	local other = Vector3.new(math.max(otherHalf.X - 0.01, 0), math.max(otherHalf.Y - 0.01, 0), math.max(otherHalf.Z - 0.01, 0))
	local grow = gap + 0.01
	return overlap(a.frame, Vector3.new(half.X + grow, narrow.Y, narrow.Z), b.frame, other)
		or overlap(a.frame, Vector3.new(narrow.X, half.Y + grow, narrow.Z), b.frame, other)
		or overlap(a.frame, Vector3.new(narrow.X, narrow.Y, half.Z + grow), b.frame, other)
end

-- The point of the box that is nearest to `point` (the point itself when it is inside).
function BreakableMath.NearestPoint(box: Box, point: Vector3): Vector3
	local half = box.size / 2
	local offset = box.frame:PointToObjectSpace(point)
	local inside = Vector3.new(math.clamp(offset.X, -half.X, half.X), math.clamp(offset.Y, -half.Y, half.Y), math.clamp(offset.Z, -half.Z, half.Z))
	return (box.frame * CFrame.new(inside)).Position
end

-- Where a ball of `radius` that moves from `from` along `way` first touches the box: the share of the
-- way it has gone (0 to 1) and the point it touches. Nil when it does not get there. It looks in
-- steps of half a radius, so a thin box between two frames is not missed.
function BreakableMath.Reach(box: Box, from: Vector3, way: Vector3, radius: number): (number?, Vector3?)
	local length = way.Magnitude
	local bound = box.size.Magnitude / 2 + radius
	local along = if length > 1e-4 then math.clamp((box.frame.Position - from):Dot(way) / (length * length), 0, 1) else 0
	if (from + way * along - box.frame.Position).Magnitude > bound then
		return nil, nil
	end
	local steps = math.max(1, math.ceil(length / math.max(radius / 2, 0.05)))
	for i = 0, steps do
		local at = from + way * (i / steps)
		local nearest = BreakableMath.NearestPoint(box, at)
		if (nearest - at).Magnitude <= radius then
			return i / steps, nearest
		end
	end
	return nil, nil
end

-- Everything that `starts` hold up, directly or through others: follows `neighbours(item)`.
function BreakableMath.Connected<T>(starts: { T }, neighbours: (item: T) -> { [T]: any }): { [T]: boolean }
	local reached : { [T]: boolean } = {}
	local stack = table.clone(starts)
	for _, item in starts do
		reached[item] = true
	end
	while #stack > 0 do
		local item = table.remove(stack) :: T
		for other in neighbours(item) do
			if not reached[other] then
				reached[other] = true
				table.insert(stack, other)
			end
		end
	end
	return reached
end

return BreakableMath
