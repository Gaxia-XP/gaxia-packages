--!strict
-- ─────────────────────────────────────────────────────────────
-- PlacementRules.lua
-- Location: ReplicatedStorage/__GaxPkgs/Shared/PlacementRules
-- Purpose : Pure placement rules shared by the server (PlacementService) and the
--           client ghost, so both give the same answer for the same data: footprint
--           rotation, bounds, zones, per-area overlap and the grid <-> world maths
--           of an area that may be turned (yaw). No services, no state.
--
-- Grid   : cell (0,0) is the area's CFrame corner; cell (gx, gz) sits at local
--          offset (gx * CellSize, 0, gz * CellSize). The area CFrame's yaw turns the grid.
-- Rotation: only 0, 90, 180, 270 degrees.
-- ─────────────────────────────────────────────────────────────

export type Rect = { X: number, Z: number, W: number, D: number }
export type Area = { CFrame: CFrame, Cells: Vector2, CellSize: number, Zones: { [string]: { Rect } }? }
export type ObjectDef = { Footprint: Vector2, Areas: { string }?, Zones: { string }? }
export type Placement = { id: string, objectId: string, gx: number, gz: number, rot: number, area: string }
export type RulesState = { areas: { [string]: Area }, objects: { [string]: ObjectDef }, placements: { Placement } }

local PlacementRules = {}

-- Name of the default area (saved records without an area read as this one)
PlacementRules.MAIN = "Main"

local function validRotation(rot: number): boolean
	return rot == 0 or rot == 90 or rot == 180 or rot == 270
end

-- A cell coordinate must be a finite whole number (NaN, infinity and fractions are refused).
local function isCell(n: number): boolean
	return n == n and n % 1 == 0 and math.abs(n) ~= math.huge
end

-- Footprint width and depth in cells for a rotation: 90 and 270 swap them; no definition means 1x1.
function PlacementRules.Footprint(def: ObjectDef?, rot: number): (number, number)
	local f = def and def.Footprint or Vector2.new(1, 1)
	if rot == 90 or rot == 270 then
		return f.Y, f.X
	end
	return f.X, f.Y
end

local function inRect(r: Rect, cx: number, cz: number): boolean
	return cx >= r.X and cx < r.X + r.W and cz >= r.Z and cz < r.Z + r.D
end

-- True when every cell of the footprint lies in some rect of one of the named zones.
local function insideZones(area: Area, zoneNames: { string }, gx: number, gz: number, fw: number, fd: number): boolean
	local rects: { Rect } = {}
	local zones = area.Zones
	if zones then
		for _, name in zoneNames do
			local list = zones[name]
			if list then
				for _, r in list do
					table.insert(rects, r)
				end
			end
		end
	end
	for cx = gx, gx + fw - 1 do
		for cz = gz, gz + fd - 1 do
			local found = false
			for _, r in rects do
				if inRect(r, cx, cz) then
					found = true
					break
				end
			end
			if not found then
				return false
			end
		end
	end
	return true
end

-- Whether an object can stand at a cell: returns (true, "ok") or (false, reason). Reasons are tested in this order:
-- "bad rotation", "no area", "unknown object", "area not allowed", "out of bounds", "outside zone", "overlap".
-- Overlap counts only placements in the same area and skips `ignoreId` (used to move a placement).
function PlacementRules.Check(
	state: RulesState,
	objectId: string,
	area: string,
	gx: number,
	gz: number,
	rot: number,
	ignoreId: string?
): (boolean, string)
	if not validRotation(rot) then
		return false, "bad rotation"
	end
	local a = state.areas[area]
	if not a then
		return false, "no area"
	end
	local def = state.objects[objectId]
	if not def then
		return false, "unknown object"
	end
	if def.Areas and not table.find(def.Areas, area) then
		return false, "area not allowed"
	end
	local fw, fd = PlacementRules.Footprint(def, rot)
	if not isCell(gx) or not isCell(gz) or gx < 0 or gz < 0 or gx + fw > a.Cells.X or gz + fd > a.Cells.Y then
		return false, "out of bounds"
	end
	if def.Zones and not insideZones(a, def.Zones, gx, gz, fw, fd) then
		return false, "outside zone"
	end
	for _, p in state.placements do
		if p.area == area and p.id ~= ignoreId then
			local pw, pd = PlacementRules.Footprint(state.objects[p.objectId], p.rot)
			if gx < p.gx + pw and p.gx < gx + fw and gz < p.gz + pd and p.gz < gz + fd then
				return false, "overlap"
			end
		end
	end
	return true, "ok"
end

-- Footprint centre of a placement in the world. The yaw is the area's yaw plus `rot` degrees.
-- `fw`, `fd` are the already rotated footprint (from Footprint).
function PlacementRules.CellToWorld(area: Area, gx: number, gz: number, fw: number, fd: number, rot: number): CFrame
	local cs = area.CellSize
	local offset = Vector3.new((gx + fw / 2) * cs, 0, (gz + fd / 2) * cs)
	return area.CFrame * CFrame.new(offset) * CFrame.Angles(0, math.rad(rot), 0)
end

-- World position to the integer cell that holds it (the area's yaw is undone first).
function PlacementRules.WorldToCell(area: Area, worldPos: Vector3): (number, number)
	local localPos = area.CFrame:PointToObjectSpace(worldPos)
	return math.floor(localPos.X / area.CellSize), math.floor(localPos.Z / area.CellSize)
end

return PlacementRules
