# Make a 2D game seen from the side

> A level drawn with pictures on the screen: the server runs the fight, every device shows it smoothly, and the player drags a card onto the ground to place a shooter.

**Use this when** the user asks for: "2D game", "side view", "side scroller", "sprite sheet", "drag a card onto the field", "speed x2 button", "pause the fight" (ไทย: "เกม 2D", "มุมมองด้านข้าง", "สไปรต์", "ลากการ์ดไปวาง", "ปุ่มเร่ง x2", "หยุดเกมชั่วคราว").
**Packages:** `SideView`, `Sprite`, `Playback`, `Pointer`. Each script stops with a clear message if one is missing.
**You will create:** a Script `ServerScriptService/SideFight` and a LocalScript `StarterPlayer/StarterPlayerScripts/SideFightView`.

How it works:

- The server alone runs the fight: positions are plain numbers (x to the right, y up, in studs). No parts are used.
- 10 times a second it sends each player a **snapshot**: the time, where everything is, and what happened since the last one.
- `Playback` shows the snapshots a moment late. Movement is smooth, and a shot starts early enough to land when it hits.

## Step 1 — Run the fight on the server

Create a **Script** in **ServerScriptService** named **SideFight**:

```lua
-- Script: ServerScriptService/SideFight
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Gaxia = require(game:GetService("ReplicatedStorage").__GaxPkgs)

local Net = Gaxia.Net

local LEVEL_WIDTH = 100 -- studs
local WALK_SPEED = 6 -- studs per second
local RANGE = 25
local RELOAD = 1 -- seconds
local SNAPSHOT_EVERY = 0.1 -- seconds
local MAX_SHOOTERS = 5

type Shooter = { id: number, x: number, reload: number }
type Fight = {
	t: number, -- the time of this fight, in seconds
	rate: number, -- 1 normal, 2 twice as fast, 0 paused
	sinceSnapshot: number,
	enemy: { id: number, x: number, hp: number },
	shooters: { Shooter },
	events: { { type: string, x: number, toX: number } },
}

local fights: { [Player]: Fight } = {}

Net.DeclareEvent("SideFightState")

local function step(fight: Fight, dt: number)
	fight.t += dt
	local enemy = fight.enemy
	enemy.x -= WALK_SPEED * dt
	for _, shooter in fight.shooters do
		shooter.reload -= dt
		if shooter.reload <= 0 and enemy.hp > 0 and math.abs(enemy.x - shooter.x) <= RANGE then
			shooter.reload = RELOAD
			enemy.hp -= 1
			-- The hit is now. The client starts the arrow a little earlier.
			table.insert(fight.events, { type = "hit", x = shooter.x, toX = enemy.x })
		end
	end
	if enemy.hp <= 0 or enemy.x < 0 then
		fight.enemy = { id = enemy.id + 1, x = LEVEL_WIDTH, hp = 5 }
	end
end

local function send(player: Player, fight: Fight)
	local shooters: { { id: number, x: number } } = {}
	for i, shooter in fight.shooters do
		shooters[i] = { id = shooter.id, x = shooter.x }
	end
	Net.FireClient(player, "SideFightState", {
		t = fight.t,
		rate = fight.rate,
		enemy = { id = fight.enemy.id, x = fight.enemy.x, hp = fight.enemy.hp },
		shooters = shooters,
		events = fight.events,
	})
	fight.events = {}
end

-- The client asks to place a shooter. The server checks the place and the number.
Net.OnServer("SideFightPlace", function(player: Player, x: any)
	local fight = fights[player]
	if fight == nil or typeof(x) ~= "number" or not (x >= 0 and x <= LEVEL_WIDTH) or #fight.shooters >= MAX_SHOOTERS then
		return
	end
	table.insert(fight.shooters, { id = #fight.shooters + 1, x = x, reload = 0 })
	print(`[SideFight] {player.Name} placed a shooter at {math.floor(x)}`)
end)

-- Normal, twice as fast, paused, and normal again.
Net.OnServer("SideFightRate", function(player: Player)
	local fight = fights[player]
	if fight then
		fight.rate = if fight.rate == 1 then 2 elseif fight.rate == 2 then 0 else 1
		send(player, fight) -- tell it at once
	end
end)

local function onPlayerAdded(player: Player)
	fights[player] = {
		t = 0,
		rate = 1,
		sinceSnapshot = 0,
		enemy = { id = 1, x = LEVEL_WIDTH, hp = 5 },
		shooters = {},
		events = {},
	}
end

Players.PlayerAdded:Connect(onPlayerAdded)
Players.PlayerRemoving:Connect(function(player: Player)
	fights[player] = nil
end)
for _, player in Players:GetPlayers() do
	onPlayerAdded(player)
end

RunService.Heartbeat:Connect(function(dt: number)
	for player, fight in fights do
		if fight.rate > 0 then
			step(fight, dt * fight.rate)
			fight.sinceSnapshot += dt
			if fight.sinceSnapshot >= SNAPSHOT_EVERY then
				fight.sinceSnapshot = 0
				send(player, fight)
			end
		end
	end
end)

print("[SideFight] ready")
```

What it does: one enemy walks from right to left for each player, and shooters hit it. The client sends only where it wants a shooter.

## Step 2 — Draw it and place shooters

Create a **LocalScript** in **StarterPlayer → StarterPlayerScripts** named **SideFightView**:

```lua
-- LocalScript: StarterPlayer/StarterPlayerScripts/SideFightView
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Gaxia = require(game:GetService("ReplicatedStorage").__GaxPkgs)

assert(Gaxia.IsInstalled("SideView"), "SideFightView needs the SideView package: install it (playbooks/start/01-install-packages.md)")
assert(Gaxia.IsInstalled("Sprite"), "SideFightView needs the Sprite package: install it (playbooks/start/01-install-packages.md)")
assert(Gaxia.IsInstalled("Playback"), "SideFightView needs the Playback package: install it (playbooks/start/01-install-packages.md)")
assert(Gaxia.IsInstalled("Pointer"), "SideFightView needs the Pointer package: install it (playbooks/start/01-install-packages.md)")

local Net = Gaxia.Net
local Playback = Gaxia.Playback
local Pointer = Gaxia.Pointer
local SideView = Gaxia.SideView
local Sprite = Gaxia.Sprite

local LEVEL_WIDTH = 100 -- the same as on the server
local STUDS_HIGH = 40 -- how much of the level the screen shows from top to bottom
local GROUND_SHARE = 0.75 -- where the ground is: 0 top of the screen, 1 bottom
local ARROW_TIME = 0.15 -- seconds an arrow flies. At most Delay less two snapshots.

-- Your own sprite sheet, and where the picture is in it: x, y, width, height in pixels.
local SHEET = "rbxasset://textures/ui/GuiImagePlaceholder.png"
local RECT = { 0, 0, 256, 256 }

local screenGui = Instance.new("ScreenGui")
screenGui.Name = "SideFightGui"
screenGui.ResetOnSpawn = false
screenGui.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")

local stage = Instance.new("Frame")
stage.Name = "Stage"
stage.Size = UDim2.fromScale(1, 1)
stage.BackgroundColor3 = Color3.fromRGB(150, 200, 235)
stage.ClipsDescendants = true
stage.Parent = screenGui

local function makeButton(name: string, text: string, position: UDim2): TextButton
	local button = Instance.new("TextButton")
	button.Name = name
	button.Text = text
	button.TextScaled = true
	button.Size = UDim2.fromOffset(110, 64)
	button.Position = position
	button.Parent = screenGui
	return button
end
local card = makeButton("ShooterCard", "Shooter", UDim2.new(0, 12, 1, -76))
local rateButton = makeButton("RateButton", "Speed", UDim2.new(1, -122, 1, -76))
rateButton.Activated:Connect(function()
	Net.FireServer("SideFightRate")
end)

-- ── The camera ──
local camera = SideView.new(1, 1, STUDS_HIGH)
local function resize()
	local size = stage.AbsoluteSize
	local x = camera.x
	camera = SideView.new(size.X, size.Y, STUDS_HIGH, size.Y * GROUND_SHARE)
	camera.x = SideView.ClampX(camera, x, 0, LEVEL_WIDTH)
end
stage:GetPropertyChangedSignal("AbsoluteSize"):Connect(resize)
resize()

-- ── Pictures that stand on the ground ──
local labels: { [string]: ImageLabel } = {}
local drawn: { [string]: boolean } = {}
local function draw(id: string, x: number, y: number, width: number, height: number, flip: boolean?)
	local label = labels[id] or Sprite.new(stage, id, { Image = SHEET, Rect = RECT }, UDim2.new(), UDim2.new(), { Flip = flip })
	labels[id] = label
	label.AnchorPoint = Vector2.new(0.5, 1)
	local scale = SideView.PixelsPerStud(camera)
	local px, py = SideView.ToScreen(camera, x, y)
	label.Position = UDim2.fromOffset(px, py)
	label.Size = UDim2.fromOffset(width * scale, height * scale)
	drawn[id] = true
end

-- ── The fight ──
-- Delay 0.4 s: two snapshots (0.2 s) and the flight of an arrow fit in it.
local playback = Playback.new({
	Delay = 0.4,
	Due = function(event, snapshot)
		return if event.type == "hit" then snapshot.t - ARROW_TIME else snapshot.t
	end,
})
Net.OnClient("SideFightState", function(snapshot: any)
	playback:Push(snapshot, os.clock())
end)

local arrows: { { startAt: number, x: number, toX: number } } = {}
RunService.RenderStepped:Connect(function()
	local sample = playback:Sample(os.clock())
	if sample == nil then
		return
	end
	drawn = {}
	local older, newer = sample.older, sample.newer
	-- The same enemy in both snapshots glides; a new one just appears.
	local from, to = older.enemy, newer.enemy
	local x = if from.id == to.id then from.x + (to.x - from.x) * sample.alpha else from.x
	draw("Enemy", x, 0, 5, 8, true)
	for _, shooter in older.shooters do
		draw(`Shooter{shooter.id}`, shooter.x, 0, 5, 8)
	end
	-- sample.now stands still while the fight is paused, so arrows do too.
	for _, item in sample.due do
		table.insert(arrows, { startAt = sample.now - item.age, x = item.event.x, toX = item.event.toX })
	end
	for i = #arrows, 1, -1 do
		local arrow = arrows[i]
		local share = (sample.now - arrow.startAt) / ARROW_TIME
		if share >= 1 then
			table.remove(arrows, i)
		else
			draw(`Arrow{i}`, arrow.x + (arrow.toX - arrow.x) * share, 5, 2, 1)
		end
	end
	for id, label in labels do
		label.Visible = drawn[id] == true
	end
end)

-- ── Fingers and the mouse ──
Pointer.Configure({ Pinch = false }) -- this game has no zoom: a resting thumb must not end a drag
Pointer.BindButton(card, "ShooterCard")
Pointer.Drag:Connect(function(_position: Vector2, delta: Vector2, owner: string?)
	if owner == nil then
		SideView.Pan(camera, delta.X, 0, LEVEL_WIDTH)
	end
end)
Pointer.DragEnd:Connect(function(position: Vector2, owner: string?, cancelled: boolean)
	if owner == "ShooterCard" and not cancelled then
		local at = position - stage.AbsolutePosition
		local worldX = SideView.ToWorld(camera, at.X, at.Y)
		Net.FireServer("SideFightPlace", worldX)
	end
end)

print("[SideFightView] ready")
```

What it does: it draws the stage each frame, pans when the player drags the level, and places a shooter where the card is dropped.
`SideView` counts pixels from the corner of `stage`, so `stage.AbsolutePosition` is taken away from a press first.

## Check that it works

1. Press **Play**. Output shows `[SideFight] ready` and `[SideFightView] ready`, and no red errors.
2. A picture walks smoothly from right to left. Drag the level: it pans and stops at both ends.
3. Drag the **Shooter** card onto the level. Output shows `[SideFight] <YourName> placed a shooter at <x>`, and it shoots.
4. Press **Speed**: the fight runs twice as fast, then stands still, then goes on.
5. Try a phone in the **Device Emulator**: the same height of the level is seen.

## Common mistakes

| Wrong | Right | Why |
|---|---|---|
| The client decides that a shot hit | The server decides and sends an event | A cheater can send any hit. |
| Drawing `sample.newest` | Glide from `sample.older` to `sample.newer` with `sample.alpha` | The newest snapshot jumps 10 times a second. |
| `Delay = 0.1` with snapshots every 0.1 s | `Delay` of two snapshots or more, plus how early an event starts | One late message makes everything stop and jump. |
| Animating with `os.clock()` | `sample.now` | `os.clock()` goes on while the fight is paused. |
| Placing the card in `DragEnd` without looking at `cancelled` | `if not cancelled` | A phone call or a menu ends the drag too. |
| An offset in pixels for things in the level | Studs, through `SideView.ToScreen` | Pixels differ on every device. |

## Change it

- To place with a tap as well (press the card, then the level): `Pointer.Tap:Connect(function(position, owner) ... end)`; `owner` is `"ShooterCard"` for the card and `nil` for the level.
- For several pictures: one `Rect` for each. A mirrored or cut picture always needs its `Rect`.
- To show the shooter while the card is dragged: move a picture in `Pointer.Drag` when `owner == "ShooterCard"`. When `Pointer.IsTouch()` is true, draw it about 60 pixels higher: a finger hides what is under it.
- To start a new round: add `round = fight.round` to the snapshot and raise it by 1. `Playback` drops what is left of the old round, and `sample.roundChanged` is true once: clear `arrows` then.
- When the player leaves the stage: `playback:Stop()`. Nothing is drawn until a later round starts.
- To show a health bar or a wounded picture: `Sprite.Set(label, picture, { Share = 0.5 })` shows the upper half only.
- To keep the corners of a frame sharp: add `Slice = { left, top, right, bottom }` to its picture.

## See also

- [API: SideView](../api/SideView.md) · [API: Sprite](../api/Sprite.md) · [API: Playback](../api/Playback.md) · [API: Pointer](../api/Pointer.md)
- [Client ↔ server](../start/04-client-server-communication.md) · [Top-down camera and building](top-down-camera-and-building.md) · [Live ops: daily quests and best scores](live-ops.md)
