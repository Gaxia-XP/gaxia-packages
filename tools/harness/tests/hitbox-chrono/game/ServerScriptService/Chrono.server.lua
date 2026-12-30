-- The history of a part that moves 20 studs/s must say where it was half a second ago.
local Chrono = require(game:GetService("ReplicatedStorage").__GaxPkgs.Shared.Chrono) :: any
Chrono.Config.SetConfig("CHECK_NEW_VERSION", false)
Chrono.Config.SetConfig("PLAYER_REPLICATION", "CUSTOM")
Chrono.Config.RegisterEntityType("Test", {
	TICK_RATE = 1 / 20, BUFFER = 0.1, STORE_SNAPSHOTS = true, FULL_ROTATION = true, MODEL_REPLICATION_MODE = "NATIVE",
})
Chrono.Start()

local part = Instance.new("Part")
part.Name = "Mover"
part.Anchored = true
part.Parent = workspace
local entity = Chrono.Entity.new("Test", part)
for i = 1, 100 do
	part.CFrame = CFrame.new(i, 0, 0)
	task.wait(1 / 20)
	if i == 60 then
		local newest = Chrono.Entity.GetCFrame(entity)
		local past = Chrono.Entity.GetAt(entity, os.clock() - 0.5)
		local behind = newest.Position.X - past.Position.X
		print(if math.abs(behind - 10) <= 1.5 then "[Chrono] ok" else `[Chrono] FAIL: {behind} studs behind, want 10`)
	end
end
