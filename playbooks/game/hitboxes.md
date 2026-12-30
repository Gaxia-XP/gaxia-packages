# Hits that land where the player saw them

> A sword that hits what was in front of the player on their own screen, an enemy whose blow lands fairly, and a moving saw that hurts on touch.

**Use this when** the user asks for: "hitbox", "hitboxes don't line up", "my hits don't register", "I hit them but nothing happened", "lag compensation", "hit detection", "moving trap", "saw blade", "NPC attack hitbox", "PvP sword" (ไทย: "hitbox ไม่ตรง", "ตีไม่โดน", "ตีโดนแต่ไม่เข้า", "ชดเชย lag", "กับดักเคลื่อนที่", "ใบเลื่อย", "มอนตีโดนทั้งที่หลบแล้ว").
**Packages:** `Hitbox`. Also pick `AntiCheat`: it must hear about every damage to a player. The scripts stop with a clear message if `Hitbox` is missing.
**You will create:** the Scripts `ServerScriptService/SwordHits`, `ServerScriptService/BladeEnemy` and `ServerScriptService/SawTrap`, and a LocalScript `StarterPlayer/StarterPlayerScripts/SwordSwing`.

How it works:

- A player sees other things a fraction of a second late. So a check against where things are **now** on the server misses what the player clearly hit.
- The player's client finds the hit on its own screen. It sends only **which thing** and **when**. The server goes back to that moment and checks the boxes itself. It decides the damage.
- The server never goes back more than 0.5 seconds (`MaxRewind`).
- Player characters can be hit without any setup. Enemies, traps and props need one `Track` call, and the server must move them.

## Step 1 — Define the attack on the server

Create a **Script** in **ServerScriptService** named **SwordHits**. Paste this whole block into it:

```lua
-- Script: ServerScriptService/SwordHits
local Players = game:GetService("Players")
local GaxiaServer = require(game:GetService("ServerStorage").__GaxPkgs_Server)

assert(GaxiaServer.IsInstalled("Hitbox"), "SwordHits needs the Hitbox package: install it (playbooks/start/01-install-packages.md)")
local Hitbox = GaxiaServer.Hitbox
local Combat = if GaxiaServer.IsInstalled("AntiCheat") then GaxiaServer.AntiCheat.Combat else nil

local DAMAGE = 20 -- the server decides it, never the client

Hitbox.Define("Sword", {
	Size = Vector3.new(6, 5, 7), -- the box that hits: width, height, depth
	Offset = CFrame.new(0, 0, -3.5), -- from the player's HumanoidRootPart: 3.5 studs in front
	Delay = 0.2, -- seconds from the swing until the blade can hit
	Duration = 0.15, -- seconds it can hit
	Cooldown = 0.5, -- seconds between two swings of one player
	OnHit = function(player: Player, thing: Instance)
		local humanoid = thing:FindFirstChildOfClass("Humanoid")
		if humanoid == nil then
			return
		end
		if Combat and thing:IsA("Model") and Players:GetPlayerFromCharacter(thing) then
			Combat.RegisterDamage(humanoid, DAMAGE) -- right before TakeDamage, or the AntiCheat flags "Combat"
		end
		humanoid:TakeDamage(DAMAGE)
		print(`[SwordHits] {player.Name} hit {thing.Name}: {humanoid.Health} HP left`)
	end,
})

print("[SwordHits] ready")
```

What it does: `OnHit` runs once for each thing in one swing. Damage, teams and rewards belong there.

## Step 2 — Swing on the client

Create a **LocalScript** in **StarterPlayer → StarterPlayerScripts** named **SwordSwing**:

```lua
-- LocalScript: StarterPlayer/StarterPlayerScripts/SwordSwing
local UserInputService = game:GetService("UserInputService")
local Gaxia = require(game:GetService("ReplicatedStorage"):WaitForChild("__GaxPkgs"))

UserInputService.InputBegan:Connect(function(input: InputObject, typing: boolean)
	if typing or (input.UserInputType ~= Enum.UserInputType.MouseButton1 and input.UserInputType ~= Enum.UserInputType.Touch) then
		return
	end
	if Gaxia.Hitbox.Swing("Sword") then
		print("[SwordSwing] swing") -- play the swing animation and sound here
	end
end)

print("[SwordSwing] ready")
```

What it does: `Swing` returns `false` while the attack cools down. Play the animation only when it returns `true`.

## Step 3 — An enemy that can be hit and that hits back

Create a **Script** in **ServerScriptService** named **BladeEnemy**:

```lua
-- Script: ServerScriptService/BladeEnemy
local Workspace = game:GetService("Workspace")
local GaxiaServer = require(game:GetService("ServerStorage").__GaxPkgs_Server)

assert(GaxiaServer.IsInstalled("Hitbox"), "BladeEnemy needs the Hitbox package: install it (playbooks/start/01-install-packages.md)")
local Hitbox = GaxiaServer.Hitbox
local Combat = if GaxiaServer.IsInstalled("AntiCheat") then GaxiaServer.AntiCheat.Combat else nil

local DAMAGE = 10
local WIND_UP = 0.6 -- seconds the enemy is red before the blow lands
local PAUSE = 1.5 -- seconds between two attacks

local enemy = Instance.new("Model")
enemy.Name = "BladeEnemy"
local root = Instance.new("Part")
root.Name = "HumanoidRootPart"
root.Size = Vector3.new(2, 5, 2)
root.Color = Color3.fromRGB(80, 160, 80)
root.Position = Vector3.new(0, 4, -25)
root.Parent = enemy
local humanoid = Instance.new("Humanoid")
humanoid.Parent = enemy
enemy.PrimaryPart = root
enemy.Parent = Workspace
root:SetNetworkOwner(nil) -- the server moves it

Hitbox.Track(enemy) -- now every attack can hit it, until it is destroyed

local function hurt(player: Player)
	local target = if player.Character then player.Character:FindFirstChildOfClass("Humanoid") else nil
	if target then
		if Combat then
			Combat.RegisterDamage(target, DAMAGE)
		end
		target:TakeDamage(DAMAGE)
		print(`[BladeEnemy] hit {player.Name}: {target.Health} HP left`)
	end
end

task.spawn(function()
	while humanoid.Health > 0 and enemy.Parent ~= nil do
		root.Color = Color3.fromRGB(200, 50, 50)
		task.wait(WIND_UP)
		-- The moment the blow lands: who is in the box in front of the enemy, as each player saw it?
		for _, player in Hitbox.PlayersIn(enemy, CFrame.new(0, 0, -4), Vector3.new(6, 6, 7)) do
			hurt(player)
		end
		root.Color = Color3.fromRGB(80, 160, 80)
		task.wait(PAUSE)
	end
end)

print("[BladeEnemy] ready")
```

What it does: `PlayersIn` looks at the enemy as each player saw it. A player who stepped away on their own screen is not hit.

## Step 4 — A moving saw

Create a **Script** in **ServerScriptService** named **SawTrap**:

```lua
-- Script: ServerScriptService/SawTrap
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")
local GaxiaServer = require(game:GetService("ServerStorage").__GaxPkgs_Server)

assert(GaxiaServer.IsInstalled("Hitbox"), "SawTrap needs the Hitbox package: install it (playbooks/start/01-install-packages.md)")
local Combat = if GaxiaServer.IsInstalled("AntiCheat") then GaxiaServer.AntiCheat.Combat else nil

local DAMAGE = 25

local saw = Instance.new("Part")
saw.Name = "Saw"
saw.Size = Vector3.new(4, 4, 1)
saw.Anchored = true
saw.CanCollide = false
saw.Position = Vector3.new(0, 2, 20)
saw.Parent = Workspace

RunService.Heartbeat:Connect(function()
	saw.CFrame = CFrame.new(math.sin(os.clock() * 1.5) * 15, 2, 20)
end)

GaxiaServer.Hitbox.Track(saw, {
	OnTouch = function(player: Player)
		local humanoid = if player.Character then player.Character:FindFirstChildOfClass("Humanoid") else nil
		if humanoid then
			if Combat then
				Combat.RegisterDamage(humanoid, DAMAGE)
			end
			humanoid:TakeDamage(DAMAGE)
			print(`[SawTrap] cut {player.Name}: {humanoid.Health} HP left`)
		end
	end,
})

print("[SawTrap] ready")
```

What it does: `OnTouch` runs once when the saw reaches a player, and again only after they were apart. A fast saw never skips over a player.

## Check that it works

1. Press **Play** in Studio. Output shows `[SwordHits] ready`, `[BladeEnemy] ready`, `[SawTrap] ready` and `[SwordSwing] ready`, and no red errors.
2. Walk to the green enemy and click. Output shows `[SwordSwing] swing` and `[SwordHits] <YourName> hit BladeEnemy: 80 HP left`.
3. Stand in front of the enemy while it is red. Output shows `[BladeEnemy] hit <YourName>: 90 HP left`.
4. Walk to the saw, on the other side of the spawn. Output shows `[SawTrap] cut <YourName>: ...` once each time it passes.
5. A hit is missing? Add this to `SwordHits` and read the reason:
   ```lua
   -- fragment
   Hitbox.OnRejected:Connect(function(player: Player, reason: string)
   	print(`[SwordHits] refused {player.Name}: {reason}`)
   end)
   ```

## Common mistakes

| Wrong | Right | Why |
|---|---|---|
| The client sends damage, or the position of the target | `Gaxia.Hitbox.Swing("Sword")` and nothing else | A cheater can send anything. `OnHit` on the server decides the damage. |
| The first `GaxiaServer.Hitbox` runs in a script that waits for players | Use it in a Script that runs at server start, or list `"Hitbox"` in `ServerStorage.GaxiaFeatures` | Players who joined before it do not have the client half. Output shows a yellow `[Hitbox] started after players joined`. |
| The game has its own `ReplicatedStorage.GaxiaClientFeatures` with a hand-written list, without `Hitbox` | Add `{ Key = "Hitbox", RequiresServer = "Hitbox" }` to it | That list replaces Gaxia's, so a client whose own code never uses `Gaxia.Hitbox` (only traps or NPC attacks) does not start its half. Its hits are then judged by where things are now, with no warning. |
| Kicking a player because of `OnRejected` | Only print it | Lag refuses honest hits too. |
| `TakeDamage` on a player alone | `Combat.RegisterDamage` right before it | AntiCheat flags every health drop it was not told about. |

## Change it

- A weapon that must be in the hand: add `CanUse = function(player) return ... end` to `Define`. When it returns `false`, the server refuses the swing (the player still sees the animation). It must answer at once: hits that arrive while it waits are lost.
- A bigger or smaller target: `Hitbox.Track(enemy, { Size = Vector3.new(8, 10, 8) })`. Without it a Humanoid gets `CharacterSize` (4 × 6 × 4), another model gets its own size.
- Stop hits on something that stays in the world: `local untrack = Hitbox.Track(enemy)`, later `untrack()`. It stays where it is.
- A bomb or arrow that the **server** fires: `Track` the part with `OnTouch`, move it on the server, destroy it when it lands.
- Fairer for slow phones, or fairer for the one who runs away: `MaxRewind` in `Config/Hitbox.lua`. Higher means a player on a slow network hits more of what they saw. It also means you can be hit up to that long after you got away.
- Measured in Studio, two players: on 4G the server accepted all 185 hits a player saw. On 3G almost every hit needs more than 0.5 seconds: 93% of 152 were accepted, and 99% of 144 with `MaxRewind = 2`. With no going back it was 13% of 55. Each client gets about 10 KB/s more with 50 moving enemies and 31 KB/s more with 150; the server needs under 1 ms more per frame.
- **What it does not do:** arms, legs and animations (the box is around the whole body), and arrows or bullets that a player fires.

## See also

- [API: Hitbox](../api/Hitbox.md) · [API: AntiCheat](../api/AntiCheat.md) · [Sword combat and enemy NPCs](combat-and-npcs.md) · [Anti-cheat and bans](anticheat-and-bans.md) · [Client ↔ server](../start/04-client-server-communication.md) · [Troubleshooting](../troubleshooting.md)
