-- (placement-client) Client side. Prints "[ClientView] ok", "[Agree] ok" and "[Ghost] ok" when their
-- checks pass, or "[<Part>] FAIL: <case>" lines. The server writes what to agree with into the
-- test-only state container "PlacementClientTest" (PlacementClientServer.server.lua).
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")
local Gaxia = require(ReplicatedStorage.__GaxPkgs)
local PlacementRules = require(ReplicatedStorage.__GaxPkgs.Shared.PlacementRules)
local Placement = Gaxia.Placement
local Pointer = Gaxia.Pointer
local State = Gaxia.State

local function report(tag: string, failures: { string }): ()
	if #failures == 0 then
		print(`[{tag}] ok`)
	else
		for _, f in failures do
			print(`[{tag}] FAIL: {f}`)
		end
	end
end

local function key(p: any): string
	return `{p.id}|{p.objectId}|{p.gx}|{p.gz}|{p.rot}|{p.area}`
end
local function sameList(a: { any }, b: { any }): boolean
	if #a ~= #b then
		return false
	end
	local seen: { [string]: boolean } = {}
	for _, p in a do
		seen[key(p)] = true
	end
	for _, p in b do
		if not seen[key(p)] then
			return false
		end
	end
	return true
end

-- Waits until fn() is true (at most `seconds`); returns whether it became true.
local function waitUntil(fn: () -> boolean, seconds: number): boolean
	local deadline = os.clock() + seconds
	while not fn() do
		if os.clock() > deadline then
			return false
		end
		task.wait(0.1)
	end
	return true
end

local test = State.Get("PlacementClientTest")
assert(test, "test container PlacementClientTest missing")
assert(waitUntil(function()
	return test:Get("AgreeCount") ~= nil
end, 5), "server never wrote AgreeCount")
local wantAreas = test:GetTable("Areas")
local wantPlacements = test:GetTable("Placements")

-- ── Client view (the Changed part runs after Agree, which needs the placements as the server had them) ──
local viewFailures: { string } = {}
do
	local failures = viewFailures
	local synced = waitUntil(function()
		return sameList(Placement.GetPlacements(), wantPlacements)
	end, 5)
	if not synced then
		table.insert(failures, `GetPlacements ({#Placement.GetPlacements()}) never matched the server ({#wantPlacements})`)
	end
	local areas = Placement.GetAreas()
	local n = 0
	for name, want in wantAreas do
		n += 1
		local got = areas[name]
		if not got then
			table.insert(failures, `GetAreas has no {name}`)
			continue
		end
		local comps = { got.CFrame:GetComponents() }
		for i = 1, 12 do
			if math.abs(comps[i] - want.cf[i]) > 1e-9 then
				table.insert(failures, `{name}: CFrame component {i} is {comps[i]}, server {want.cf[i]}`)
				break
			end
		end
		if got.Cells ~= Vector2.new(want.cells[1], want.cells[2]) or got.CellSize ~= want.size then
			table.insert(failures, `{name}: cells/size differ`)
		end
	end
	local gotCount = 0
	for _ in areas do
		gotCount += 1
	end
	if gotCount ~= n then
		table.insert(failures, `GetAreas has {gotCount} areas, server {n}`)
	end
end

-- ── Agree (Review Focus 1): client CanPlace == server CanPlace on every cell ──
do
	local failures: { string } = {}
	local agree = test:GetTable("Agree")
	local compared = 0
	for k, serverReason in agree do
		local parts = string.split(k, "|")
		local objectId, area, gx, gz, rot = parts[1], parts[2], tonumber(parts[3]) :: number, tonumber(parts[4]) :: number, tonumber(parts[5]) :: number
		local _, reason = Placement.CanPlace(objectId, gx, gz, rot, area, nil)
		compared += 1
		if reason ~= serverReason then
			table.insert(failures, `{k}: client "{reason}", server "{serverReason}"`)
		end
	end
	if compared ~= test:Get("AgreeCount") or compared == 0 then
		table.insert(failures, `compared {compared}, server wrote {test:Get("AgreeCount")}`)
	end
	print(`[Agree] compared {compared} CanPlace results, {#failures} differences`)
	report("Agree", failures)
end

-- ── Client view: Changed fires after the server's next Place ──
do
	local failures = viewFailures
	local fired = false
	local conn = Placement.Changed:Connect(function()
		fired = true
	end)
	local before = #Placement.GetPlacements()
	ReplicatedStorage:WaitForChild("PlacementClientTestNext"):FireServer()
	if not waitUntil(function()
		return fired and #Placement.GetPlacements() == before + 1
	end, 3) then
		table.insert(failures, `Changed after Place: fired={fired}, placements {#Placement.GetPlacements()} (want {before + 1})`)
	end
	conn:Disconnect()
	report("ClientView", failures)
end

-- ── Ghost ──
do
	local failures: { string } = {}
	local function expect(ghost: any, what: string, area: string?, gx: number?, gz: number?, rot: number?, valid: boolean?, reason: string?): ()
		local a, x, z, r, v, why = ghost:Get()
		if (area and a ~= area) or (gx and x ~= gx) or (gz and z ~= gz) or (rot and r ~= rot) or (valid ~= nil and v ~= valid) or (reason and why ~= reason) then
			table.insert(failures, `{what}: got {a},{x},{z},{r},{v},{why}`)
		end
	end

	local g = Placement.Ghost.new({ ObjectId = "House" })
	local part = Workspace:FindFirstChild("PlacementGhost")
	if not part then
		table.insert(failures, "Ghost.new made no PlacementGhost in Workspace")
	end
	local changes = 0
	g.Changed:Connect(function()
		changes += 1
	end)
	g:SetCell("Island1", 0, 0)
	expect(g, "House at Island1 0,0", "Island1", 0, 0, 0, false, "outside zone")
	if changes == 0 then
		table.insert(failures, "SetCell fired no Changed")
	end
	g:SetCell("Island1", 6, 6)
	expect(g, "House at Island1 6,6", "Island1", 6, 6, 0, true, "ok")
	if part and part:IsA("BasePart") then
		if part.Color ~= Color3.fromRGB(0, 200, 90) then
			table.insert(failures, `valid ghost colour {part.Color}`)
		end
		local area = Placement.GetAreas()["Island1"]
		local want = PlacementRules.CellToWorld(area, 6, 6, 2, 2, 0).Position
		if (Vector3.new(part.Position.X, 0, part.Position.Z) - Vector3.new(want.X, 0, want.Z)).Magnitude > 1e-4 then
			table.insert(failures, `ghost part at {part.Position}, want above {want}`)
		end
	end
	g:SetCell("Island1", 3, 3)
	expect(g, "House over the placed House", "Island1", 3, 3, 0, false, "overlap")
	if part and part:IsA("BasePart") and part.Color ~= Color3.fromRGB(220, 50, 50) then
		table.insert(failures, `invalid ghost colour {part.Color}`)
	end
	g:Rotate()
	expect(g, "Rotate", "Island1", 3, 3, 90, nil, nil)

	-- Hover over a cell: the ghost follows (House 2x2 at the cell under the pointer).
	g:SetCell("Island1", 6, 6)
	local camera = Workspace.CurrentCamera
	local island = Placement.GetAreas()["Island1"]
	-- The harness camera ray always follows the LookVector (screen position ignored), so aim the
	-- camera at the cell's centre and point at the middle of the screen.
	local function screenOf(gx: number, gz: number): Vector2
		local p = PlacementRules.CellToWorld(island, gx, gz, 1, 1, 0).Position
		camera.CFrame = CFrame.lookAt(p + Vector3.new(0, 60, 1), p)
		return camera.ViewportSize / 2
	end
	Pointer.Hover:Fire(screenOf(4, 6))
	expect(g, "Hover over 4,6", "Island1", 4, 6, nil, nil, nil)
	-- A drag owned by the ghost moves it by the pointer's cells; a drag with no owner (camera pan) does not.
	Pointer.DragStart:Fire(screenOf(4, 6), "PlacementGhost")
	Pointer.Drag:Fire(screenOf(5, 7), Vector2.zero, "PlacementGhost")
	expect(g, "owned Drag", "Island1", 5, 7, nil, nil, nil)
	Pointer.DragEnd:Fire(screenOf(5, 7), "PlacementGhost")
	Pointer.DragStart:Fire(screenOf(5, 7), nil)
	Pointer.Drag:Fire(screenOf(2, 2), Vector2.zero, nil)
	expect(g, "unowned Drag", "Island1", 5, 7, nil, nil, nil)

	g:Destroy()
	if part and part.Parent ~= nil then
		table.insert(failures, "Destroy left the ghost part")
	end
	if Workspace:FindFirstChild("PlacementGhost") then
		table.insert(failures, "Destroy left a PlacementGhost in Workspace")
	end

	-- MoveId: starts at the placement, uses its object, ignores its own cells.
	local houseId: string? = nil
	for _, p in Placement.GetPlacements() do
		if p.objectId == "House" then
			houseId = p.id
		end
	end
	local m = Placement.Ghost.new({ MoveId = houseId })
	expect(m, "MoveId start", "Island1", 3, 3, 0, true, "ok")
	m:SetCell("Island1", 4, 4)
	expect(m, "MoveId overlapping its own cells", "Island1", 4, 4, 0, true, "ok")
	m:Destroy()

	-- ExtraCheck: its reason only on a cell the rules allow.
	local e = Placement.Ghost.new({
		ObjectId = "House",
		ExtraCheck = function(_area: string, _gx: number, _gz: number, _rot: number): (boolean, string?)
			return false, "cost"
		end,
	})
	e:SetCell("Island1", 6, 6)
	expect(e, "ExtraCheck on a free cell", "Island1", 6, 6, 0, false, "cost")
	e:SetCell("Island1", 0, 0)
	expect(e, "ExtraCheck on a cell outside the zone", "Island1", 0, 0, 0, false, "outside zone")
	e:Destroy()

	report("Ghost", failures)
end
