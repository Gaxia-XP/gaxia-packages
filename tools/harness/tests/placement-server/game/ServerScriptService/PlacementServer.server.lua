-- (placement-server) Prints "[PlacementServer] ok" when every check passed, or one
-- "[PlacementServer] FAIL: <case>" line per failure.
local Players = game:GetService("Players")
local GaxiaServer = require(game:GetService("ServerStorage").__GaxPkgs_Server)
local Gaxia = require(game:GetService("ReplicatedStorage").__GaxPkgs)
local Placement = GaxiaServer.Placement
local Data = GaxiaServer.Data
local State = Gaxia.State

local failures: { string } = {}
local function check(ok: boolean, what: string): ()
	if not ok then
		table.insert(failures, what)
	end
end

-- Count every Data.Set (PlacementService calls DataManager.Set, the same table as GaxiaServer.Data).
local setCalls = 0
local realSet = Data.Set
Data.Set = function(player: Player, key: string, value: any): boolean
	setCalls += 1
	return realSet(player, key, value)
end

local placed: { any } = {}
local removed: { { p: any, reason: string } } = {}
local moved: { { new: any, old: any } } = {}
Placement.OnPlace:Connect(function(_player: Player, p: any)
	table.insert(placed, p)
end)
Placement.OnRemove:Connect(function(_player: Player, p: any, reason: string)
	table.insert(removed, { p = p, reason = reason })
end)
Placement.OnMove:Connect(function(_player: Player, new: any, old: any)
	table.insert(moved, { new = new, old = old })
end)

Placement.DefineObject("House", { Footprint = Vector2.new(2, 2) })

local function key(p: any): string
	return `{p.id}|{p.objectId}|{p.gx}|{p.gz}|{p.rot}|{p.area}`
end
local function sameList(a: { any }?, b: { any }?): boolean
	if a == nil or b == nil or #a ~= #b then
		return false
	end
	local seen: { [string]: number } = {}
	for _, p in a do
		seen[key(p)] = (seen[key(p)] or 0) + 1
	end
	for _, p in b do
		local k = key(p)
		if not seen[k] then
			return false
		end
		seen[k] -= 1
	end
	return true
end
local function find(list: { any }, id: string): any
	for _, p in list do
		if p.id == id then
			return p
		end
	end
	return nil
end
local function snapshot(t: any): string
	local parts: { string } = {}
	for id, rec in t do
		if typeof(rec) == "table" then
			table.insert(parts, `{id}={rec.objectId},{rec.gx},{rec.gz},{rec.rot},{rec.area}`)
		else
			table.insert(parts, `{id}={rec}`)
		end
	end
	table.sort(parts)
	return table.concat(parts, ";")
end

local containerName = ""
local function containerMatches(player: Player, step: string): ()
	local state = State.Get(containerName)
	check(state ~= nil, `{step}: container {containerName} missing`)
	if state then
		local got = state:GetTable("Placements")
		check(sameList(got, Placement.GetPlacements(player)), `{step}: container Placements differ from GetPlacements`)
	end
end

local function run(player: Player): ()
	Data.WaitFor(player)
	containerName = `Placement_{player.UserId}`

	-- 1. An old save without `area`, then AssignPlot + Rebuild: OnPlace once, as Main.
	Data.Set(player, "Placements", { __seq = 1, p_1 = { objectId = "House", gx = 0, gz = 0, rot = 0 } })
	local origin = Vector3.new(10, 0, 20)
	Placement.AssignPlot(player, { Origin = origin, Cells = Vector2.new(8, 8), CellSize = 4 })
	check(#placed == 0, `AssignPlot (first assignment) fired OnPlace {#placed} times`)
	local n = Placement.Rebuild(player)
	check(n == 1 and #placed == 1, `Rebuild returned {n}, OnPlace fired {#placed} times`)
	check(placed[1] ~= nil and placed[1].area == "Main" and placed[1].id == "p_1", "old save placement is p_1 in Main")
	-- Assigning Main again after Rebuild (a resize) must not fire OnPlace again.
	Placement.AssignPlot(player, { Origin = origin, Cells = Vector2.new(8, 8), CellSize = 4 })
	check(#placed == 1, `AssignPlot of an assigned name after Rebuild fired OnPlace {#placed - 1} more times`)
	local plot = Placement.GetPlot(player)
	check(plot ~= nil and (plot.Origin - origin).Magnitude < 1e-4, "GetPlot Origin equals the plot Origin")
	check(plot ~= nil and plot.Cells == Vector2.new(8, 8) and plot.CellSize == 4, "GetPlot Cells and CellSize")
	check(Placement.GetAreas(player).Main ~= nil, "GetAreas has Main")
	containerMatches(player, "after AssignPlot")
	local state = State.Get(containerName)
	local areasT = state and state:GetTable("Areas")
	check(areasT ~= nil and areasT.Main ~= nil and #areasT.Main.cf == 12 and areasT.Main.cf[1] == 10 and areasT.Main.cf[3] == 20,
		"container Areas.Main.cf is the 12 CFrame numbers")
	check(areasT ~= nil and areasT.Main ~= nil and areasT.Main.cells[1] == 8 and areasT.Main.cells[2] == 8 and areasT.Main.size == 4,
		"container Areas.Main cells and size")
	local objState = State.Get("Placement__Objects")
	local objs = objState and objState:GetTable("Objects")
	check(objs ~= nil and objs.House ~= nil, "Placement__Objects has House")

	-- old-argument CanPlace still works
	local okOld, whyOld = Placement.CanPlace(player, "House", 0, 0)
	check(not okOld and whyOld == "overlap", `old-argument CanPlace on p_1 gave {okOld}, {whyOld}`)

	-- 2. Move keeps the id and fires OnMove once with the previous cell.
	local setsAtMove = setCalls
	local ok, err = Placement.Move(player, "p_1", 3, 3)
	check(ok == true and err == nil, `Move p_1 → (3,3) gave {ok}, {err}`)
	check(setCalls == setsAtMove + 1, `Move saved {setCalls - setsAtMove} times (want once; the counter sees the service's saves)`)
	check(#moved == 1, `OnMove fired {#moved} times`)
	check(moved[1] ~= nil and moved[1].new.id == "p_1" and moved[1].new.gx == 3 and moved[1].new.gz == 3, "OnMove new is p_1 at (3,3)")
	check(moved[1] ~= nil and moved[1].old.id == "p_1" and moved[1].old.gx == 0 and moved[1].old.gz == 0, "OnMove previous is (0,0)")
	local p1 = find(Placement.GetPlacements(player), "p_1")
	check(p1 ~= nil and p1.gx == 3 and p1.gz == 3 and p1.area == "Main", "GetPlacements shows p_1 at (3,3)")
	containerMatches(player, "after Move")

	-- 3. A move into another placement's cells changes nothing.
	local id2 = Placement.Place(player, "House", 0, 0)
	check(id2 == "p_2", `Place gave {id2}`)
	local before = snapshot(Data.Get(player, "Placements"))
	local setsBefore = setCalls
	local ok3, err3 = Placement.Move(player, "p_2", 4, 4)
	check(ok3 == false and err3 == "overlap", `overlapping Move gave {ok3}, {err3}`)
	check(setCalls == setsBefore, `failed Move called Data.Set {setCalls - setsBefore} times`)
	check(snapshot(Data.Get(player, "Placements")) == before, "failed Move changed the saved data")
	check(#moved == 1, "failed Move fired OnMove")
	local p2 = find(Placement.GetPlacements(player), "p_2")
	check(p2 ~= nil and p2.gx == 0 and p2.gz == 0, "p_2 still at (0,0)")
	containerMatches(player, "after failed Move")

	-- 4. Unknown id.
	local ok4, err4 = Placement.Move(player, "p_9", 1, 1)
	check(ok4 == false and err4 == "unknown id", `Move p_9 gave {ok4}, {err4}`)

	-- 5. A second area: place, remove the area (hidden, still saved), assign it again (fired again).
	Placement.AssignArea(player, "Island2", { CFrame = CFrame.new(500, 0, 0), Cells = Vector2.new(6, 6), CellSize = 4 })
	containerMatches(player, "after AssignArea Island2")
	local placedBefore = #placed
	local id3 = Placement.Place(player, "House", 1, 1, 0, "Island2")
	check(id3 == "p_3" and #placed == placedBefore + 1 and placed[#placed].area == "Island2", `Place in Island2 gave {id3}`)
	containerMatches(player, "after Place in Island2")
	local removedBefore = #removed
	Placement.RemoveArea(player, "Island2")
	check(#removed == removedBefore + 1, `RemoveArea fired OnRemove {#removed - removedBefore} times`)
	check(removed[#removed] ~= nil and removed[#removed].p.id == "p_3" and removed[#removed].reason == "area", "RemoveArea OnRemove is p_3 with \"area\"")
	check(find(Placement.GetPlacements(player), "p_3") == nil, "GetPlacements still lists hidden p_3")
	check(Placement.GetAreas(player).Island2 == nil, "GetAreas still has Island2")
	local saved = Data.Get(player, "Placements")
	check(saved.p_3 ~= nil and saved.p_3.area == "Island2", "hidden p_3 is no longer saved")
	containerMatches(player, "after RemoveArea")
	placedBefore = #placed
	Placement.AssignArea(player, "Island2", { CFrame = CFrame.new(500, 0, 0), Cells = Vector2.new(6, 6), CellSize = 4 })
	check(#placed == placedBefore + 1 and placed[#placed].id == "p_3", `AssignArea again fired OnPlace {#placed - placedBefore} times`)
	check(find(Placement.GetPlacements(player), "p_3") ~= nil, "GetPlacements lists p_3 again")
	containerMatches(player, "after AssignArea again")

	-- 6. Remove fires OnRemove with "removed".
	removedBefore = #removed
	check(Placement.Remove(player, "p_1") == true, "Remove p_1 returned false")
	check(#removed == removedBefore + 1 and removed[#removed].p.id == "p_1" and removed[#removed].reason == "removed",
		"Remove fires OnRemove(p_1, \"removed\")")
	containerMatches(player, "after Remove")
end

local function report(): ()
	if #failures == 0 then
		print("[PlacementServer] ok")
	else
		for _, f in failures do
			print(`[PlacementServer] FAIL: {f}`)
		end
	end
end

-- R1, first visit: save two placements, then leave so they are in the DataStore.
local function rejoinFirstVisit(player: Player): ()
	Data.WaitFor(player)
	Data.Set(player, "Placements", {
		__seq = 2,
		p_1 = { objectId = "House", gx = 0, gz = 0, rot = 0 },
		p_2 = { objectId = "House", gx = 4, gz = 4, rot = 0 },
		p_3 = { objectId = "House", gx = 0, gz = 0, rot = 0, area = "IslandB" },
		p_4 = { objectId = "House", gx = 2, gz = 2, rot = 0, area = "IslandB" },
	})
end

-- R1, second visit: the old order (AssignPlot in PlayerAdded, before the data loads; Rebuild after
-- Data.WaitFor). Rebuild must write the container, or the client would see no placements.
-- R6: IslandB (sold last session, so its p_3 and p_4 are hidden) is bought again after Rebuild:
-- AssignArea fires OnPlace once for each of its placements and for nothing else.
local function rejoinSecondVisit(player: Player): ()
	check(not Data.IsLoaded(player), "R1's data was already loaded at PlayerAdded (the case is not tested)")
	local fired = 0
	local conn = Placement.OnPlace:Connect(function(who: Player, _p: any)
		if who == player then
			fired += 1
		end
	end)
	Placement.AssignPlot(player, { Origin = Vector3.zero, Cells = Vector2.new(8, 8), CellSize = 4 })
	task.spawn(function()
		Data.WaitFor(player)
		local n = Placement.Rebuild(player)
		conn:Disconnect()
		check(n == 2 and fired == 2, `R1 Rebuild returned {n}, OnPlace fired {fired} times (want 2)`)
		local state = State.Get(`Placement_{player.UserId}`)
		local got = state and state:GetTable("Placements")
		check(got ~= nil and #got == 2 and sameList(got, Placement.GetPlacements(player)),
			`R1 container Placements after Rebuild has {got and #got} entries, want GetPlacements (2)`)
		local ids: { string } = {}
		local conn2 = Placement.OnPlace:Connect(function(who: Player, p: any)
			if who == player then
				table.insert(ids, p.id)
			end
		end)
		Placement.AssignArea(player, "IslandB", { CFrame = CFrame.new(500, 0, 0), Cells = Vector2.new(6, 6), CellSize = 4 })
		conn2:Disconnect()
		table.sort(ids)
		check(table.concat(ids, ",") == "p_3,p_4",
			`R6 AssignArea IslandB after Rebuild fired OnPlace for [{table.concat(ids, ",")}], want [p_3,p_4]`)
		report()
	end)
end

local visits: { [string]: number } = {}
Players.PlayerAdded:Connect(function(player: Player)
	if player.Name == "R1" then
		visits.R1 = (visits.R1 or 0) + 1
		if visits.R1 == 1 then
			task.spawn(rejoinFirstVisit, player)
		else
			rejoinSecondVisit(player)
		end
		return
	end
	task.spawn(run, player)
end)

Players.PlayerRemoving:Connect(function(player: Player)
	if player.Name ~= "P1" then
		return
	end
	task.delay(1, function()
		check(containerName ~= "" and State.Get(containerName) == nil, "container still exists after the player left")
		-- Calls on a departed player change nothing and re-create no container.
		Placement.AssignPlot(player, { Origin = Vector3.zero, Cells = Vector2.new(8, 8), CellSize = 4 })
		check(State.Get(containerName) == nil, "AssignPlot after the player left re-created the container")
		check(Placement.Remove(player, "p_2") == false, "Remove after the player left returned true")
		check(State.Get(containerName) == nil, "Remove after the player left re-created the container")
		check(Placement.GetAreas(player).Main == nil, "AssignPlot after the player left stored an area")
	end)
end)
