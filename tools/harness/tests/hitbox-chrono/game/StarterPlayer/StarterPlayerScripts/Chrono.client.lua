local Chrono = require(game:GetService("ReplicatedStorage").__GaxPkgs.Shared.Chrono) :: any
Chrono.Config.RegisterEntityType("Test", {
	TICK_RATE = 1 / 20, BUFFER = 0.1, STORE_SNAPSHOTS = true, FULL_ROTATION = true, MODEL_REPLICATION_MODE = "NATIVE",
})
Chrono.Start()
task.wait(1)
local entity = Chrono.Holder.GetEntityFromModel(workspace:WaitForChild("Mover"))
print(if entity then "[Chrono] client ok" else "[Chrono] FAIL: the client has no entity for the part")
