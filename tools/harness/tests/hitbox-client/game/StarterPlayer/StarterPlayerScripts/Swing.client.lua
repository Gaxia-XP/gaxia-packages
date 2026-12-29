local player = game:GetService("Players").LocalPlayer
if player.Name ~= "Player1" then
	return
end
local Gaxia = require(game:GetService("ReplicatedStorage"):WaitForChild("__GaxPkgs"))
if not player.Character then
	player.CharacterAdded:Wait()
end
task.wait(2)
local answers = {}
table.insert(answers, tostring(Gaxia.Hitbox.Swing("Sword")))
task.wait(0.3)
table.insert(answers, tostring(Gaxia.Hitbox.Swing("Sword"))) -- still cooling down
table.insert(answers, tostring(Gaxia.Hitbox.Swing("Spoon"))) -- no such attack
task.wait(1)
table.insert(answers, tostring(Gaxia.Hitbox.Swing("Flash")))
task.wait(1)
Gaxia.Hitbox.Swing("Quake")
task.wait(1)
game:GetService("ReplicatedStorage").Report:FireServer(table.concat(answers, ","))
