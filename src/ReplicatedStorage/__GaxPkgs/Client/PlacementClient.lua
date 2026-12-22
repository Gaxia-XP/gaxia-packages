--!strict
-- ─────────────────────────────────────────────────────────────
-- Module:   PlacementClient
-- Location: ReplicatedStorage/__GaxPkgs/Client/PlacementClient
-- Purpose:  The client side of Placement: a read-only view of the local
--           player's areas and placements (replicated by the server's
--           PlacementService through Gaxia.State), CanPlace with the same
--           Shared/PlacementRules the server runs, and a ghost: a green/red
--           preview that follows the pointer (Hover, Tap, a drag that starts
--           on it) and snaps to cells. The ghost sends nothing: the game owns
--           the confirm button and the remote that asks the server.
-- Access:   Gaxia.Placement  (client)
--   local ghost = Gaxia.Placement.Ghost.new({ ObjectId = "House" })
--   ghost.Changed:Connect(function(area, gx, gz, rot, valid, reason) ... end)
-- ─────────────────────────────────────────────────────────────

local Players    = game:GetService("Players")
local RunService = game:GetService("RunService")
local Workspace  = game:GetService("Workspace")

-- ── Dependencies ──
local Signal          = require(script.Parent.Parent.Shared.Signal)
local PlacementRules  = require(script.Parent.Parent.Shared.PlacementRules)
local ReplicatedState = require(script.Parent.Parent.Shared.ReplicatedState)
local Pointer         = require(script.Parent.Pointer)

-- ── Types ──

export type Area = PlacementRules.Area
export type Placement = PlacementRules.Placement

export type GhostOptions = {
	ObjectId   : string?, -- the object to place (taken from the placement when MoveId is set)
	Area       : string?, -- the area to start in (default: the first allowed area by name)
	Rot        : number?, -- 0, 90, 180 or 270 (default 0)
	MoveId     : string?, -- move this placement: start at its cell and ignore its own cells
	Size       : Vector3?, -- box size in studs, before rotation (default: footprint × CellSize, 1 high)
	Model      : Model?, -- show a clone of this model instead of a box
	FromPress  : boolean?, -- take the press in progress (Pointer.Claim), so the current drag moves the ghost
	ExtraCheck : ((string, number, number, number) -> (boolean, string?))?, -- (area, gx, gz, rot): the game's own rule
}

export type Ghost = {
	-- (area, gx, gz, rot, valid, reason) — whenever one of them changes
	Changed : Signal.Signal<string, number, number, number, boolean, string>,
	Rotate  : (self: Ghost) -> (),
	SetCell : (self: Ghost, area: string, gx: number, gz: number) -> (),
	Get     : (self: Ghost) -> (string, number, number, number, boolean, string),
	Destroy : (self: Ghost) -> (),
}

export type PlacementClientType = {
	GetAreas      : () -> { [string]: Area },
	GetPlacements : () -> { Placement },
	-- () — the local player's areas, placements or the object defs changed
	Changed       : Signal.Signal<()>,
	CanPlace      : (objectId: string, gx: number, gz: number, rot: number?, area: string?, ignoreId: string?) -> (boolean, string),
	Ghost         : { new: (opts: GhostOptions) -> Ghost },
}

-- Client-only: the server has GaxiaServer.Placement. Return a typed empty shell so
-- server-side typeof(require(...)) still resolves.
if not RunService:IsClient() then
	return ({} :: any) :: PlacementClientType
end

-- ── Constants ──
local OBJECTS_STATE  : string = "Placement__Objects" -- PlacementService's object defs container
local GRABBER_NAME   : string = "PlacementGhost"
local GRABBER_PRIORITY : number = 10 -- above the default 0, so a press on the ghost wins
local GHOST_HEIGHT   : number = 1
local GHOST_TRANSPARENCY : number = 0.5
local VALID_COLOR    : Color3 = Color3.fromRGB(0, 200, 90)
local INVALID_COLOR  : Color3 = Color3.fromRGB(220, 50, 50)
local DEFAULT_REFUSAL : string = "refused" -- reason when ExtraCheck returns false without one

-- ── State (decoded from the containers) ──
local areas      : { [string]: Area } = {}
local placements : { Placement } = {}
local objects    : { [string]: PlacementRules.ObjectDef } = {}

local PlacementClient = {}

-- () — the local player's areas, placements or the object defs changed (also once when each container arrives)
PlacementClient.Changed = Signal.new() :: Signal.Signal<()>
local Changed = PlacementClient.Changed

-- ── Decoding (the shapes PlacementService writes) ──

local function decodeAreas(raw: any): { [string]: Area }
	local out: { [string]: Area } = {}
	if typeof(raw) ~= "table" then
		return out
	end
	for name, a in raw do
		if typeof(a) == "table" and typeof(a.cf) == "table" and typeof(a.cells) == "table" then
			local c = a.cf
			out[name] = {
				CFrame = CFrame.new(c[1], c[2], c[3], c[4], c[5], c[6], c[7], c[8], c[9], c[10], c[11], c[12]),
				Cells = Vector2.new(a.cells[1], a.cells[2]),
				CellSize = a.size,
				Zones = a.zones,
			}
		end
	end
	return out
end

local function decodePlacements(raw: any): { Placement }
	local out: { Placement } = {}
	if typeof(raw) ~= "table" then
		return out
	end
	for _, p in raw do
		if typeof(p) == "table" then
			table.insert(out, { id = p.id, objectId = p.objectId, gx = p.gx, gz = p.gz, rot = p.rot or 0, area = p.area or PlacementRules.MAIN })
		end
	end
	return out
end

local function decodeObjects(raw: any): { [string]: PlacementRules.ObjectDef }
	local out: { [string]: PlacementRules.ObjectDef } = {}
	if typeof(raw) ~= "table" then
		return out
	end
	for objectId, d in raw do
		if typeof(d) == "table" and typeof(d.footprint) == "table" then
			out[objectId] = { Footprint = Vector2.new(d.footprint[1], d.footprint[2]), Areas = d.areas, Zones = d.zones }
		end
	end
	return out
end

-- Waits (State.Get yields up to 10 s per try) until the server creates the container, then reads
-- `keys` now and on every change. Runs on its own thread.
local function watch(name: string, keys: { string }, apply: (key: string, value: any) -> ()): ()
	local state: ReplicatedState.StateObject
	while true do
		local found = ReplicatedState.Get(name)
		if found then
			state = found
			break
		end
	end
	for _, key in keys do
		state:OnTableChanged(key, function(new: any, _old: any)
			apply(key, new)
			Changed:Fire()
		end)
		apply(key, state:GetTable(key))
	end
	Changed:Fire()
end

task.spawn(watch, `Placement_{Players.LocalPlayer.UserId}`, { "Areas", "Placements" }, function(key: string, value: any)
	if key == "Areas" then
		areas = decodeAreas(value)
	else
		placements = decodePlacements(value)
	end
end)
task.spawn(watch, OBJECTS_STATE, { "Objects" }, function(_key: string, value: any)
	objects = decodeObjects(value)
end)

-- ── View ──

-- The local player's assigned areas by name, as the server replicated them (empty until they arrive).
function PlacementClient.GetAreas(): { [string]: Area }
	local out: { [string]: Area } = {}
	for name, area in areas do
		out[name] = area
	end
	return out
end

-- The local player's placements in assigned areas, as the server replicated them; each has its `area`.
function PlacementClient.GetPlacements(): { Placement }
	return table.clone(placements)
end

-- Whether the object can stand at a cell of an area (default "Main"), by the same PlacementRules.Check
-- the server runs on the same data: (true, "ok") or (false, reason). `ignoreId` skips that placement's cells.
function PlacementClient.CanPlace(objectId: string, gx: number, gz: number, rot: number?, area: string?, ignoreId: string?): (boolean, string)
	local state: PlacementRules.RulesState = { areas = areas, objects = objects, placements = placements }
	return PlacementRules.Check(state, objectId, area or PlacementRules.MAIN, gx, gz, rot or 0, ignoreId)
end

-- ── Ghost ──

type GhostState = {
	objectId   : string,
	area       : string,
	gx         : number,
	gz         : number,
	rot        : number,
	valid      : boolean,
	reason     : string,
	moveId     : string?,
	size       : Vector3?,
	extraCheck : ((string, number, number, number) -> (boolean, string?))?,
	visual     : PVInstance,
	grabOffset : Vector2?, -- ghost cell minus the pointer cell while the ghost owns a drag
	changed    : Signal.Signal<string, number, number, number, boolean, string>,
	lastKey    : string, -- the values Changed last fired with
	cleanup    : { () -> () },
}

local Ghost = {}
Ghost.__index = Ghost
local ghostStates: { [any]: GhostState } = {}

-- Names of the assigned areas the object may use, sorted (the pointer picks the first that holds it).
local function allowedAreas(objectId: string): { string }
	local def = objects[objectId]
	local out: { string } = {}
	for name in areas do
		if not def or not def.Areas or table.find(def.Areas, name) then
			table.insert(out, name)
		end
	end
	table.sort(out)
	return out
end

-- The cell under a screen position, on the plane at each allowed area's height: (area, gx, gz) or nil.
local function pointerCell(objectId: string, screenPos: Vector2): (string?, number, number)
	for _, name in allowedAreas(objectId) do
		local area = areas[name]
		local hit = Pointer.ToWorldPlane(screenPos, area.CFrame.Y)
		if hit then
			local gx, gz = PlacementRules.WorldToCell(area, hit)
			if gx >= 0 and gz >= 0 and gx < area.Cells.X and gz < area.Cells.Y then
				return name, gx, gz
			end
		end
	end
	return nil, 0, 0
end

local function setLook(visual: PVInstance, color: Color3): ()
	local parts: { Instance } = if visual:IsA("BasePart") then { visual } else visual:GetDescendants()
	for _, p in parts do
		if p:IsA("BasePart") then
			p.Anchored = true
			p.CanCollide = false
			p.CanQuery = false
			p.CanTouch = false
			p.Transparency = GHOST_TRANSPARENCY
			p.Color = color
		end
	end
end

-- Checks the ghost's cell, moves and colours its visual, and fires Changed when something changed.
local function refresh(self: any): ()
	local s = ghostStates[self]
	if not s then
		return
	end
	local valid, reason = PlacementClient.CanPlace(s.objectId, s.gx, s.gz, s.rot, s.area, s.moveId)
	local extra = s.extraCheck
	if valid and extra then
		local ok, why = extra(s.area, s.gx, s.gz, s.rot)
		if not ok then
			valid, reason = false, why or DEFAULT_REFUSAL
		end
	end
	local area = areas[s.area]
	if area then
		local def = objects[s.objectId]
		local fw, fd = PlacementRules.Footprint(def, s.rot)
		local cf = PlacementRules.CellToWorld(area, s.gx, s.gz, fw, fd, s.rot)
		local visual = s.visual
		if visual:IsA("BasePart") then
			local f = if def then def.Footprint else Vector2.new(1, 1)
			visual.Size = s.size or Vector3.new(f.X * area.CellSize, GHOST_HEIGHT, f.Y * area.CellSize)
			visual.CFrame = cf * CFrame.new(0, visual.Size.Y / 2, 0)
		else
			visual:PivotTo(cf)
		end
	end
	setLook(s.visual, if valid then VALID_COLOR else INVALID_COLOR)
	s.valid, s.reason = valid, reason
	local key = `{s.area}|{s.gx}|{s.gz}|{s.rot}|{valid}|{reason}`
	if key ~= s.lastKey then
		s.lastKey = key
		s.changed:Fire(s.area, s.gx, s.gz, s.rot, valid, reason)
	end
end

-- Starts a ghost (Gaxia.Placement.Ghost.new). With MoveId it starts at that placement (its object, area, cell and rotation) and
-- ignores the placement's own cells. Validity is PlacementRules.Check, then ExtraCheck (whose reason
-- counts only when the rules pass). It follows Hover, moves to a tapped cell, and a drag that starts
-- on it (Pointer grabber "PlacementGhost") moves it with the pointer; FromPress takes the press in progress.
function Ghost.new(opts: GhostOptions): Ghost
	local moved: Placement? = nil
	if opts.MoveId then
		for _, p in placements do
			if p.id == opts.MoveId then
				moved = p
			end
		end
	end
	local objectId = if moved then moved.objectId else opts.ObjectId
	if not objectId then
		error(`[Placement] Ghost.new needs ObjectId or the MoveId of a replicated placement (got {opts.MoveId})`)
	end
	local area: string
	local gx: number, gz: number, rot: number = 0, 0, opts.Rot or 0
	if moved then
		area, gx, gz, rot = moved.area, moved.gx, moved.gz, moved.rot
	else
		area = opts.Area or allowedAreas(objectId)[1] or PlacementRules.MAIN
		local a = areas[area]
		if a then
			local fw, fd = PlacementRules.Footprint(objects[objectId], rot)
			gx = math.max(0, (a.Cells.X - fw) // 2)
			gz = math.max(0, (a.Cells.Y - fd) // 2)
		end
	end

	local visual: PVInstance
	if opts.Model then
		visual = opts.Model:Clone()
	else
		local part = Instance.new("Part")
		part.TopSurface = Enum.SurfaceType.Smooth
		part.BottomSurface = Enum.SurfaceType.Smooth
		visual = part
	end
	visual.Name = GRABBER_NAME
	visual.Parent = Workspace

	local changed = Signal.new() :: Signal.Signal<string, number, number, number, boolean, string>
	local self = setmetatable({ Changed = changed }, Ghost)
	local s: GhostState = {
		objectId = objectId, area = area, gx = gx, gz = gz, rot = rot, valid = false, reason = "",
		moveId = if moved then moved.id else nil, size = opts.Size, extraCheck = opts.ExtraCheck,
		visual = visual, grabOffset = nil, changed = changed, lastKey = "", cleanup = {},
	}
	ghostStates[self] = s

	local ghost = (self :: any) :: Ghost
	-- Moves the ghost so its cell is the pointer cell plus `offset`.
	local function follow(screenPos: Vector2, offset: Vector2): ()
		local name, cx, cz = pointerCell(s.objectId, screenPos)
		if name then
			ghost:SetCell(name, cx + offset.X, cz + offset.Y)
		end
	end
	-- Hover and taps centre the footprint on the pointer cell.
	local function centreOffset(): Vector2
		local fw, fd = PlacementRules.Footprint(objects[s.objectId], s.rot)
		return Vector2.new(-((fw - 1) // 2), -((fd - 1) // 2))
	end
	local function onDrag(pos: Vector2, owner: string?): ()
		if owner ~= GRABBER_NAME then
			return
		end
		if not s.grabOffset then
			local name, cx, cz = pointerCell(s.objectId, pos)
			if name ~= s.area then
				return
			end
			s.grabOffset = Vector2.new(s.gx - cx, s.gz - cz)
		end
		follow(pos, s.grabOffset :: Vector2)
	end

	table.insert(s.cleanup, Pointer.AddGrabber(GRABBER_NAME, function(pos: Vector2): boolean
		local name, cx, cz = pointerCell(s.objectId, pos)
		local fw, fd = PlacementRules.Footprint(objects[s.objectId], s.rot)
		if name == s.area and cx >= s.gx and cx < s.gx + fw and cz >= s.gz and cz < s.gz + fd then
			s.grabOffset = Vector2.new(s.gx - cx, s.gz - cz)
			return true
		end
		return false
	end, GRABBER_PRIORITY))
	local conns = {
		Pointer.Hover:Connect(function(pos: Vector2)
			follow(pos, centreOffset())
		end),
		Pointer.Tap:Connect(function(pos: Vector2, owner: string?)
			if owner == nil then
				follow(pos, centreOffset())
			end
		end),
		Pointer.DragStart:Connect(onDrag),
		Pointer.Drag:Connect(function(pos: Vector2, _delta: Vector2, owner: string?)
			onDrag(pos, owner)
		end),
		Pointer.DragEnd:Connect(function(_pos: Vector2, owner: string?)
			if owner == GRABBER_NAME then
				s.grabOffset = nil
			end
		end),
		Changed:Connect(function()
			refresh(self)
		end),
	}
	for _, c in conns do
		table.insert(s.cleanup, function()
			c:Disconnect()
		end)
	end

	refresh(self)
	if opts.FromPress then
		s.grabOffset = nil
		Pointer.Claim(GRABBER_NAME)
	end
	return ghost
end

-- Turns the ghost 90° (0 → 90 → 180 → 270 → 0) at its cell.
function Ghost:Rotate(): ()
	local s = ghostStates[self]
	if s then
		s.rot = (s.rot + 90) % 360
		refresh(self)
	end
end

-- Puts the ghost at a cell of an area (any cell: an invalid one shows red with its reason).
function Ghost:SetCell(area: string, gx: number, gz: number): ()
	local s = ghostStates[self]
	if s then
		s.area, s.gx, s.gz = area, gx, gz
		refresh(self)
	end
end

-- The ghost's area, cell, rotation, whether it is valid there, and the reason ("ok" when valid).
function Ghost:Get(): (string, number, number, number, boolean, string)
	local s = ghostStates[self]
	assert(s, "[Placement] the ghost was destroyed")
	return s.area, s.gx, s.gz, s.rot, s.valid, s.reason
end

-- Removes the ghost's part or model, its pointer grabber and its connections.
function Ghost:Destroy(): ()
	local s = ghostStates[self]
	if not s then
		return
	end
	ghostStates[self] = nil
	for _, fn in s.cleanup do
		fn()
	end
	s.visual:Destroy()
	s.changed:Destroy()
end

-- The ghost class: Gaxia.Placement.Ghost.new(opts)
PlacementClient.Ghost = (Ghost :: any) :: { new: (opts: GhostOptions) -> Ghost }

return PlacementClient :: PlacementClientType
