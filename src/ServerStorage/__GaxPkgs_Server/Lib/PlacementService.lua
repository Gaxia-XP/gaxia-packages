--!strict
-- ─────────────────────────────────────────────────────────────
-- PlacementService.lua
-- Location: ServerStorage/__GaxPkgs_Server/Lib/PlacementService
-- Purpose : Grid-based building placement for tycoons / base-builders / farms.
--           Server-authoritative: a player gets named areas (grids of cells, each
--           with its own corner CFrame and yaw); objects have footprints and may be
--           limited to some areas and zones; Place()/Move() validate with the shared
--           PlacementRules before recording, so clients can't stack or place outside
--           their land. Placements persist under "Placements" and Rebuild() replays
--           them through OnPlace on join — the framework owns the DATA, the game owns
--           spawning the model (connect OnPlace/OnRemove/OnMove). Each player's areas
--           and placements replicate to clients in the state container
--           "Placement_<UserId>"; object defs in "Placement__Objects".
--
-- Access  : Gaxia.Placement  (server)
--   Gaxia.Placement.AssignPlot(player, { Origin = v3, Cells = Vector2.new(8,8), CellSize = 4 })
--   Gaxia.Placement.DefineObject("House", { Footprint = Vector2.new(2,2) })
--   local id, err = Gaxia.Placement.Place(player, "House", 0, 0)
-- ─────────────────────────────────────────────────────────────
local Players           = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

-- ── Dependencies ──
local Shared         = ReplicatedStorage.__GaxPkgs.Shared
local Signal         = require(Shared.Signal)
local PlacementRules = require(Shared.PlacementRules)
local Lifecycle      = require(script.Parent.ServiceLifecycle)
local DataManager    = require(script.Parent.DataManager)

local PLACEMENTS_KEY : string = "Placements"
local MAIN : string = PlacementRules.MAIN
local OBJECTS_STATE : string = "Placement__Objects"

export type Plot = { Origin: Vector3, Cells: Vector2, CellSize: number }
export type Rect = PlacementRules.Rect
export type Area = PlacementRules.Area
export type ObjectDef = PlacementRules.ObjectDef
export type Placement = PlacementRules.Placement

-- The part of a Gaxia.State object this service uses (ReplicatedState is required on first use, R7).
type PlacementState = {
	SetTable: (self: any, key: string, value: { [any]: any }) -> (),
	Destroy: (self: any) -> (),
}

local PlacementService = {}

-- (player, placement) after Place recorded it; Rebuild replays every visible saved placement through it,
-- and AssignArea replays a name's saved placements once Rebuild has run or after RemoveArea took the name away
PlacementService.OnPlace = Signal.new() :: Signal.Signal<Player, Placement>
-- (player, placement, reason) after Remove deleted it (reason "removed"), or when RemoveArea hid it (reason "area")
PlacementService.OnRemove = Signal.new() :: Signal.Signal<Player, Placement, string>
-- (player, placement, previous) after Move changed a placement's cell, rotation or area; the id stays the same
PlacementService.OnMove = Signal.new() :: Signal.Signal<Player, Placement, Placement>

local areasOf: { [Player]: { [string]: Area } } = {}
local removedAreas: { [Player]: { [string]: boolean } } = {} -- names RemoveArea took away this session
local rebuilt: { [Player]: boolean } = {} -- players whose Rebuild has run this session
-- players who left: calls on them change nothing (weak keys: a departed Player is not kept alive)
local gone = setmetatable({} :: { [Player]: boolean }, { __mode = "k" })
local objects: { [string]: ObjectDef } = {}

-- ── Pure helpers (no player / data — unit-testable) ──

-- Snap a world position to its grid-cell origin.
function PlacementService.SnapToGrid(worldPos: Vector3, cellSize: number, origin: Vector3?): Vector3
	local o = origin or Vector3.zero
	local gx = math.floor((worldPos.X - o.X) / cellSize)
	local gz = math.floor((worldPos.Z - o.Z) / cellSize)
	return Vector3.new(o.X + gx * cellSize, worldPos.Y, o.Z + gz * cellSize)
end

-- World position → integer cell coords.
function PlacementService.WorldToCell(plot: Plot, worldPos: Vector3): (number, number)
	return math.floor((worldPos.X - plot.Origin.X) / plot.CellSize),
		math.floor((worldPos.Z - plot.Origin.Z) / plot.CellSize)
end

-- Cell coords → world position at the CENTRE of the footprint.
function PlacementService.CellToWorld(plot: Plot, gx: number, gz: number, footprint: Vector2?): Vector3
	local f = footprint or Vector2.new(1, 1)
	return Vector3.new(
		plot.Origin.X + (gx + f.X / 2) * plot.CellSize,
		plot.Origin.Y,
		plot.Origin.Z + (gz + f.Y / 2) * plot.CellSize
	)
end

-- ── Persistence ──

local function loadPlacements(player: Player): { [string]: any }
	local p = DataManager.Get(player, PLACEMENTS_KEY)
	return (typeof(p) == "table") and p or {}
end

local function savePlacements(player: Player, p: { [string]: any }): ()
	DataManager.Set(player, PLACEMENTS_KEY, p)
end

-- A saved record as a Placement; records saved before areas existed read as Main.
local function toPlacement(id: string, rec: { [string]: any }): Placement
	return { id = id, objectId = rec.objectId, gx = rec.gx, gz = rec.gz, rot = rec.rot or 0, area = rec.area or MAIN }
end

-- Every saved placement, hidden ones included, sorted by id.
local function allPlacements(player: Player): { Placement }
	local out: { Placement } = {}
	for id, rec in pairs(loadPlacements(player)) do
		if id ~= "__seq" and typeof(rec) == "table" then
			table.insert(out, toPlacement(id, rec))
		end
	end
	table.sort(out, function(a: Placement, b: Placement): boolean
		return a.id < b.id
	end)
	return out
end

local function playerAreas(player: Player): { [string]: Area }
	return areasOf[player] or {}
end

-- ── Replication (Gaxia.State, required here and not at the top: R7 keeps it lazy in Lib modules) ──

local function stateModule()
	return require(Shared.ReplicatedState)
end

local function stateName(player: Player): string
	return `Placement_{player.UserId}`
end

local function stateOf(name: string): PlacementState
	local State = stateModule()
	return (State.Get(name) or State.Create(name)) :: any
end

-- An area as plain data: the 12 CFrame numbers, cells as { x, z }, the cell size and the zones.
local function encodeArea(area: Area): { [string]: any }
	return {
		cf = { area.CFrame:GetComponents() },
		cells = { area.Cells.X, area.Cells.Y },
		size = area.CellSize,
		zones = area.Zones,
	}
end

-- Whether the player left (PlayerRemoving ran, or no longer in the game): calls on them change nothing.
local function isGone(player: Player): boolean
	return gone[player] == true or player.Parent == nil
end

-- Writes the player's assigned areas and visible placements to their state container.
local function replicate(player: Player): ()
	if isGone(player) then
		return
	end
	local encoded: { [string]: any } = {}
	for name, area in playerAreas(player) do
		encoded[name] = encodeArea(area)
	end
	local state = stateOf(stateName(player))
	state:SetTable("Areas", encoded)
	state:SetTable("Placements", PlacementService.GetPlacements(player))
end

-- Writes every object def (Footprint as { x, z }, Areas, Zones) to the shared objects container.
local function replicateObjects(): ()
	local encoded: { [string]: any } = {}
	for objectId, def in objects do
		encoded[objectId] = { footprint = { def.Footprint.X, def.Footprint.Y }, areas = def.Areas, zones = def.Zones }
	end
	stateOf(OBJECTS_STATE):SetTable("Objects", encoded)
end

-- ── Registration ──

-- Give a player a named area. Before the player's first Rebuild this session it fires nothing (call
-- Rebuild after the areas are assigned). Once Rebuild has run, or when RemoveArea took the name away
-- this session, it fires OnPlace for each saved placement in the area, so the game spawns them
-- (an island sold last session and bought again after Rebuild). Assigning a name the player already
-- has (to resize it) only replaces the area and fires nothing. Does nothing after the player left.
function PlacementService.AssignArea(player: Player, name: string, area: Area): ()
	if isGone(player) then
		return
	end
	local areas = areasOf[player]
	if not areas then
		areas = {}
		areasOf[player] = areas
	end
	local wasAssigned = areas[name] ~= nil
	areas[name] = area
	local removed = removedAreas[player]
	local cameBack = not wasAssigned and ((removed ~= nil and removed[name] == true) or rebuilt[player] == true)
	if removed then
		removed[name] = nil
	end
	replicate(player)
	if cameBack then
		for _, placement in allPlacements(player) do
			if placement.area == name then
				PlacementService.OnPlace:Fire(player, placement)
			end
		end
	end
end

-- Take an area away from a player. Its saved placements stay saved but are hidden: OnRemove fires
-- for each with reason "area", and GetPlacements, Rebuild and CanPlace leave them out until the
-- area is assigned again.
function PlacementService.RemoveArea(player: Player, name: string): ()
	if isGone(player) then
		return
	end
	local areas = areasOf[player]
	if not areas or not areas[name] then
		return
	end
	local hidden: { Placement } = {}
	for _, placement in PlacementService.GetPlacements(player) do
		if placement.area == name then
			table.insert(hidden, placement)
		end
	end
	areas[name] = nil
	local removed = removedAreas[player]
	if not removed then
		removed = {}
		removedAreas[player] = removed
	end
	removed[name] = true
	replicate(player)
	for _, placement in hidden do
		PlacementService.OnRemove:Fire(player, placement, "area")
	end
end

-- The player's assigned areas by name (empty when none).
function PlacementService.GetAreas(player: Player): { [string]: Area }
	local out: { [string]: Area } = {}
	for name, area in playerAreas(player) do
		out[name] = area
	end
	return out
end

-- Give a player the "Main" area as an unturned plot whose cell (0,0) corner is plot.Origin.
function PlacementService.AssignPlot(player: Player, plot: Plot): ()
	PlacementService.AssignArea(player, MAIN, { CFrame = CFrame.new(plot.Origin), Cells = plot.Cells, CellSize = plot.CellSize })
end

-- The player's "Main" area as a plot (Origin is the area's corner position), or nil when it is not assigned.
function PlacementService.GetPlot(player: Player): Plot?
	local area = playerAreas(player)[MAIN]
	if not area then
		return nil
	end
	return { Origin = area.CFrame.Position, Cells = area.Cells, CellSize = area.CellSize }
end

-- Define an object type: its Footprint in cells, and optionally the Areas and Zones it may use.
function PlacementService.DefineObject(objectId: string, def: ObjectDef): ()
	objects[objectId] = def
	replicateObjects()
end

-- ── Public placement API ──

-- Whether the object can stand at a cell of an area (default "Main"): (true, "ok") or (false, reason).
-- The reasons are PlacementRules.Check's. `ignoreId` skips that placement's own cells (used by Move).
function PlacementService.CanPlace(
	player: Player,
	objectId: string,
	gx: number,
	gz: number,
	rot: number?,
	area: string?,
	ignoreId: string?
): (boolean, string)
	local areas = playerAreas(player)
	local visible: { Placement } = {}
	for _, placement in allPlacements(player) do
		if areas[placement.area] then
			table.insert(visible, placement)
		end
	end
	local state: PlacementRules.RulesState = { areas = areas, objects = objects, placements = visible }
	return PlacementRules.Check(state, objectId, area or MAIN, gx, gz, rot or 0, ignoreId)
end

-- Record a new placement in an area (default "Main") after CanPlace allows it: returns (id, nil)
-- or (nil, reason). Fires OnPlace. After the player left: (nil, "no area").
function PlacementService.Place(player: Player, objectId: string, gx: number, gz: number, rot: number?, area: string?): (string?, string?)
	if isGone(player) then
		return nil, "no area"
	end
	local a = area or MAIN
	local ok, err = PlacementService.CanPlace(player, objectId, gx, gz, rot, a)
	if not ok then
		return nil, err
	end
	local placements = loadPlacements(player)
	local seq = (tonumber(placements.__seq) or 0) + 1
	placements.__seq = seq
	local id = `p_{seq}`
	local placement: Placement = { id = id, objectId = objectId, gx = gx, gz = gz, rot = rot or 0, area = a }
	placements[id] = { objectId = objectId, gx = gx, gz = gz, rot = rot or 0, area = a }
	savePlacements(player, placements)
	replicate(player)
	PlacementService.OnPlace:Fire(player, placement)
	return id, nil
end

-- Move a placement to another cell, keeping its id. `rot` and `area` default to the placement's current
-- ones. Returns (true, nil) after one save and OnMove(player, placement, previous), or (false, reason)
-- with nothing changed: "unknown id", "no area" (the placement is hidden, or the player left), or a CanPlace reason.
function PlacementService.Move(player: Player, id: string, gx: number, gz: number, rot: number?, area: string?): (boolean, string?)
	if isGone(player) then
		return false, "no area"
	end
	local placements = loadPlacements(player)
	local rec = placements[id]
	if id == "__seq" or typeof(rec) ~= "table" then
		return false, "unknown id"
	end
	local previous = toPlacement(id, rec)
	if not playerAreas(player)[previous.area] then
		return false, "no area"
	end
	local r = rot or previous.rot
	local a = area or previous.area
	local ok, err = PlacementService.CanPlace(player, previous.objectId, gx, gz, r, a, id)
	if not ok then
		return false, err
	end
	rec.gx, rec.gz, rec.rot, rec.area = gx, gz, r, a
	savePlacements(player, placements)
	replicate(player)
	PlacementService.OnMove:Fire(player, toPlacement(id, rec), previous)
	return true, nil
end

-- Delete a placement (hidden ones too). Returns false for an unknown id or after the player left.
-- Fires OnRemove(player, placement, "removed").
function PlacementService.Remove(player: Player, placementId: string): boolean
	if isGone(player) then
		return false
	end
	local placements = loadPlacements(player)
	local pl = placements[placementId]
	if placementId == "__seq" or typeof(pl) ~= "table" then
		return false
	end
	placements[placementId] = nil
	savePlacements(player, placements)
	replicate(player)
	PlacementService.OnRemove:Fire(player, toPlacement(placementId, pl), "removed")
	return true
end

-- The player's saved placements in assigned areas (hidden ones are left out); each has its `area`.
function PlacementService.GetPlacements(player: Player): { Placement }
	local areas = playerAreas(player)
	local out: { Placement } = {}
	for _, placement in allPlacements(player) do
		if areas[placement.area] then
			table.insert(out, placement)
		end
	end
	return out
end

-- Replay every saved placement in assigned areas through OnPlace (call on join after data loads and
-- the areas are assigned; the same OnPlace handler that spawns live placements rebuilds the base).
-- It also writes the player's state container, which is empty if the areas were assigned before the data loaded.
-- Every call fires OnPlace again for every visible placement (clear old models first or skip ids already
-- spawned). After it ran, AssignArea fires OnPlace for the new area's saved placements. Returns 0 after the player left.
function PlacementService.Rebuild(player: Player): number
	if isGone(player) then
		return 0
	end
	rebuilt[player] = true
	replicate(player)
	local list = PlacementService.GetPlacements(player)
	for _, placement in ipairs(list) do
		PlacementService.OnPlace:Fire(player, placement)
	end
	return #list
end

local function onPlayerRemoving(player: Player): ()
	gone[player] = true
	areasOf[player] = nil
	removedAreas[player] = nil
	rebuilt[player] = nil
	local state = stateModule().Get(stateName(player))
	if state then
		state:Destroy()
	end
end

Lifecycle.Define(PlacementService, {
	Name = "Placement",
	Needs = {},
	Init = function()
		-- Drop the departed player's areas and state container (areas come only from AssignArea/AssignPlot).
		Players.PlayerRemoving:Connect(onPlayerRemoving)
	end,
})

return PlacementService
