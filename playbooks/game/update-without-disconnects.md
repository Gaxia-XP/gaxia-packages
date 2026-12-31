# Update the game without kicking players out

> When you publish an update and restart the servers, players see a short "updating" screen and land in the new version. Nobody is disconnected.

**Use this when** the user asks for: "soft shutdown", "update without kicking players", "restart servers", "players get disconnected when I publish", "migrate players to the new version" (ไทย: "อัปเดตเกมโดยผู้เล่นไม่หลุด", "ปิดเซิร์ฟเวอร์", "รีสตาร์ทเซิร์ฟเวอร์", "ย้ายผู้เล่นไปเวอร์ชันใหม่", "ผู้เล่นหลุดตอนอัปเดต").
**Packages:** `SoftShutdown` (it brings `Teleport`). The scripts below stop with a clear message if it is missing.
**You will create:** a ModuleScript `ServerStorage/GaxiaFeatures`, a Script `ServerScriptService/Main` and a LocalScript `StarterPlayer/StarterPlayerScripts/UpdateScreen`.

How it works: the old server moves its players to one reserved server, which already runs the new version. That **waiting server** plays no game. A few seconds later it sends each player back to the public game.

## Step 1 — Load no player data in the waiting server

Create a **ModuleScript** in **ServerStorage** named **GaxiaFeatures**. The game has one already? Then change only its `Services` line.

```lua
-- ModuleScript: ServerStorage/GaxiaFeatures
local GaxiaServer = require(game:GetService("ServerStorage").__GaxPkgs_Server)
local Types = require(game:GetService("ServerStorage").__GaxPkgs_Server.Types)

local Features: Types.Features = {
	-- A reserved server starts nothing by itself. Everywhere else: the services your game uses.
	Services = if GaxiaServer.SoftShutdown.IsReservedServer() then {} else { "Data", "Player" },
}

return Features
```

Why: a waiting server that opened a save file would hold it while the next server wants it.

## Step 2 — Start it before the game

Create a **Script** in **ServerScriptService** named **Main**:

```lua
-- Script: ServerScriptService/Main
local GaxiaServer = require(game:GetService("ServerStorage").__GaxPkgs_Server)

assert(GaxiaServer.IsInstalled("SoftShutdown"), "Main needs the SoftShutdown package: install it (playbooks/start/01-install-packages.md)")

GaxiaServer.SoftShutdown.Start({
	HoldSeconds = 5, -- how long the waiting server keeps a player
	OnMoving = function(stage: "Leaving" | "Waiting")
		print(`[Main] moving players: {stage}`) -- stop the round or pay out here; do not wait long
	end,
})

if GaxiaServer.SoftShutdown.IsWaitingServer() then
	return -- this server only passes players on
end

-- Start the game's own systems below this line.
print("[Main] ready")
```

`IsWaitingServer` answers `false` at once in a normal server. In a reserved server it waits for the first player, who brings the answer. So a server your game reserved for a match still starts the game.

## Step 3 — Tell the player what is happening

Create a **LocalScript** in **StarterPlayer → StarterPlayerScripts** named **UpdateScreen**:

```lua
-- LocalScript: StarterPlayer/StarterPlayerScripts/UpdateScreen
local Players = game:GetService("Players")
local Gaxia = require(game:GetService("ReplicatedStorage").__GaxPkgs)

assert(Gaxia.IsInstalled("SoftShutdown"), "UpdateScreen needs the SoftShutdown package: install it (playbooks/start/01-install-packages.md)")

local gui = Instance.new("ScreenGui")
gui.Name = "UpdateScreen"
gui.IgnoreGuiInset = true
gui.DisplayOrder = 1000
gui.ResetOnSpawn = false
gui.Enabled = false
gui.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")
local label = Instance.new("TextLabel")
label.Size = UDim2.fromScale(1, 1)
label.BackgroundColor3 = Color3.fromRGB(20, 24, 34)
label.TextColor3 = Color3.new(1, 1, 1)
label.TextSize = 28
label.Text = "The game is updating.\nYou will be back in a few seconds."
label.Parent = gui

Gaxia.SoftShutdown.OnMoving(function(stage)
	gui.Enabled = true
	print(`[UpdateScreen] {stage}`)
end)
print("[UpdateScreen] ready")
```

It needs no remote. In the waiting server the game's own remotes do not exist, so a screen that waited for one would never show.

## Check that it works

1. Press **Play**. Output shows `[Main] ready` and `[UpdateScreen] ready`, and no red errors.
2. Roblox does not teleport in Studio, so test with pretend teleports. While the test runs, switch to the **Server** view and run this in the command bar. The update screen appears, and after about 2 seconds Output shows a refused try and a second one.

```lua
-- fragment: Studio command bar, Server view, while the game runs
local S = require(game.ServerStorage.__GaxPkgs_Server).SoftShutdown
local tries = 0
S.SetTransport({ Reserve = function() return "test" end, ToWaiting = function(players) tries += 1 print("try", tries, #players) return tries > 1 end })
task.spawn(S.MoveOut)
```

3. In the real game: publish, join with a phone and a computer, publish again, then use **Restart servers for updates** in the Creator Dashboard. Both devices show the update screen and come back.

## Common mistakes

| Wrong | Right | Why |
|---|---|---|
| Moving players once and hoping | `SoftShutdown.Start` | One refused teleport disconnects the whole server. It tries again until 25 seconds have passed. |
| Every reserved server counts as a waiting server | `IsWaitingServer()` | Players would be thrown out of private matches. |
| `IsWaitingServer()` in `GaxiaFeatures` | `IsReservedServer()` there | The first one waits for a player, and that module must not wait. |
| Connecting `PlayerAdded` only, after `IsWaitingServer()` | Also loop over `Players:GetPlayers()` | In a match server the first player is there already. |
| A long save in `OnMoving` | Let `Data` save when the player leaves | Roblox stops the server after 30 seconds. |

## Change it

- A match server starts its services on first use. Name the ones that must run early at the top of the game's part of `Main`, for example `local _ = GaxiaServer.Data`.
- Wait longer or shorter: `HoldSeconds`, `MaxWait` (at most about 28) and `RetryAfter` in `Start`.
- Move everybody out without closing the server: `GaxiaServer.SoftShutdown.MoveOut()`.
- Players of a private (VIP) server go to the waiting server too, and then to a public server.

## See also

- [API: SoftShutdown](../api/SoftShutdown.md) · [API: Teleport](../api/Teleport.md)
- [Several places and servers](multi-server.md) · [Player data](player-data.md) · [Troubleshooting](../troubleshooting.md)
