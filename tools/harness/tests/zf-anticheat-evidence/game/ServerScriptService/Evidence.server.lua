local Players = game:GetService("Players")
local Gaxia = require(game:GetService("ReplicatedStorage").__GaxPkgs)
local GaxiaServer = require(game:GetService("ServerStorage").__GaxPkgs_Server)
local AntiCheat = GaxiaServer.AntiCheat

Gaxia.Flags.Set("AntiCheat.Enforce", true)
Gaxia.Net.Server.RegisterEvent("Click", {
	schema = function(v)
		return type(v) == "table"
	end,
	handler = function() end,
})

task.wait(8)
local forger = Players:FindFirstChild("Forger") :: Player
local clicker = Players:FindFirstChild("Clicker") :: Player
local walker = Players:FindFirstChild("Walker") :: Player
local control = Players:FindFirstChild("Control") :: Player

-- Legitimate movement: authorised long teleports, then a respawn far away.
for i = 1, 5 do
	GaxiaServer.Player.Teleport(walker, CFrame.new(i * 400, 10, 0))
	task.wait(1)
end
task.wait(3)
walker:LoadCharacter()
task.wait(2)
local legit = AntiCheat.GetFlagCount(walker, "Teleport")

-- Controls: the detector sees an unauthorised jump; server evidence does kick.
local root = (walker.Character :: Model):FindFirstChild("HumanoidRootPart") :: BasePart
root.CFrame = CFrame.new(3000, 10, 3000)
task.wait(2)
local jump = AntiCheat.GetFlagCount(walker, "Teleport")
for _ = 1, 5 do
	AntiCheat.Flag(control, "ControlEvidence", "hard", "server")
end

task.wait(95)
local forged = AntiCheat.GetFlagCount(forger, "ClientReport:Synapse")
local reports = Gaxia.Net.Server.GetMetrics("AntiCheat.Report")
local clicks = Gaxia.Net.Server.GetMetrics("Click")
local ok = AntiCheat.IsEnforcing()
	and legit == 0
	and jump == 1
	and control.Parent == nil
	and forged > 5
	and reports.received >= 1000
	and forger.Parent == Players
	and clicker.Parent == Players
	and walker.Parent == Players
print(
	`[Evidence] {if ok then "ok" else "FAIL"}: forged flags {forged} of {reports.received} reports, clicks {clicks.accepted}/{clicks.received}, walker {legit} then {jump}, control gone {control.Parent == nil}`
)
