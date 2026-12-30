--!strict
-- ─────────────────────────────────────────────────────────────
-- Module:   Pointer
-- Location: ReplicatedStorage/__GaxPkgs/Client/Pointer
-- Purpose:  Mouse and touch pointer for top-down and builder games: Tap, Drag,
--           pinch/wheel Zoom and Hover as screen positions, plus grabbers that
--           take a press over (a ghost being dragged) so the camera does not pan.
--           The press/move/release logic lives in Shared/PointerGestures; this
--           module feeds it UserInputService input and fires the signals.
--           Uses UserInputService (not ContextActionService or the Input Action
--           System) because it needs positions over time and gameProcessed: a
--           press the UI took starts nothing.
-- ─────────────────────────────────────────────────────────────

local RunService       = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace        = game:GetService("Workspace")

-- ── Dependencies ──
local Signal          = require(script.Parent.Parent.Shared.Signal)
local PointerGestures = require(script.Parent.Parent.Shared.PointerGestures)

-- ── Types ──

export type PointerOptions = { DragPixels: number?, TapSeconds: number?, WheelStep: number?, Pinch: boolean? }

export type PointerType = {
	-- (pos, owner) — a short press that barely moved
	Tap        : Signal.Signal<Vector2, string?>,
	-- (pos, owner) — the press moved more than DragPixels; pos is where it crossed that distance
	DragStart  : Signal.Signal<Vector2, string?>,
	-- (pos, delta, owner) — delta = pos - last pos, in pixels; the first counts from the press position
	Drag       : Signal.Signal<Vector2, Vector2, string?>,
	-- (pos, owner, cancelled) — the drag ended (release, Claim, pinch or SetEnabled(false)). cancelled is
	-- true when nobody let go: a pinch, CancelPress, SetEnabled(false) or a window that lost focus.
	-- Put what was dragged back then.
	DragEnd    : Signal.Signal<Vector2, string?, boolean>,
	-- (factor, pos) — multiply the camera distance by factor (< 1 = closer)
	Zoom       : Signal.Signal<number, Vector2>,
	-- (pos) — the mouse moved with no button held
	Hover      : Signal.Signal<Vector2>,
	AddGrabber : (name: string, fn: (Vector2) -> boolean, priority: number?) -> () -> (),
	BindButton : (button: GuiButton, name: string) -> () -> (),
	Claim      : (name: string) -> (),
	CancelPress : () -> (),
	IsTouch    : () -> boolean,
	Configure  : (opts: PointerOptions) -> (),
	SetEnabled : (on: boolean) -> (),
	IsEnabled  : () -> boolean,
	ToWorldPlane : (screenPos: Vector2, y: number) -> Vector3?,
	Raycast    : (screenPos: Vector2, params: RaycastParams?) -> RaycastResult?,
}

-- Client-only: there is no pointer on the server. Return a typed empty shell so
-- server-side typeof(require(...)) still resolves.
if not RunService:IsClient() then
	return ({} :: any) :: PointerType
end

-- ── Constants ──
local RAY_LENGTH : number = 5000 -- studs; Raycast reach from the camera

-- ── State ──
type Grabber = { name: string, fn: (Vector2) -> boolean, priority: number, order: number, warned: boolean }

local dragPixels : number = 10
local tapSeconds : number = 0.3
local wheelStep  : number = 0.1
local pinchOn    : boolean = true
local enabled    : boolean = true

local tracker = PointerGestures.new(dragPixels, tapSeconds)
local grabbers : { Grabber } = {}
local grabberOrder : number = 0

-- The input that owns the press: the MouseButton1 input or one touch.
local pressInput : InputObject? = nil
local lastPos    : Vector2 = Vector2.zero
local byTouch    : boolean = false -- the press in progress, or the last one, is a finger's
local touches    : { [InputObject]: boolean } = {}
local pinchActive : boolean = false
local lastScale  : number = 1

local Tap       = Signal.new() :: Signal.Signal<Vector2, string?>
local DragStart = Signal.new() :: Signal.Signal<Vector2, string?>
local Drag      = Signal.new() :: Signal.Signal<Vector2, Vector2, string?>
local DragEnd   = Signal.new() :: Signal.Signal<Vector2, string?, boolean>
local Zoom      = Signal.new() :: Signal.Signal<number, Vector2>
local Hover     = Signal.new() :: Signal.Signal<Vector2>

local Pointer = {}
Pointer.Tap       = Tap
Pointer.DragStart = DragStart
Pointer.Drag      = Drag
Pointer.DragEnd   = DragEnd
Pointer.Zoom      = Zoom
Pointer.Hover     = Hover

-- ── Internal helpers ──

local function toVector2(p: Vector3): Vector2
	return Vector2.new(p.X, p.Y)
end

local function fire(events: { PointerGestures.GestureEvent }): ()
	for _, e in events do
		if e.kind == "Tap" then
			Tap:Fire(e.pos, e.owner)
		elseif e.kind == "DragStart" then
			DragStart:Fire(e.pos, e.owner)
		elseif e.kind == "Drag" then
			Drag:Fire(e.pos, e.delta or Vector2.zero, e.owner)
		elseif e.kind == "DragEnd" then
			DragEnd:Fire(e.pos, e.owner, e.cancelled == true)
		end
	end
end

-- Asks the grabbers, highest priority first (ties: the earlier one); the first that returns true owns the press.
local function askGrabbers(pos: Vector2): string?
	for _, g in grabbers do
		local ok, result = pcall(g.fn, pos)
		if ok and result == true then
			return g.name
		elseif not ok and not g.warned then
			g.warned = true
			warn(`[Pointer] grabber "{g.name}" errored (counted as false): {result}`)
		end
	end
	return nil
end

local function beginPress(input: InputObject, pos: Vector2, owner: string?): ()
	pressInput = input
	lastPos = pos
	byTouch = input.UserInputType == Enum.UserInputType.Touch
	fire(tracker:Begin(pos, os.clock(), owner or askGrabbers(pos)))
end

local function endPress(pos: Vector2): ()
	pressInput = nil
	lastPos = pos
	fire(tracker:End(pos, os.clock()))
end

-- Ends the press in progress whose release will not come (window lost focus, button already up,
-- SetEnabled(false)): never a tap, only a drag in progress fires (DragEnd, cancelled).
local function cancelPress(): ()
	if pressInput == nil then
		return
	end
	pressInput = nil
	fire(tracker:Cancel())
end

local function isMousePress(): boolean
	local p = pressInput
	return p ~= nil and p.UserInputType == Enum.UserInputType.MouseButton1
end

local function countFingers(): ()
	local n = 0
	for _ in touches do
		n += 1
	end
	tracker:SetFingers(n)
end

-- ── Input ──

UserInputService.InputBegan:Connect(function(input: InputObject, gameProcessed: boolean): ()
	if not enabled or gameProcessed or pressInput ~= nil then
		return
	end
	local t = input.UserInputType
	if t == Enum.UserInputType.MouseButton1 or t == Enum.UserInputType.Touch then
		beginPress(input, toVector2(input.Position))
	end
end)

UserInputService.InputChanged:Connect(function(input: InputObject, gameProcessed: boolean): ()
	if not enabled then
		return
	end
	local t = input.UserInputType
	if t == Enum.UserInputType.MouseMovement then
		local pos = toVector2(input.Position)
		-- The button was released where we did not see it (outside the window): end that press first.
		if isMousePress() and not UserInputService:IsMouseButtonPressed(Enum.UserInputType.MouseButton1) then
			cancelPress()
		end
		if isMousePress() then
			lastPos = pos
			fire(tracker:Move(pos, os.clock()))
		elseif not gameProcessed and not UserInputService:IsMouseButtonPressed(Enum.UserInputType.MouseButton1) then
			Hover:Fire(pos)
		end
	elseif t == Enum.UserInputType.Touch then
		if input == pressInput then
			local pos = toVector2(input.Position)
			lastPos = pos
			fire(tracker:Move(pos, os.clock()))
		end
	elseif t == Enum.UserInputType.MouseWheel then
		if not gameProcessed and input.Position.Z ~= 0 then
			local factor = if input.Position.Z > 0 then 1 - wheelStep else 1 + wheelStep
			Zoom:Fire(factor, toVector2(input.Position))
		end
	end
end)

UserInputService.InputEnded:Connect(function(input: InputObject, _gameProcessed: boolean): ()
	local t = input.UserInputType
	if (t == Enum.UserInputType.MouseButton1 and isMousePress()) or (t == Enum.UserInputType.Touch and input == pressInput) then
		if input.UserInputState == Enum.UserInputState.Cancel then
			cancelPress() -- the system took the finger away (a call, a gesture of the phone)
			return
		end
		endPress(toVector2(input.Position))
	end
end)

UserInputService.TouchStarted:Connect(function(touch: InputObject, _gameProcessed: boolean): ()
	touches[touch] = true
	countFingers()
end)

UserInputService.TouchEnded:Connect(function(touch: InputObject, _gameProcessed: boolean): ()
	touches[touch] = nil
	countFingers()
	-- The finger that owns the press lifted and InputEnded did not end it: release it here.
	if touch == pressInput then
		endPress(toVector2(touch.Position))
	end
end)

-- The window lost focus mid-press (alt-tab, app backgrounded): its release never arrives, so end it now.
-- The fingers' TouchEnded may never arrive either: forget them, end a pinch and lift its block.
UserInputService.WindowFocusReleased:Connect(function(): ()
	cancelPress()
	table.clear(touches)
	pinchActive = false
	countFingers()
end)

UserInputService.TouchPinch:Connect(function(positions: { Vector2 }, scale: number, _velocity: number, state: Enum.UserInputState, gameProcessed: boolean): ()
	if not pinchOn then
		pinchActive = false
		return
	end
	if state == Enum.UserInputState.Begin then
		pinchActive = enabled and not gameProcessed
		lastScale = scale
		-- Any pinch ends the press, so a two-finger gesture never pans or taps.
		pressInput = nil
		fire(tracker:CancelForPinch())
		return
	end
	if state ~= Enum.UserInputState.Change then
		pinchActive = false
		return
	end
	if not pinchActive or not enabled or scale <= 0 or lastScale <= 0 then
		return
	end
	local centre = Vector2.zero
	for _, p in positions do
		centre += p
	end
	if #positions > 0 then
		centre /= #positions
	end
	local factor = lastScale / scale
	lastScale = scale
	Zoom:Fire(factor, centre)
end)

-- ── Public API ──

-- Adds a grabber: fn(pressPos) is asked at the start of each press, highest priority first
-- (default 0), and the first that returns true owns the press (its name is the events' owner).
-- fn must not yield; one that errors counts as false and warns once. Returns a function that removes it.
function Pointer.AddGrabber(name: string, fn: (Vector2) -> boolean, priority: number?): () -> ()
	grabberOrder += 1
	local g: Grabber = { name = name, fn = fn, priority = priority or 0, order = grabberOrder, warned = false }
	table.insert(grabbers, g)
	table.sort(grabbers, function(a: Grabber, b: Grabber): boolean
		if a.priority ~= b.priority then
			return a.priority > b.priority
		end
		return a.order < b.order
	end)
	return function(): ()
		local i = table.find(grabbers, g)
		if i then
			table.remove(grabbers, i)
		end
	end
end

-- Lets a press begin on a GUI button too (a card dragged onto the field): presses that start on `button`
-- belong to `name`, and give Tap, DragStart, Drag and DragEnd like any other, also after they leave the
-- button. Without it the UI keeps such a press for itself. Returns a function that undoes it; a
-- destroyed button undoes it by itself.
function Pointer.BindButton(button: GuiButton, name: string): () -> ()
	local connection = button.InputBegan:Connect(function(input: InputObject): ()
		local t = input.UserInputType
		-- A finger that only slides onto the button (state Change) begins nothing.
		if not enabled or pressInput ~= nil or input.UserInputState ~= Enum.UserInputState.Begin then
			return
		end
		if t == Enum.UserInputType.MouseButton1 or t == Enum.UserInputType.Touch then
			beginPress(input, toVector2(input.Position), name)
		end
	end)
	return function(): ()
		connection:Disconnect()
	end
end

-- Ends the press in progress as if nobody had let go: no Tap, and DragEnd with cancelled = true if
-- it was dragging. For when a menu opens under the finger.
function Pointer.CancelPress(): ()
	cancelPress()
end

-- True when the press in progress, or in an event the one that it is about, is a finger's and not the
-- mouse's: a finger hides what is under it, so draw what it drags a little higher.
function Pointer.IsTouch(): boolean
	return byTouch
end

-- Makes name the owner of the press in progress (nothing when there is none). The previous owner
-- gets DragEnd if it was dragging; the next move starts the drag again for name.
function Pointer.Claim(name: string): ()
	fire(tracker:Claim(name, lastPos))
end

-- Changes the settings: DragPixels (default 10), TapSeconds (default 0.3; math.huge = however long the
-- press), WheelStep (default 0.1), Pinch (default true; false: a second finger does nothing, for games that
-- do not zoom, where a thumb may rest on the screen).
function Pointer.Configure(opts: PointerOptions): ()
	dragPixels = opts.DragPixels or dragPixels
	tapSeconds = opts.TapSeconds or tapSeconds
	wheelStep  = opts.WheelStep or wheelStep
	if opts.Pinch ~= nil then
		pinchOn = opts.Pinch
		if not pinchOn then
			pinchActive = false
			tracker:SetFingers(0) -- lifts the block of a pinch in progress
		end
	end
	tracker:SetLimits(dragPixels, tapSeconds)
end

-- Turns every pointer event on or off (walk mode, menus). Turning off ends a drag in progress (DragEnd).
function Pointer.SetEnabled(on: boolean): ()
	if enabled and not on then
		cancelPress()
	end
	enabled = on
end

-- True when pointer events are on.
function Pointer.IsEnabled(): boolean
	return enabled
end

-- The point where the camera ray through screenPos meets the horizontal plane at height y.
-- nil when the ray is parallel to the plane or points away from it.
function Pointer.ToWorldPlane(screenPos: Vector2, y: number): Vector3?
	local camera = Workspace.CurrentCamera
	if not camera then
		return nil
	end
	local ray = camera:ScreenPointToRay(screenPos.X, screenPos.Y)
	local dy = ray.Direction.Y
	if math.abs(dy) < 1e-6 then
		return nil
	end
	local dist = (y - ray.Origin.Y) / dy
	if dist < 0 then
		return nil
	end
	return ray.Origin + ray.Direction * dist
end

-- Raycasts from the camera through screenPos (5000 studs) and returns the hit, or nil.
function Pointer.Raycast(screenPos: Vector2, params: RaycastParams?): RaycastResult?
	local camera = Workspace.CurrentCamera
	if not camera then
		return nil
	end
	local ray = camera:ScreenPointToRay(screenPos.X, screenPos.Y)
	return Workspace:Raycast(ray.Origin, ray.Direction * RAY_LENGTH, params)
end

return Pointer :: PointerType
