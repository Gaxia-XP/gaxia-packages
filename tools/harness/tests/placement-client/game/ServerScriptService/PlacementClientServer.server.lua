-- (placement-client) Server side: gives Player1 a yawed "Main" area with a Beach zone and an
-- "Island1" area with Inner/Ring zones, defines Boat/House/Deco, places a few, then writes what
-- the client must agree with into the test-only state container "PlacementClientTest":
--   Areas      — each area's 12 CFrame components, cells and cell size
--   Placements — GetPlacements
--   Agree      — CanPlace for every cell of both areas, each object, rot 0 and 90 ("obj|area|gx|gz|rot" → reason)
-- When the client fires the remote "PlacementClientTestNext", it places one more Deco (for Changed).
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local GaxiaServer = require(game:GetService("ServerStorage").__GaxPkgs_Server)
local Gaxia = require(ReplicatedStorage.__GaxPkgs)
local Placement = GaxiaServer.Placement
local Data = GaxiaServer.Data
local State = Gaxia.State

local OBJECTS = { "Boat", "House", "Deco" }
local ROTS = { 0, 90 }

local nextRemote = Instance.new("RemoteEvent")
nextRemote.Name = "PlacementClientTestNext"
nextRemote.Parent = ReplicatedStorage

Placement.DefineObject("Boat", { Footprint = Vector2.new(2, 1), Areas = { "Main" }, Zones = { "Beach" } })
Placement.DefineObject("House", { Footprint = Vector2.new(2, 2), Areas = { "Island1" }, Zones = { "Inner" } })
Placement.DefineObject("Deco", { Footprint = Vector2.new(1, 1) })

local function setup(player: Player): ()
	Data.WaitFor(player)
	Placement.AssignArea(player, "Main", {
		CFrame = CFrame.new(10, 0, 20) * CFrame.Angles(0, math.rad(90), 0),
		Cells = Vector2.new(8, 6),
		CellSize = 4,
		Zones = { Beach = { { X = 0, Z = 0, W = 8, D = 2 } } },
	})
	Placement.AssignArea(player, "Island1", {
		CFrame = CFrame.new(100, 5, 0) * CFrame.Angles(0, math.rad(30), 0),
		Cells = Vector2.new(10, 10),
		CellSize = 2,
		Zones = {
			Inner = { { X = 2, Z = 2, W = 6, D = 6 } },
			Ring = {
				{ X = 0, Z = 0, W = 10, D = 2 },
				{ X = 0, Z = 8, W = 10, D = 2 },
				{ X = 0, Z = 2, W = 2, D = 6 },
				{ X = 8, Z = 2, W = 2, D = 6 },
			},
		},
	})
	assert(Placement.Place(player, "Boat", 0, 0, 0, "Main"), "place Boat")
	assert(Placement.Place(player, "Deco", 4, 4, 0, "Main"), "place Deco Main")
	assert(Placement.Place(player, "House", 3, 3, 0, "Island1"), "place House")
	assert(Placement.Place(player, "Deco", 0, 0, 0, "Island1"), "place Deco Island1")
	assert(Placement.Place(player, "Boat", 3, 0, 90, "Main"), "place rotated Boat")

	local areas: { [string]: any } = {}
	for name, area in Placement.GetAreas(player) do
		areas[name] = { cf = { area.CFrame:GetComponents() }, cells = { area.Cells.X, area.Cells.Y }, size = area.CellSize }
	end
	local agree: { [string]: string } = {}
	local count = 0
	for name, area in Placement.GetAreas(player) do
		for gx = 0, area.Cells.X - 1 do
			for gz = 0, area.Cells.Y - 1 do
				for _, objectId in OBJECTS do
					for _, rot in ROTS do
						local _, reason = Placement.CanPlace(player, objectId, gx, gz, rot, name)
						agree[`{objectId}|{name}|{gx}|{gz}|{rot}`] = reason
						count += 1
					end
				end
			end
		end
	end
	local test = State.Create("PlacementClientTest")
	test:SetTable("Areas", areas)
	test:SetTable("Placements", Placement.GetPlacements(player))
	test:SetTable("Agree", agree)
	test:Set("AgreeCount", count)
end

nextRemote.OnServerEvent:Connect(function(player: Player)
	Placement.Place(player, "Deco", 7, 5, 0, "Main")
end)

Players.PlayerAdded:Connect(setup)
for _, player in Players:GetPlayers() do
	task.spawn(setup, player)
end
