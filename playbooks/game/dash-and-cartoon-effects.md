# Dash, landing warnings and cartoon words

> Rocks fall from the sky: a red ring shows where, players dash out of the way, and the rock lands with a "BONK!" and a wobble.

**Use this when** the user asks for: "dash", "dodge", "dodge roll", "landing marker", "attack warning", "red circle on the ground", "telegraph", "comic text", "floating text", "damage numbers", "squash and stretch", "bouncy", "wobble", "game music" (ไทย: "พุ่ง", "พุ่งหลบ", "แดช", "วงเตือน", "วงแดงบนพื้น", "จุดตก", "คำลอย", "ตัวเลขดาเมจลอย", "คำการ์ตูน", "เด้งดึ๋ง", "สปริงเด้ง", "เพลงในเกม").
**Packages:** client: `Dash`, `Effects`, `Spring`, `Input`. Optional, only for *Change it*: `Sound` (music), `AntiCheat` (long dashes). The LocalScript below stops with a clear message if one is missing.
**You will create:** a Script `ServerScriptService/FallingRocks` and a LocalScript `StarterPlayer/StarterPlayerScripts/DodgeFeel`.

| Function | What it does |
|---|---|
| `Gaxia.Dash.Start(direction?, { Speed, Time })` | Pushes the player's own character. It slows down before a wall and slides along it. |
| `Gaxia.Effects.ShowLanding(point, seconds, { Radius })` | A ring on the ground that closes at the moment of landing. |
| `Gaxia.Effects.ShowWord(text, pointOrPart, { Color, Size })` | A word that pops up, floats and fades. |
| `Gaxia.Spring.Bouncy(value, frequency, damping)` | A value that swings past its target and back. |

The pattern: the **server** decides where and when a rock lands, and tells every client. Each **client** draws it and moves its own character.

## Step 1 — Choose the landing points on the server

Create a **Script** in **ServerScriptService** named **FallingRocks**. Paste this whole block into it:

```lua
-- Script: ServerScriptService/FallingRocks
local Players = game:GetService("Players")
local Gaxia = require(game:GetService("ReplicatedStorage").__GaxPkgs)

local Net = Gaxia.Net
local ROCK_EVERY = 3 -- seconds between two rocks
local WARNING = 1.2 -- seconds from the ring to the landing: time to dodge
local RADIUS = 5 -- studs; a player this close to the point is hit

Net.DeclareEvent("RockFalls") -- server -> clients only

-- A rock falls on a random player: where that player stands now.
local function dropOn(player: Player)
	local character = player.Character
	local root = if character then character:FindFirstChild("HumanoidRootPart") else nil
	if not character or not root or not root:IsA("BasePart") then return end
	local params = RaycastParams.new()
	params.FilterDescendantsInstances = { character } -- look for the ground, not the player's own feet
	local below = workspace:Raycast(root.Position, Vector3.new(0, -50, 0), params)
	local point = if below then below.Position else root.Position - Vector3.new(0, 3, 0)
	Net.FireAllClients("RockFalls", point, WARNING, RADIUS)
	task.delay(WARNING, function()
		for _, other in Players:GetPlayers() do
			local body = other.Character
			local otherRoot = if body then body:FindFirstChild("HumanoidRootPart") else nil
			if otherRoot and otherRoot:IsA("BasePart") and (otherRoot.Position - point).Magnitude < RADIUS then
				print(`[FallingRocks] hit {other.Name}`) -- take health or points here, on the server
			end
		end
	end)
end

print("[FallingRocks] ready")
while true do
	task.wait(ROCK_EVERY)
	local everyone = Players:GetPlayers()
	if #everyone > 0 then
		dropOn(everyone[math.random(#everyone)])
	end
end
```

What it does: every 3 seconds it picks a player and warns all clients 1.2 seconds before the landing. The server alone decides who was hit.

## Step 2 — Dash, and draw the ring, the rock and the word

Create a **LocalScript** in **StarterPlayer → StarterPlayerScripts** named **DodgeFeel**:

```lua
-- LocalScript: StarterPlayer/StarterPlayerScripts/DodgeFeel
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local Gaxia = require(game:GetService("ReplicatedStorage").__GaxPkgs)

for _, package in { "Dash", "Effects", "Spring", "Input" } do
	assert(Gaxia.IsInstalled(package), `DodgeFeel needs the {package} package: install it (playbooks/start/01-install-packages.md)`)
end
local DASH_COOLDOWN = 1 -- seconds between two dashes
local ROCK_SIZE = 6

-- 1. The dash: Q, the gamepad's B, or the button on the screen (phones).
local lastDash = -DASH_COOLDOWN
local function dash()
	local now = os.clock()
	if now - lastDash < DASH_COOLDOWN then return end
	if Gaxia.Dash.Start(nil, { Speed = 50, Time = 0.25 }) then -- nil = where the player is steering
		lastDash = now
		print("[DodgeFeel] dash")
	end
end
Gaxia.Input.Bind("Dash", { Enum.KeyCode.Q, Enum.KeyCode.ButtonB }, function(_, state)
	if state == "Begin" then dash() end
end)
local gui = Instance.new("ScreenGui")
gui.Name = "DashButton"
gui.ResetOnSpawn = false
gui.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")
local button = Instance.new("TextButton")
button.Text = "Dash (Q)"
button.TextScaled = true
button.AnchorPoint = Vector2.new(1, 1)
button.Position = UDim2.new(1, -120, 1, -20) -- left of the jump button
button.Size = UDim2.fromOffset(90, 60)
button.Parent = gui
button.Activated:Connect(dash)

-- 2. A rock: it falls, says BONK and wobbles.
local function land(rock: Part, point: Vector3)
	Gaxia.Effects.ShowWord("BONK!", point + Vector3.new(0, ROCK_SIZE + 2, 0), { Color = Color3.fromRGB(255, 220, 90) })
	local squash = Gaxia.Spring.Bouncy(0, 3, 0.25) -- 0 = its normal shape, above 0 = flat
	squash:Impulse(8) -- the hit
	local steps = RunService.RenderStepped:Connect(function(dt: number)
		local flat = squash:Update(dt)
		rock.Size = Vector3.new(1 + flat / 2, 1 - flat, 1 + flat / 2) * ROCK_SIZE
		rock.Position = point + Vector3.new(0, rock.Size.Y / 2, 0) -- its bottom stays on the ground
	end)
	task.delay(1.5, function()
		steps:Disconnect()
		rock:Destroy()
	end)
end

Gaxia.Net.OnClient("RockFalls", function(point: any, warning: any, radius: any)
	Gaxia.Effects.ShowLanding(point, warning, { Radius = radius })
	local rock = Instance.new("Part")
	rock.Name = "FallingRock"
	rock.Size = Vector3.one * ROCK_SIZE
	rock.Anchored = true
	rock.CanCollide = false
	rock.Material = Enum.Material.Slate
	rock.Position = point + Vector3.new(0, 80, 0)
	rock.Parent = workspace
	local fall = TweenService:Create(rock, TweenInfo.new(warning, Enum.EasingStyle.Quad, Enum.EasingDirection.In), {
		Position = point + Vector3.new(0, ROCK_SIZE / 2, 0),
	})
	fall.Completed:Connect(function()
		land(rock, point)
	end)
	fall:Play()
end)

print("[DodgeFeel] ready")
```

What it does: the ring closes while the rock falls, so both end at the same moment. The dash has its own cooldown, because `Dash.Start` has none.

## Check that it works

1. Press **Play** in Studio. Output shows `[FallingRocks] ready` and `[DodgeFeel] ready`, and no red errors.
2. Every 3 seconds a red ring appears under you. An outer ring closes onto it, a rock lands, "BONK!" pops up and the rock wobbles.
3. Stand still: Output shows `[FallingRocks] hit <YourName>`.
4. Walk and press **Q** when the ring appears. Output shows `[DodgeFeel] dash`, the character shoots forward and no `hit` line follows.
5. Put a wall (an anchored Part) in the place and dash straight at it, then at an angle. The character stops in front of it, or slides along it. It does not bounce back.

## Common mistakes

| Wrong | Right | Why |
|---|---|---|
| `Gaxia.Dash.Start()` in a Script | In a LocalScript | A player's own client moves its character. `Gaxia.Dash` is nil on the server. |
| A dash with no cooldown | Check the time first, as `dash()` does | `Dash.Start` replaces the running dash: a player who spams it never slows down. |
| The client tells the server "I was not hit" | The server checks the distance itself | An exploiter would never be hit. |
| `Spring.new(...)` for a wobble | `Spring.Bouncy(...)` | `Spring.new` glides to its target and never passes it. |
| `ShowWord(playerText, ...)` with text a player typed | Filter it on the server first (`TextService`) | Roblox requires filtering for text players write. |

## Change it

- A word over a character's head: `Gaxia.Effects.ShowWord("+10", character.Head)`. A "!" that stays there: add `{ Rise = 0, Tilt = 0, Time = 0.5 }`. Thai text works.
- Dash in a fixed direction: `Gaxia.Dash.Start(Vector3.new(0, 0, -1))`. End it early (the player was hit): `Gaxia.Dash.Stop()`.
- An attack that is cancelled: `local hide = Gaxia.Effects.ShowLanding(point, 1.2)`, later `hide()`. On a slope pass a CFrame whose up side points out of the ground.
- Bounce feel: a higher frequency (second number) is faster. A lower damping (third number) wobbles longer: 0.1 is jelly, 0.4 a few bounces, 1 none.
- Music with its own volume and speed (package `Sound`): `Gaxia.Sound.PlayMusic("rbxassetid://<id>", 1, { volume = 0.4, PlaybackSpeed = 1.1 })`. The player's music volume (`SetCategoryVolume`) still scales it.
- A long or fast dash with `AntiCheat`: 0.25 seconds with a 1 second cooldown is not flagged. For a dash of 0.5 seconds or more, tell the server first and let it allow the dash: `GaxiaServer.AntiCheat.Whitelist(player, "Speed", 1)`, and also `"Teleport"` near 100 studs per second. Check the cooldown on the server too.

## See also

- [API: Dash](../api/Dash.md) · [API: Effects](../api/Effects.md) · [API: Spring](../api/Spring.md) · [API: Sound](../api/Sound.md) · [API: Input](../api/Input.md)
- [Effects, sounds and camera shake](effects-and-feel.md) · [Anti-cheat](anticheat-and-bans.md) · [Combat and NPCs](combat-and-npcs.md)
