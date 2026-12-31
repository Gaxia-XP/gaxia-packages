-- (pointer-gestures) Prints "[Gestures] ok" when every check passed, or one "[Gestures] FAIL: <case>" per failure.
local PointerGestures = require(game:GetService("ReplicatedStorage").__GaxPkgs.Shared.PointerGestures)

local failures: { string } = {}
local function check(ok: boolean, what: string): ()
	if not ok then
		table.insert(failures, what)
	end
end

-- "Tap,DragStart,..." from a list of events.
local function kinds(events: { any }): string
	local out = {}
	for _, e in events do
		table.insert(out, e.kind)
	end
	return table.concat(out, ",")
end

local P0 = Vector2.new(100, 100)

-- A short press that barely moves is a tap.
do
	local t = PointerGestures.new(10, 0.3)
	check(kinds(t:Begin(P0, 0)) == "", "tap: Begin fires nothing")
	local ev = t:End(P0 + Vector2.new(4, 0), 0.2)
	check(kinds(ev) == "Tap", "tap: End gives one Tap, got " .. kinds(ev))
	check(ev[1] ~= nil and ev[1].pos == P0 + Vector2.new(4, 0) and ev[1].owner == nil, "tap: pos and nil owner")
end

-- Cancel: never a tap, and a drag ends as cancelled; a release does not.
do
	local t = PointerGestures.new(10, math.huge)
	t:Begin(P0, 0)
	check(kinds(t:Cancel()) == "" and kinds(t:End(P0, 0.1)) == "", "cancel: a press is gone without a tap")
	t:Begin(P0, 0, "card")
	t:Move(P0 + Vector2.new(20, 0), 0.1)
	local ev = t:Cancel()
	check(kinds(ev) == "DragEnd" and ev[1].cancelled == true and ev[1].owner == "card", "cancel: DragEnd says so")
	t:Begin(P0, 0)
	t:Move(P0 + Vector2.new(20, 0), 0.1)
	check(t:End(P0, 0.2)[1].cancelled == nil, "cancel: a release is not one")
	t:Begin(P0, 0)
	check(kinds(t:End(P0, 9999)) == "Tap", "a tap however long, with TapSeconds = math.huge")
end

-- Moving past DragPixels starts a drag; release ends it.
do
	local t = PointerGestures.new(10, 0.3)
	t:Begin(P0, 0)
	check(kinds(t:Move(P0 + Vector2.new(5, 0), 0.05)) == "", "drag: a small move fires nothing")
	local p1 = P0 + Vector2.new(11, 0)
	local ev = t:Move(p1, 0.1)
	check(kinds(ev) == "DragStart,Drag", "drag: Move past 10 px gives DragStart,Drag, got " .. kinds(ev))
	check(ev[2] ~= nil and ev[2].delta == Vector2.new(11, 0), "drag: first delta counts from the press position")
	local p2 = p1 + Vector2.new(0, 3)
	ev = t:Move(p2, 0.2)
	check(kinds(ev) == "Drag" and ev[1].delta == Vector2.new(0, 3), "drag: next Move gives Drag with delta")
	ev = t:End(p2, 0.3)
	check(kinds(ev) == "DragEnd" and ev[1].pos == p2, "drag: End gives DragEnd, got " .. kinds(ev))
	check(kinds(t:Move(p2 + Vector2.new(50, 0), 0.4)) == "", "drag: Move after End fires nothing")
end

-- The Drag deltas of a press sum to (release pos - press pos): nothing is lost below DragPixels.
do
	local t = PointerGestures.new(10, 0.3)
	t:Begin(Vector2.new(0, 0), 0)
	local sum = Vector2.zero
	for i = 1, 10 do
		for _, e in t:Move(Vector2.new(5 * i, 0), 0.01 * i) do
			if e.kind == "Drag" then
				sum += e.delta or Vector2.zero
			end
		end
	end
	t:End(Vector2.new(50, 0), 0.2)
	check(sum == Vector2.new(50, 0), "drag: deltas sum to (50, 0), got " .. tostring(sum))
end

-- A drag that starts after TapSeconds is still a drag.
do
	local t = PointerGestures.new(10, 0.3)
	t:Begin(P0, 0)
	check(kinds(t:Move(P0 + Vector2.new(20, 0), 1)) == "DragStart,Drag", "late drag: still a drag")
end

-- A hold past TapSeconds without moving is neither.
do
	local t = PointerGestures.new(10, 0.3)
	t:Begin(P0, 0)
	check(kinds(t:End(P0, 0.5)) == "", "hold: no events")
end

-- The owner given at Begin is on every event.
do
	local t = PointerGestures.new(10, 0.3)
	t:Begin(P0, 0, "ghost")
	local all = {}
	for _, e in t:Move(P0 + Vector2.new(15, 0), 0.1) do table.insert(all, e) end
	for _, e in t:Move(P0 + Vector2.new(20, 0), 0.2) do table.insert(all, e) end
	for _, e in t:End(P0 + Vector2.new(20, 0), 0.3) do table.insert(all, e) end
	check(kinds(all) == "DragStart,Drag,Drag,DragEnd", "owner: drag events, got " .. kinds(all))
	local same = #all > 0
	for _, e in all do
		if e.owner ~= "ghost" then same = false end
	end
	check(same, "owner: every drag event carries ghost")
	t:Begin(P0, 1, "ghost")
	local ev = t:End(P0, 1.1)
	check(kinds(ev) == "Tap" and ev[1].owner == "ghost", "owner: Tap carries ghost")
end

-- Claim mid-drag ends the old owner's drag and hands the press over.
do
	local t = PointerGestures.new(10, 0.3)
	t:Begin(P0, 0)
	t:Move(P0 + Vector2.new(15, 0), 0.1)
	local pc = P0 + Vector2.new(16, 0)
	local ev = t:Claim("ghost", pc)
	check(kinds(ev) == "DragEnd" and ev[1].owner == nil and ev[1].pos == pc, "claim: DragEnd for the old nil owner, got " .. kinds(ev))
	ev = t:Move(P0 + Vector2.new(30, 0), 0.2)
	local lastOwner = if #ev > 0 then ev[#ev].owner else nil
	check(#ev > 0 and ev[#ev].kind == "Drag" and lastOwner == "ghost", "claim: next Drag has owner ghost, got " .. kinds(ev))
	ev = t:End(P0 + Vector2.new(30, 0), 0.3)
	check(kinds(ev) == "DragEnd" and ev[1].owner == "ghost", "claim: DragEnd carries ghost")
end

-- Claim with no press is a no-op.
do
	local t = PointerGestures.new(10, 0.3)
	check(kinds(t:Claim("ghost", P0)) == "", "claim: no press, no events")
end

-- A pinch ends the drag and blocks presses until every finger lifts.
do
	local t = PointerGestures.new(10, 0.3)
	t:SetFingers(1)
	t:Begin(P0, 0)
	t:Move(P0 + Vector2.new(15, 0), 0.1)
	t:SetFingers(2)
	local ev = t:CancelForPinch()
	check(kinds(ev) == "DragEnd", "pinch: CancelForPinch gives DragEnd, got " .. kinds(ev))
	check(kinds(t:Move(P0 + Vector2.new(40, 0), 0.2)) == "", "pinch: the old press is gone")
	check(kinds(t:End(P0, 0.25)) == "", "pinch: End of the old press fires nothing")
	t:SetFingers(1)
	check(kinds(t:Begin(P0, 0.3)) == "", "pinch: Begin while blocked returns {}")
	check(kinds(t:End(P0, 0.35)) == "", "pinch: no Tap from a blocked press")
	t:SetFingers(0)
	t:Begin(P0, 1)
	check(kinds(t:End(P0, 1.1)) == "Tap", "pinch: presses work again after SetFingers(0)")
end

-- A pinch with no drag going fires nothing.
do
	local t = PointerGestures.new(10, 0.3)
	t:Begin(P0, 0)
	check(kinds(t:CancelForPinch()) == "", "pinch: no drag, no DragEnd")
end

-- Gaxia.Pointer loads on the client; ToWorldPlane meets the plane, or nil for a level or upward ray.
-- (The harness camera casts every screen point along its LookVector.)
do
	local Gaxia = require(game:GetService("ReplicatedStorage").__GaxPkgs)
	local Pointer = Gaxia.Pointer
	check(Pointer ~= nil and Pointer.Tap ~= nil and Pointer.IsEnabled(), "Pointer: loads on the client, enabled")
	if Pointer ~= nil then
		local remove = Pointer.AddGrabber("ghost", function(_pos: Vector2): boolean
			return false
		end, 5)
		check(typeof(remove) == "function", "Pointer: AddGrabber returns a remover")
		remove()
		Pointer.SetEnabled(false)
		check(not Pointer.IsEnabled(), "Pointer: SetEnabled(false)")
		Pointer.SetEnabled(true)
		local camera = workspace.CurrentCamera :: Camera
		camera.CFrame = CFrame.lookAt(Vector3.new(0, 20, 0), Vector3.new(10, 0, 0))
		local hit = Pointer.ToWorldPlane(Vector2.new(400, 300), 0)
		check(hit ~= nil and (hit - Vector3.new(10, 0, 0)).Magnitude < 1e-3, "ToWorldPlane: hits (10, 0, 0)")
		camera.CFrame = CFrame.lookAt(Vector3.new(0, 20, 0), Vector3.new(10, 20, 0))
		check(Pointer.ToWorldPlane(Vector2.new(400, 300), 0) == nil, "ToWorldPlane: level ray gives nil")
		camera.CFrame = CFrame.lookAt(Vector3.new(0, 20, 0), Vector3.new(10, 30, 0))
		check(Pointer.ToWorldPlane(Vector2.new(400, 300), 0) == nil, "ToWorldPlane: upward ray gives nil")
	end
end

if #failures == 0 then
	print("[Gestures] ok")
else
	for _, f in failures do
		print("[Gestures] FAIL: " .. f)
	end
end
