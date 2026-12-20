local Net = require(game:GetService("ReplicatedStorage").__GaxPkgs).Net
local name = game:GetService("Players").LocalPlayer.Name

if name == "Forger" then
	task.wait(5)
	for _ = 1, 1000 do
		Net.Client.Fire("AntiCheat.Report", { kind = "Synapse" })
		task.wait(0.1)
	end
elseif name == "Clicker" then
	task.wait(5)
	for _ = 1, 200 do
		Net.Client.Fire("Click", {})
		task.wait(0.05) -- 20 clicks a second, over the default rate of 10
	end
end
