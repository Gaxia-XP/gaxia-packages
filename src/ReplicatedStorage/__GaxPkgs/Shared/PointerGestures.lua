--!strict
-- ─────────────────────────────────────────────────────────────
-- PointerGestures.lua
-- Location: ReplicatedStorage/__GaxPkgs/Shared/PointerGestures
-- Purpose : Pure press/move/release state machine behind Gaxia.Pointer, so the
--           headless harness can test it with synthetic input. No services, no
--           signals: each call returns the gesture events it produced.
--
-- Tap    : released within TapSeconds without moving more than DragPixels.
-- Drag   : once the press moves more than DragPixels (at any time) it is a drag:
--          DragStart (at the crossing position), then Drag(delta = pos - last pos) on every
--          move, DragEnd on release. The first delta counts from the press position, so the
--          deltas sum to pos - press pos and nothing below DragPixels is lost.
-- Hold   : released after TapSeconds without moving: no events.
-- Owner  : given at Begin, carried by every event of that press until Claim changes it.
-- Cancel : ends the press without a release: DragEnd with cancelled = true after a drag, never a Tap.
-- Pinch  : CancelForPinch ends the press and blocks Begin until SetFingers(0).
-- ─────────────────────────────────────────────────────────────

export type GestureKind = "Tap" | "DragStart" | "Drag" | "DragEnd"
-- cancelled (DragEnd only): the drag did not end with a release (Cancel, CancelForPinch).
export type GestureEvent = { kind: GestureKind, pos: Vector2, delta: Vector2?, owner: string?, cancelled: boolean? }

local PointerGestures = {}

local Tracker = {}
Tracker.__index = Tracker

type TrackerState = {
	dragPixels: number,
	tapSeconds: number,
	pressing: boolean,
	dragging: boolean,
	-- After a Claim mid-drag: the next move restarts the drag for the new owner
	restart: boolean,
	blocked: boolean,
	startPos: Vector2,
	startT: number,
	lastPos: Vector2,
	owner: string?,
}

export type Tracker = typeof(setmetatable({} :: TrackerState, Tracker))

-- A new tracker. dragPixels: how far a press moves before it is a drag; tapSeconds: the longest press that is a tap.
function PointerGestures.new(dragPixels: number, tapSeconds: number): Tracker
	local state: TrackerState = {
		dragPixels = dragPixels,
		tapSeconds = tapSeconds,
		pressing = false,
		dragging = false,
		restart = false,
		blocked = false,
		startPos = Vector2.zero,
		startT = 0,
		lastPos = Vector2.zero,
		owner = nil,
	}
	return setmetatable(state, Tracker)
end

-- Changes DragPixels and TapSeconds (the press in progress uses the new values from now on).
function Tracker.SetLimits(self: Tracker, dragPixels: number, tapSeconds: number): ()
	self.dragPixels = dragPixels
	self.tapSeconds = tapSeconds
end

-- One event (typed here so the kind stays a GestureKind literal).
local function event(kind: GestureKind, pos: Vector2, owner: string?, delta: Vector2?): GestureEvent
	return { kind = kind, pos = pos, delta = delta, owner = owner }
end

-- Ends the press in progress: DragEnd when it was dragging, nothing otherwise.
local function endPress(self: Tracker, pos: Vector2): { GestureEvent }
	local events: { GestureEvent } = {}
	if self.pressing and self.dragging then
		table.insert(events, event("DragEnd", pos, self.owner))
	end
	self.pressing = false
	self.dragging = false
	self.restart = false
	self.owner = nil
	return events
end

-- Starts a press at pos (time t in seconds) owned by owner. Returns {} while a pinch blocks presses.
-- A press already in progress ends first (DragEnd if it was dragging).
function Tracker.Begin(self: Tracker, pos: Vector2, t: number, owner: string?): { GestureEvent }
	if self.blocked then
		return {}
	end
	local events = endPress(self, self.lastPos)
	self.pressing = true
	self.startPos = pos
	self.startT = t
	self.lastPos = pos
	self.owner = owner
	return events
end

-- Moves the press to pos. Past DragPixels it fires DragStart (at pos, where the threshold was crossed)
-- then Drag; later moves fire Drag. The first Drag's delta counts from the press position, so a press's
-- Drag deltas sum to pos - press pos (after a Claim, the new owner's deltas count from the Claim).
function Tracker.Move(self: Tracker, pos: Vector2, t: number): { GestureEvent }
	if not self.pressing then
		return {}
	end
	local events: { GestureEvent } = {}
	if not self.dragging then
		if self.restart then
			self.dragging = true
			self.restart = false
			table.insert(events, event("DragStart", pos, self.owner))
		elseif (pos - self.startPos).Magnitude > self.dragPixels then
			self.dragging = true
			-- The first Drag counts from the press position, so the deltas of a press sum to pos - press pos.
			self.lastPos = self.startPos
			table.insert(events, event("DragStart", pos, self.owner))
		end
	end
	if self.dragging then
		table.insert(events, event("Drag", pos, self.owner, pos - self.lastPos))
	end
	self.lastPos = pos
	return events
end

-- Releases the press at pos: DragEnd after a drag, Tap for a short still press, nothing for a hold.
function Tracker.End(self: Tracker, pos: Vector2, t: number): { GestureEvent }
	if not self.pressing then
		return {}
	end
	if self.dragging then
		return endPress(self, pos)
	end
	local isTap = t - self.startT <= self.tapSeconds and (pos - self.startPos).Magnitude <= self.dragPixels
	local owner = self.owner
	endPress(self, pos)
	if isTap then
		return { event("Tap", pos, owner) }
	end
	return {}
end

-- Gives the press in progress to owner. DragEnd for the old owner if it was dragging; the next move
-- starts the drag again (DragStart, Drag) for the new owner. No press, or the same owner: nothing.
function Tracker.Claim(self: Tracker, owner: string, pos: Vector2): { GestureEvent }
	if not self.pressing or self.owner == owner then
		return {}
	end
	local events: { GestureEvent } = {}
	if self.dragging then
		table.insert(events, event("DragEnd", pos, self.owner))
		self.dragging = false
		self.restart = true
	end
	self.owner = owner
	return events
end

-- Ends the press in progress without a release (the window lost focus, a menu opened): DragEnd with
-- cancelled = true if it was dragging, nothing otherwise. Never a Tap.
function Tracker.Cancel(self: Tracker): { GestureEvent }
	local events = endPress(self, self.lastPos)
	for _, e in events do
		e.cancelled = true
	end
	return events
end

-- A pinch began: cancels the press, then blocks Begin until SetFingers(0).
function Tracker.CancelForPinch(self: Tracker): { GestureEvent }
	local events = Tracker.Cancel(self)
	self.blocked = true
	return events
end

-- Tells the tracker how many fingers are down; 0 lifts the pinch block.
function Tracker.SetFingers(self: Tracker, n: number): ()
	if n <= 0 then
		self.blocked = false
	end
end

return PointerGestures
