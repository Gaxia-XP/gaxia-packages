-- (placement-rules) Prints "[Rules] ok" when every check passed, or one "[Rules] FAIL: <case>" per failure.
local Rules = require(game:GetService("ReplicatedStorage").__GaxPkgs.Shared.PlacementRules)

local failures: { string } = {}
local function check(ok: boolean, what: string): ()
	if not ok then
		table.insert(failures, what)
	end
end

local function reason(state: any, objectId: string, area: string, gx: number, gz: number, rot: number, ignoreId: string?): string
	local ok, why = Rules.Check(state, objectId, area, gx, gz, rot, ignoreId)
	if ok and why ~= "ok" then
		return "ok-but-" .. why
	end
	return why
end

local mainCf = CFrame.new(0, 0, 0)
local state: any = {
	areas = {
		Main = {
			CFrame = mainCf, Cells = Vector2.new(40, 40), CellSize = 4,
			Zones = { Beach = { { X = 0, Z = 0, W = 40, D = 6 } } },
		},
		Island1 = { CFrame = CFrame.new(500, 0, 0), Cells = Vector2.new(10, 10), CellSize = 4 },
		Ring = {
			CFrame = mainCf, Cells = Vector2.new(22, 22), CellSize = 4,
			Zones = {
				Ring = {
					{ X = 0, Z = 0, W = 22, D = 1 }, { X = 0, Z = 21, W = 22, D = 1 },
					{ X = 0, Z = 1, W = 1, D = 20 }, { X = 21, Z = 1, W = 1, D = 20 },
				},
				Inner = { { X = 1, Z = 1, W = 20, D = 20 } },
			},
		},
	},
	objects = {
		Plank = { Footprint = Vector2.new(2, 3) },
		Boat = { Footprint = Vector2.new(3, 3), Zones = { "Beach" } },
		Deco = { Footprint = Vector2.new(1, 1) },
		House = { Footprint = Vector2.new(2, 2), Zones = { "Inner" } },
		Fence = { Footprint = Vector2.new(1, 1), Zones = { "Ring" } },
		Block = { Footprint = Vector2.new(2, 2) },
		IslandOnly = { Footprint = Vector2.new(1, 1), Areas = { "Island1" } },
	},
	placements = {},
}

-- footprint + rotation
local fw, fd = Rules.Footprint(state.objects.Plank, 90)
check(fw == 3 and fd == 2, "Footprint 2x3 rot 90 gives 3,2")
fw, fd = Rules.Footprint(state.objects.Plank, 0)
check(fw == 2 and fd == 3, "Footprint 2x3 rot 0 gives 2,3")
fw, fd = Rules.Footprint(nil, 90)
check(fw == 1 and fd == 1, "Footprint nil gives 1,1")
check(reason(state, "Plank", "Main", 10, 10, 45) == "bad rotation", "rot 45 is a bad rotation")
check(reason(state, "Plank", "Main", 10, 10, 90) == "ok", "rot 90 is ok")

-- zones
check(reason(state, "Boat", "Main", 0, 0, 0) == "ok", "Boat at (0,0) ok")
check(reason(state, "Boat", "Main", 0, 4, 0) == "outside zone", "Boat at (0,4) outside zone")
check(reason(state, "Deco", "Ring", 0, 0, 0) == "ok", "Deco (no zones) at ring corner ok")
check(reason(state, "House", "Ring", 0, 0, 0) == "outside zone", "House at ring corner outside Inner")
check(reason(state, "House", "Ring", 1, 1, 0) == "ok", "House at (1,1) inside Inner")
check(reason(state, "Fence", "Ring", 0, 0, 0) == "ok", "Fence on the ring ok")
check(reason(state, "Fence", "Ring", 21, 10, 0) == "ok", "Fence on the ring's right strip ok")
check(reason(state, "Fence", "Ring", 5, 5, 0) == "outside zone", "Fence in the middle is outside the ring")

-- overlap
state.placements[1] = { id = "p_1", objectId = "Block", gx = 0, gz = 0, rot = 0, area = "Main" }
check(reason(state, "Deco", "Main", 1, 1, 0) == "overlap", "Deco at (1,1) overlaps Block p_1")
check(reason(state, "Deco", "Main", 1, 1, 0, "p_1") == "ok", "ignoreId skips p_1 for Deco")
check(reason(state, "Deco", "Island1", 1, 1, 0) == "ok", "same cell in another area ok")
check(reason(state, "Deco", "Main", 2, 2, 0) == "ok", "Deco just past Block ok")
check(reason(state, "Plank", "Main", 0, 0, 0) == "overlap", "Plank at (0,0) overlaps p_1")
check(reason(state, "Plank", "Main", 0, 0, 0, "p_1") == "ok", "ignoreId skips p_1")
state.placements[2] = { id = "p_2", objectId = "Plank", gx = 10, gz = 10, rot = 0, area = "Main" }
check(reason(state, "Deco", "Main", 11, 12, 0) == "overlap", "Deco inside Plank 2x3 overlaps")
check(reason(state, "Deco", "Main", 12, 10, 0) == "ok", "Deco beside Plank ok")
state.placements[3] = { id = "p_3", objectId = "Plank", gx = 20, gz = 20, rot = 90, area = "Main" }
check(reason(state, "Deco", "Main", 22, 20, 0) == "overlap", "rotated Plank covers 3 wide")
check(reason(state, "Deco", "Main", 20, 22, 0) == "ok", "rotated Plank covers only 2 deep")

-- area / object / bounds
check(reason(state, "IslandOnly", "Main", 0, 5, 0) == "area not allowed", "Areas list refuses Main")
check(reason(state, "IslandOnly", "Island1", 0, 0, 0) == "ok", "Areas list allows Island1")
check(reason(state, "Deco", "Nope", 0, 0, 0) == "no area", "unknown area")
check(reason(state, "Nope", "Main", 0, 0, 0) == "unknown object", "unknown object")
check(reason(state, "Deco", "Island1", 10, 0, 0) == "out of bounds", "past the right edge")
check(reason(state, "Deco", "Island1", -1, 0, 0) == "out of bounds", "before the left edge")
check(reason(state, "Plank", "Island1", 9, 0, 0) == "out of bounds", "footprint sticks out")
check(reason(state, "Deco", "Island1", 0 / 0, 0, 0) == "out of bounds", "NaN gx refused")
check(reason(state, "Deco", "Island1", 0, 0 / 0, 0) == "out of bounds", "NaN gz refused")
check(reason(state, "Deco", "Island1", 0.5, 0, 0) == "out of bounds", "fractional gx refused")
check(reason(state, "Deco", "Island1", 0, 0.5, 0) == "out of bounds", "fractional gz refused")
check(reason(state, "Deco", "Island1", math.huge, 0, 0) == "out of bounds", "infinite gx refused")
check(reason(state, "Deco", "Island1", 0, -math.huge, 0) == "out of bounds", "infinite gz refused")

-- yawed area: CFrame at (100,0,100) turned 180°, CellSize 4, a 2x3 footprint at rot 90 on cell (5,7)
local yawed = { CFrame = CFrame.new(100, 0, 100) * CFrame.Angles(0, math.pi, 0), Cells = Vector2.new(40, 40), CellSize = 4 }
local pfw, pfd = Rules.Footprint({ Footprint = Vector2.new(2, 3) }, 90)
local cf = Rules.CellToWorld(yawed, 5, 7, pfw, pfd, 90)
-- hand computed: local centre = ((5 + 3/2) * 4, (7 + 2/2) * 4) = (26, 32), turned by yaw π about the corner
local yaw = math.pi
local lx, lz = (5 + pfw / 2) * 4, (7 + pfd / 2) * 4
local wantX = 100 + lx * math.cos(yaw) + lz * math.sin(yaw)
local wantZ = 100 - lx * math.sin(yaw) + lz * math.cos(yaw)
check(math.abs(cf.Position.X - wantX) < 1e-4 and math.abs(cf.Position.Z - wantZ) < 1e-4 and math.abs(cf.Position.Y) < 1e-4,
	`yawed CellToWorld position {cf.Position} want ({wantX}, 0, {wantZ})`)
check(math.abs(wantX - 74) < 1e-4 and math.abs(wantZ - 68) < 1e-4, "hand computation is (74, 68)")
-- total yaw = π + π/2: look vector is (-sin, 0, -cos) of that angle = (1, 0, 0)
local look = cf.LookVector
check(math.abs(look.X - 1) < 1e-4 and math.abs(look.Z) < 1e-4, `yawed CellToWorld look {look}`)

local cellCentre = Vector3.new(
	100 + (5.5 * 4) * math.cos(yaw) + (7.5 * 4) * math.sin(yaw), 0,
	100 - (5.5 * 4) * math.sin(yaw) + (7.5 * 4) * math.cos(yaw)
)
local gx, gz = Rules.WorldToCell(yawed, cellCentre)
check(gx == 5 and gz == 7, `WorldToCell gave {gx},{gz} want 5,7`)
-- unrotated area matches the old PlacementService grid maths: origin (8,0,8), cell (1,2) 2x2 centre
local plain = { CFrame = CFrame.new(8, 0, 8), Cells = Vector2.new(8, 8), CellSize = 4 }
local pc = Rules.CellToWorld(plain, 1, 2, 2, 2, 0)
check(math.abs(pc.Position.X - (8 + 2 * 4)) < 1e-4 and math.abs(pc.Position.Z - (8 + 3 * 4)) < 1e-4, "unrotated CellToWorld")
local ax, az = Rules.WorldToCell(plain, Vector3.new(8 + 1.5 * 4, 0, 8 + 2.5 * 4))
check(ax == 1 and az == 2, "unrotated WorldToCell")
check(Rules.MAIN == "Main", "MAIN is Main")

if #failures == 0 then
	print("[Rules] ok")
else
	for _, f in failures do
		print("[Rules] FAIL: " .. f)
	end
end
