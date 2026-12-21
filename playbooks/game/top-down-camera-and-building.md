# Make a top-down camera and place buildings on a grid

> Each player gets a plot with a beach. The camera looks down at it: drag to pan, pinch or wheel to zoom. Players buy buildings for Coins, see a green/red ghost, place them with PLACE, and drag a building to move it. Buildings are saved.

**Use this when** the user asks for: "top-down camera", "drag to pan", "pinch zoom", "place buildings on a grid", "move a building", "ghost preview", "base builder", "city builder" (ไทย: "กล้องมุมบน", "ลากเลื่อนกล้อง", "ซูม", "วางอาคาร", "ย้ายอาคาร", "วางของบนกริด", "สร้างฐาน").
**Packages:** `Placement` (it also installs `Data` and `Pointer`), `Camera`, `Economy` and `Player`. `Net` and `Trove` are Core: always installed. The scripts stop with a clear message if one is missing.
**You will create:** a ModuleScript `ReplicatedStorage/GameShared/BuildCatalog`, a Script `ServerScriptService/TopDownBuilding` and a LocalScript `StarterPlayer/StarterPlayerScripts/TopDownBuildingUI`.

How it works (it runs in an empty Baseplate: the Script builds the plots by itself):

- **TopDownBuilding** (server) builds 4 plots. Each plot is a Placement area named `Main` with two zones: `Beach` (the first 3 rows) and `Land`. A House may stand only on Land, a Boat only on the Beach.
- The client never places anything. It asks with a `Net` remote. The server checks the request, the price in Coins, then calls `Placement.Place` or `Placement.Move`.
- **TopDownBuildingUI** (client) starts the camera rig, shows the build buttons, and a ghost from `Gaxia.Placement.Ghost`. The ghost runs the same rules as the server, so green means the server will accept it.
- Tap one of your buildings to select it. Drag it to move it: `FromPress` hands the drag to the ghost, so the camera does not pan.

## Step 1 — List what players can build

In **ReplicatedStorage**, insert a **Folder** named **GameShared** (skip if it exists). In it, insert a **ModuleScript** named **BuildCatalog** and paste:

```lua
-- ModuleScript: ReplicatedStorage/GameShared/BuildCatalog
-- Everything a player can build. The server reads prices from here; the client only shows them.
-- footprint: cells (width, depth). zone: the plot zone it must stand in. height: studs.
export type BuildItem = { id: string, name: string, price: number, footprint: Vector2, zone: string, height: number, color: Color3 }

local BuildCatalog = {}

BuildCatalog.CURRENCY = "Coins"

BuildCatalog.LIST = {
	{ id = "House", name = "House", price = 10, footprint = Vector2.new(2, 2), zone = "Land", height = 6, color = Color3.fromRGB(210, 120, 80) },
	{ id = "Boat", name = "Boat", price = 5, footprint = Vector2.new(1, 2), zone = "Beach", height = 2, color = Color3.fromRGB(80, 130, 220) },
} :: { BuildItem }

-- The same items by id: BuildCatalog.BY_ID.House
BuildCatalog.BY_ID = {} :: { [string]: BuildItem }
for _, item in BuildCatalog.LIST do
	BuildCatalog.BY_ID[item.id] = item
end

return BuildCatalog
```

What it does: one list for both sides. A cheater can change their own copy, but the server uses its own.

## Step 2 — Build the plots and check requests on the server

Create a **Script** in **ServerScriptService** named **TopDownBuilding**. Paste this whole block into it:

```lua
-- Script: ServerScriptService/TopDownBuilding
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")
local GaxiaServer = require(game:GetService("ServerStorage").__GaxPkgs_Server)
local Gaxia = require(game:GetService("ReplicatedStorage").__GaxPkgs)

assert(GaxiaServer.IsInstalled("Placement"), "TopDownBuilding needs the Placement package: install it (playbooks/start/01-install-packages.md)")
assert(GaxiaServer.IsInstalled("Economy"), "TopDownBuilding needs the Economy package: install it (playbooks/start/01-install-packages.md)")
assert(GaxiaServer.IsInstalled("Player"), "TopDownBuilding needs the Player package: install it (playbooks/start/01-install-packages.md)")

local BuildCatalog = require(ReplicatedStorage:WaitForChild("GameShared"):WaitForChild("BuildCatalog"))
local Net = Gaxia.Net
local PlacementRules = require(game:GetService("ReplicatedStorage").__GaxPkgs.Shared.PlacementRules) -- the same module as Gaxia.PlacementRules, with its types
local Data = GaxiaServer.Data
local Economy = GaxiaServer.Economy
local Placement = GaxiaServer.Placement
local PlayerService = GaxiaServer.Player -- the Gaxia "Player" package (Players above is Roblox's service)

local PLOT_COUNT = 4 -- set Max Players (Game Settings → Places) to this number
local AREA = "Main"
local CURRENCY = BuildCatalog.CURRENCY
local STARTER_COINS = 50
local CELL_SIZE = 4
local CELLS = Vector2.new(16, 12)
local BEACH_ROWS = 3
local ZONES: { [string]: { PlacementRules.Rect } } = {
	Beach = { { X = 0, Z = 0, W = CELLS.X, D = BEACH_ROWS } },
	Land = { { X = 0, Z = BEACH_ROWS, W = CELLS.X, D = CELLS.Y - BEACH_ROWS } },
}
local ZONE_COLORS: { [string]: Color3 } = { Beach = Color3.fromRGB(230, 210, 150), Land = Color3.fromRGB(110, 170, 90) }

type PlacementRecord = { id: string, objectId: string, gx: number, gz: number, rot: number, area: string }

-- Saved field: true once the player got their starting Coins.
Data.SetDefaults({ BuildStarterGiven = false })

-- Every object must be defined: Placement refuses ids it does not know ("unknown object").
for _, item in BuildCatalog.LIST do
	Placement.DefineObject(item.id, { Footprint = item.footprint, Zones = { item.zone } })
end

-- Plot `index` as a Placement area: its corner cell (0,0), size and zones.
local function plotArea(index: number): PlacementRules.Area
	local corner = Vector3.new(-170 + (index - 1) * 90, 0.5, 40)
	return { CFrame = CFrame.new(corner), Cells = CELLS, CellSize = CELL_SIZE, Zones = ZONES }
end

-- The floor of each plot: one part per zone rectangle, placed with the same rules the grid uses.
for index = 1, PLOT_COUNT do
	local area = plotArea(index)
	local model = Instance.new("Model")
	model.Name = `BuildPlot{index}`
	model.Parent = Workspace
	for zone, rects in ZONES do
		for _, r in rects do
			local part = Instance.new("Part")
			part.Name = zone
			part.Anchored = true
			part.Size = Vector3.new(r.W * CELL_SIZE, 1, r.D * CELL_SIZE)
			part.CFrame = PlacementRules.CellToWorld(area, r.X, r.Z, r.W, r.D, 0) * CFrame.new(0, -0.5, 0)
			part.Color = ZONE_COLORS[zone]
			part.Parent = model
		end
	end
end

local owners: { [number]: Player } = {} -- plot index → player
local plotOf: { [Player]: number } = {}
local folders: { [Player]: Folder } = {} -- each player's building parts
local troves: { [Player]: typeof(Gaxia.Trove.new()) } = {}

-- Where a placement's part stands: the footprint centre, raised by half the part's height.
local function buildingCFrame(player: Player, placement: PlacementRecord): CFrame?
	local area = Placement.GetAreas(player)[placement.area]
	local item = BuildCatalog.BY_ID[placement.objectId]
	if area == nil or item == nil then
		return nil
	end
	local fw, fd = PlacementRules.Footprint({ Footprint = item.footprint }, placement.rot)
	return PlacementRules.CellToWorld(area, placement.gx, placement.gz, fw, fd, placement.rot) * CFrame.new(0, item.height / 2, 0)
end

local function findBuilding(player: Player, id: string): BasePart?
	local folder = folders[player]
	local part = if folder then folder:FindFirstChild(id) else nil
	return if part and part:IsA("BasePart") then part else nil
end

-- One handler spawns live placements and rebuilds saved ones (Rebuild fires OnPlace for each).
Placement.OnPlace:Connect(function(player: Player, placement: PlacementRecord)
	local folder = folders[player]
	local item = BuildCatalog.BY_ID[placement.objectId]
	local cf = buildingCFrame(player, placement)
	if not folder or item == nil or cf == nil then
		return
	end
	local part = Instance.new("Part")
	part.Name = placement.id
	part.Anchored = true
	part.Size = Vector3.new(item.footprint.X * CELL_SIZE - 0.4, item.height, item.footprint.Y * CELL_SIZE - 0.4)
	part.CFrame = cf
	part.Color = item.color
	part:SetAttribute("PlacementId", placement.id) -- the client selects buildings by these two
	part:SetAttribute("OwnerUserId", player.UserId)
	part.Parent = folder
end)

Placement.OnMove:Connect(function(player: Player, placement: PlacementRecord, _previous: PlacementRecord)
	local part = findBuilding(player, placement.id)
	local cf = buildingCFrame(player, placement)
	if part and cf then
		part.CFrame = cf
	end
end)

Placement.OnRemove:Connect(function(player: Player, placement: PlacementRecord, _reason: string)
	local part = findBuilding(player, placement.id)
	if part then
		part:Destroy()
	end
end)

-- The client asks to build: (objectId, gx, gz, rot). Check the types, the cell, then the price.
Net.OnInvoke("BuildPlace", function(player: Player, objectId: any, gx: any, gz: any, rot: any): (boolean, string)
	if plotOf[player] == nil or not Data.IsLoaded(player) then
		return false, "Your plot is still loading"
	end
	if typeof(objectId) ~= "string" or typeof(gx) ~= "number" or typeof(gz) ~= "number" or typeof(rot) ~= "number" then
		return false, "Bad request"
	end
	local item = BuildCatalog.BY_ID[objectId]
	if item == nil then
		return false, "Unknown building"
	end
	-- CanPlace first, so a refused cell never costs Coins.
	local ok, reason = Placement.CanPlace(player, objectId, gx, gz, rot, AREA)
	if not ok then
		return false, `Can't build there: {reason}`
	end
	if not Economy.Spend(player, CURRENCY, item.price) then
		return false, `Not enough {CURRENCY}: it costs {item.price}`
	end
	local id, err = Placement.Place(player, objectId, gx, gz, rot, AREA)
	if id == nil then
		Economy.Add(player, CURRENCY, item.price) -- refused after all: give the Coins back
		return false, `Can't build there: {err}`
	end
	print(`[TopDownBuilding] {player.Name} built {objectId} {id} at {gx},{gz} rot {rot}`)
	return true, `Built a {item.name}!`
end, { rate = 4, burst = 8 })

-- The client asks to move one of its buildings: (id, gx, gz, rot). Move keeps the id and checks the cell.
Net.OnInvoke("BuildMove", function(player: Player, id: any, gx: any, gz: any, rot: any): (boolean, string)
	if plotOf[player] == nil or not Data.IsLoaded(player) then
		return false, "Your plot is still loading"
	end
	if typeof(id) ~= "string" or typeof(gx) ~= "number" or typeof(gz) ~= "number" or typeof(rot) ~= "number" then
		return false, "Bad request"
	end
	local ok, reason = Placement.Move(player, id, gx, gz, rot, AREA)
	if not ok then
		return false, `Can't move there: {reason}`
	end
	print(`[TopDownBuilding] {player.Name} moved {id} to {gx},{gz} rot {rot}`)
	return true, "Moved!"
end, { rate = 4, burst = 8 })

-- Coins on the leaderboard: copy every change.
Economy.OnTransaction:Connect(function(player: Player, currency: string, _delta: number, newBalance: number)
	if currency == CURRENCY then
		PlayerService.SetLeaderstat(player, CURRENCY, newBalance)
	end
end)

local function onPlayerAdded(player: Player)
	if Data.WaitFor(player, 120) == nil or player.Parent == nil then
		return -- data did not load, or they left while it loaded
	end
	local index: number? = nil
	for i = 1, PLOT_COUNT do
		if not owners[i] then
			index = i
			break
		end
	end
	if index == nil then
		warn(`[TopDownBuilding] no free plot for {player.Name}: raise PLOT_COUNT or lower Max Players`)
		return
	end
	owners[index] = player
	plotOf[player] = index
	local trove = Gaxia.Trove.new()
	troves[player] = trove
	local folder = Instance.new("Folder")
	folder.Name = `Buildings_{player.UserId}`
	folder.Parent = Workspace
	trove:Add(folder)
	folders[player] = folder
	PlayerService.SetupLeaderstats(player, { [CURRENCY] = Economy.Get(player, CURRENCY) })
	if Data.Get(player, "BuildStarterGiven") ~= true then
		Economy.Add(player, CURRENCY, STARTER_COINS)
		Data.Set(player, "BuildStarterGiven", true)
	end
	-- The first AssignArea fires nothing: Rebuild spawns the saved buildings and fills the client view.
	Placement.AssignArea(player, AREA, plotArea(index))
	local rebuilt = Placement.Rebuild(player)
	print(`[TopDownBuilding] {player.Name} got plot {index} ({rebuilt} buildings rebuilt)`)
end

Players.PlayerAdded:Connect(onPlayerAdded)
Players.PlayerRemoving:Connect(function(player: Player)
	local trove = troves[player]
	if trove then
		trove:Destroy() -- removes the building parts
		troves[player] = nil
	end
	local index = plotOf[player]
	if index then
		owners[index] = nil
		plotOf[player] = nil
	end
	folders[player] = nil
end)
for _, player in Players:GetPlayers() do
	task.spawn(onPlayerAdded, player)
end

print("[TopDownBuilding] ready")
```

What it does: it builds 4 plots, gives each player one when their data loads, and rebuilds their buildings. `BuildPlace` and `BuildMove` check every value the client sends.
Placement saves the placements in the player's data. The game only spawns, moves and removes the parts.

## Step 3 — Camera, ghost and PLACE/CANCEL bar on the client

Create a **LocalScript** in **StarterPlayer → StarterPlayerScripts** named **TopDownBuildingUI**:

```lua
-- LocalScript: StarterPlayer/StarterPlayerScripts/TopDownBuildingUI
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")
local Gaxia = require(game:GetService("ReplicatedStorage").__GaxPkgs)

assert(Gaxia.IsInstalled("Camera"), "TopDownBuildingUI needs the Camera package: install it (playbooks/start/01-install-packages.md)")
assert(Gaxia.IsInstalled("Pointer"), "TopDownBuildingUI needs the Pointer package: install it (playbooks/start/01-install-packages.md)")
assert(Gaxia.IsInstalled("PlacementRules"), "TopDownBuildingUI needs the Placement package: install it (playbooks/start/01-install-packages.md)")

local BuildCatalog = require(ReplicatedStorage:WaitForChild("GameShared"):WaitForChild("BuildCatalog"))
local Camera = Gaxia.Camera
local Net = Gaxia.Net
local Placement = Gaxia.Placement
local Pointer = Gaxia.Pointer
local player = Players.LocalPlayer
local AREA = "Main"
local GRABBER = "SelectedBuilding" -- the Pointer grabber that takes a press on the selected building

-- Wait until the server gives us our plot (it loads our data first).
local deadline = os.clock() + 60
while Placement.GetAreas()[AREA] == nil do
	if os.clock() > deadline then
		warn("[TopDownBuildingUI] no plot after 60 seconds: is the TopDownBuilding Script running?")
		return
	end
	task.wait(0.2)
end

-- Camera: look down at the whole plot. ViewWidth shows the same width on phones and tablets.
local area = Placement.GetAreas()[AREA]
local size = Vector3.new(area.Cells.X * area.CellSize, 0, area.Cells.Y * area.CellSize)
local centre = (area.CFrame * CFrame.new(size / 2)).Position
Camera.StartRig({
	Pitch = 55,
	Yaw = 0,
	Focus = centre,
	Bounds = { Min = centre - size / 2, Max = centre + size / 2 },
	ViewWidth = size.X + 8,
	Zoom = { Min = 0.5, Max = 1.5, Start = 1 },
})

local screenGui = Instance.new("ScreenGui")
screenGui.Name = "TopDownBuildingGui"
screenGui.ResetOnSpawn = false
screenGui.Parent = player:WaitForChild("PlayerGui")

local status = Instance.new("TextLabel")
status.Size = UDim2.new(0.6, 0, 0, 36)
status.Position = UDim2.new(0.2, 0, 0, 10)
status.TextScaled = true
status.Text = "Pick a building, or tap one of yours"
status.Parent = screenGui

local function makeRow(position: UDim2): Frame
	local row = Instance.new("Frame")
	row.AutomaticSize = Enum.AutomaticSize.XY
	row.BackgroundTransparency = 1
	row.Position = position
	row.Parent = screenGui
	local layout = Instance.new("UIListLayout")
	layout.FillDirection = Enum.FillDirection.Horizontal
	layout.Padding = UDim.new(0, 8)
	layout.Parent = row
	return row
end

local function makeButton(text: string, parent: Instance): TextButton
	local button = Instance.new("TextButton")
	button.Size = UDim2.fromOffset(140, 50)
	button.TextScaled = true
	button.Text = text
	button.Parent = parent
	return button
end

local buildRow = makeRow(UDim2.new(0, 20, 1, -70))
local bar = makeRow(UDim2.new(0.5, -218, 1, -140)) -- shown only while a ghost is out
bar.Visible = false
local rotateButton = makeButton("ROTATE", bar)
local placeButton = makeButton("PLACE", bar)
local cancelButton = makeButton("CANCEL", bar)

local highlight = Instance.new("Highlight") -- outlines the selected building
highlight.FillTransparency = 1
highlight.Enabled = false -- with no Adornee a Highlight outlines its Parent (here the whole Workspace)
highlight.Parent = Workspace

type Ghost = typeof(Placement.Ghost.new({}))
local ghost: Ghost? = nil
local buildingId: string? = nil -- the object being built
local movingId: string? = nil -- the placement being moved
local selected: BasePart? = nil
-- The cell the player chose (a tap, the end of a drag). The ghost also follows the mouse while it
-- hovers, so on PC it moves on the way to PLACE: PLACE puts it back on this cell first.
local chosenArea, chosenX, chosenZ = AREA, 0, 0
local busy = false -- true while waiting for the server

local function coins(): number
	local stats = player:FindFirstChild("leaderstats")
	local value = if stats then stats:FindFirstChild(BuildCatalog.CURRENCY) else nil
	return if value and value:IsA("IntValue") then value.Value else 0
end

-- One of our buildings under a screen position, or nil.
local function buildingAt(pos: Vector2): BasePart?
	local hit = Pointer.Raycast(pos)
	local part = if hit then hit.Instance else nil
	if part and part:IsA("BasePart") and part:GetAttribute("OwnerUserId") == player.UserId and typeof(part:GetAttribute("PlacementId")) == "string" then
		return part
	end
	return nil
end

local function selectBuilding(part: BasePart?)
	selected = part
	highlight.Adornee = part
	highlight.Enabled = part ~= nil
	if part then
		status.Text = "Drag the building to move it"
	end
end

local function showGhostState(valid: boolean, reason: string)
	if valid then
		status.Text = if movingId then "Tap PLACE to move it here" else "Tap PLACE to build here"
	else
		status.Text = `Can't go here: {reason}`
	end
end

local function rememberCell()
	local current = ghost
	if current then
		local area, gx, gz = current:Get()
		chosenArea, chosenX, chosenZ = area, gx, gz
	end
end

local function stopGhost()
	local current = ghost
	if current then
		current:Destroy()
	end
	ghost, buildingId, movingId = nil, nil, nil
	bar.Visible = false
end

local function useGhost(newGhost: Ghost)
	ghost = newGhost
	newGhost.Changed:Connect(function(_area: string, _gx: number, _gz: number, _rot: number, valid: boolean, reason: string)
		showGhostState(valid, reason)
	end)
	local _area, _gx, _gz, _rot, valid, reason = newGhost:Get()
	showGhostState(valid, reason)
	rememberCell()
	bar.Visible = true
end

-- One button per building. Only one ghost at a time: stopGhost removes the old one first.
for _, item in BuildCatalog.LIST do
	local button = makeButton(`{item.name} ({item.price})`, buildRow)
	button.Activated:Connect(function()
		stopGhost()
		selectBuilding(nil)
		buildingId = item.id
		useGhost(Placement.Ghost.new({
			ObjectId = item.id,
			-- The game's own rule, shown in the ghost before the server checks it again.
			ExtraCheck = function(_area: string, _gx: number, _gz: number, _rot: number): (boolean, string?)
				if coins() < item.price then
					return false, `not enough {BuildCatalog.CURRENCY}`
				end
				return true, nil
			end,
		}))
	end)
end

-- A tap with no ghost selects one of our buildings (or clears the selection).
-- With a ghost, the tap chose a cell: remember it after the ghost moved there (task.defer).
Pointer.Tap:Connect(function(pos: Vector2, _owner: string?)
	if ghost == nil then
		selectBuilding(buildingAt(pos))
	else
		task.defer(rememberCell)
	end
end)

-- The end of a drag of the ghost also chooses its cell.
Pointer.DragEnd:Connect(function(_pos: Vector2, owner: string?)
	if owner == "PlacementGhost" and ghost ~= nil then
		task.defer(rememberCell)
	end
end)

-- A press on the selected building is ours, so the camera does not pan.
Pointer.AddGrabber(GRABBER, function(pos: Vector2): boolean
	return ghost == nil and selected ~= nil and buildingAt(pos) == selected
end)

-- Dragging the selected building starts a move ghost that takes over this same drag.
Pointer.DragStart:Connect(function(_pos: Vector2, owner: string?)
	local part = selected
	if owner ~= GRABBER or part == nil then
		return
	end
	local id = part:GetAttribute("PlacementId")
	if typeof(id) ~= "string" then
		return
	end
	selectBuilding(nil)
	movingId = id
	useGhost(Placement.Ghost.new({ MoveId = id, FromPress = true }))
end)

rotateButton.Activated:Connect(function()
	local current = ghost
	if current then
		current:SetCell(chosenArea, chosenX, chosenZ) -- back from where the mouse took it
		current:Rotate()
	end
end)

cancelButton.Activated:Connect(function()
	stopGhost()
	status.Text = "Cancelled"
end)

-- PLACE sends only the cell and rotation. The server checks the cell and the price again.
placeButton.Activated:Connect(function()
	local current = ghost
	if current == nil or busy then
		return
	end
	current:SetCell(chosenArea, chosenX, chosenZ) -- the chosen cell, not where the mouse passed last
	local _area, gx, gz, rot, valid, reason = current:Get()
	if not valid then
		status.Text = `Can't go here: {reason}`
		return
	end
	busy = true
	local remote = if movingId then "BuildMove" else "BuildPlace"
	local called, ok, message = pcall(Net.InvokeServer, remote, movingId or buildingId, gx, gz, rot)
	busy = false
	if not called or ok == nil then
		ok, message = false, "No answer, try again" -- the call failed, or the server dropped it (too many requests)
	end
	print(`[TopDownBuildingUI] {remote} at {gx},{gz} rot {rot}: {tostring(ok)} {tostring(message)}`)
	status.Text = tostring(message)
	if ok == true and ghost == current then
		stopGhost()
	end
end)

print("[TopDownBuildingUI] ready")
```

What it does: the rig pans on drags nobody owns and zooms on pinch and wheel. A press on the ghost or on the selected building is owned, so it moves the building instead.

## Check that it works

1. Press **Play** in Studio. Output shows `[TopDownBuilding] ready`, `[TopDownBuildingUI] ready`, and no red errors.
2. Output shows `[TopDownBuilding] <YourName> got plot 1 (0 buildings rebuilt)`. The camera looks down at a plot: a sand strip (Beach) and grass (Land). The player list shows **Coins** 50.
3. Click **House (10)**. A green box follows the mouse over the grass. Over the sand it turns red: the top says `Can't go here: outside zone`.
4. Click the grass to drop the ghost there, click **ROTATE** (the box turns on that cell), then click **PLACE**. Output shows `[TopDownBuilding] <YourName> built House p_1 at <x>,<z> rot <r>`. An orange block appears and Coins go to 40.
5. Click **Boat (5)** and place it on the sand. Try it on the grass first: red, `outside zone`. Try it over the House: red, `overlap`.
6. Click the House: it gets an outline. Drag it and let go: a ghost moves with the mouse, the camera stays still, and the ghost stays where you let go. Click **PLACE**: Output shows `[TopDownBuilding] <YourName> moved p_1 to <x>,<z> rot <r>`, with the same id `p_1`.
7. Drag empty ground: the camera pans and stops at the plot's edge. Turn the mouse wheel: it zooms. (Phone: **Test → Device** emulator, then pinch.)
8. Build until you have under 10 Coins. The House ghost is red with `not enough Coins`.
9. Stop, then press **Play** again. With **Enable Studio Access to API Services** on ([player-data](player-data.md)), Output shows `(N buildings rebuilt)` and the buildings stand where you left them.

## Common mistakes

| Wrong | Right | Why |
|---|---|---|
| The client sends a price, or places the part itself | The client sends `(id, gx, gz, rot)`; the server checks and calls `Placement.Place` / `Placement.Move` | A cheater can send anything. |
| `Economy.Spend` before `Placement.CanPlace` | `CanPlace`, then `Spend`, then `Place` (refund if it fails) | A refused cell must not cost Coins. |
| Expecting `AssignArea` to spawn saved buildings | Call `Placement.Rebuild` once after the areas are assigned | Before the player's first `Rebuild`, `AssignArea` fires nothing. After it (or for an area given back after `RemoveArea`) `AssignArea` fires `OnPlace` for that area's saved placements. |
| Calling `Rebuild` again to refresh | Call it once per join; spawn new areas with `AssignArea` | Every `Rebuild` fires `OnPlace` again for every placement: clear old models first or skip ids you already spawned. |
| Expecting a drag inside the plot to pan while a ghost is out (PC) | Start the drag outside the plot, or `stopGhost` first | On PC the ghost follows the mouse, so a press inside the plot lands on the ghost and the ghost owns it. |
| `Rebuild` before `AssignArea` / `AssignPlot` | Assign the area first | Rebuild replays only placements in assigned areas: before that it replays nothing. |
| `Remove` then `Place` to move a building | `Placement.Move` | Move keeps the id, saves once, and changes nothing on a bad cell. |
| An object id never passed to `DefineObject` | `DefineObject` every id at the top of the Script | `CanPlace` refuses it with `unknown object`. |
| Two ghosts at once | Destroy the old ghost first (`stopGhost`) | Every ghost uses the same `PlacementGhost` grabber: run one at a time. |
| A `Model` ghost whose pivot is at its middle | Put the model's pivot at its base | The ghost puts the pivot on the ground, so the model would sink. |
| Pointer settings in a server `Config` | `Gaxia.Pointer.Configure({ DragPixels = 10 })` on the client | Clients cannot read `ServerStorage`. |

## Change it

- To add a building: add a line to `BuildCatalog.LIST` with a new `id`. Its `zone` must be a key of `ZONES`.
- To let an object stand anywhere on the plot: leave out `Zones` in the `DefineObject` line for it.
- To turn a plot: give `plotArea` a yawed corner, for example `CFrame.new(corner) * CFrame.Angles(0, math.pi, 0)`. Placement, the ghost and the floor follow the yaw. The camera `Bounds` above are for an unturned plot.
- To change tap and drag limits: call `Gaxia.Pointer.Configure({ DragPixels = 14, TapSeconds = 0.25 })` before `StartRig`.
- On PC the ghost follows the mouse while it hovers; only a click or the end of a drag chooses the cell that **PLACE** uses. Because the ghost is always under the mouse, a press inside the plot grabs the ghost: while a ghost is out, the camera pans only from a drag that starts outside the plot. To confirm with a key instead: bind a key with `Gaxia.Input.Bind` that does what `placeButton.Activated` does.
- To give a building back: call `Placement.Remove(player, id)` on the server, then refund. The `OnRemove` handler removes the part.

## See also

- [API: Placement](../api/Placement.md) · [API: Pointer](../api/Pointer.md) · [API: Camera](../api/Camera.md) · [API: Economy](../api/Economy.md) · [API: Player](../api/Player.md)
- [Tycoon](tycoon.md) · [Coins and leaderstats](currency-and-leaderstats.md) · [Player data](player-data.md) · [Client ↔ server](../start/04-client-server-communication.md)
