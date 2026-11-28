local Gaxia = require(game:GetService("ReplicatedStorage").__GaxPkgs)
task.wait(2)
local coins = Gaxia.Net.InvokeServer("GetCoins")
print("[AskCoins] coins:", coins)
