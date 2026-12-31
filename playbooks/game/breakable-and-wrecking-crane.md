# Structures that break, a repair tool, and a wrecking crane

> A wall breaks where a swinging ball hits it. What nothing holds up falls. Players put loose blocks back, and a player drives the crane.

**Use this when** the user asks for: "destructible building", "break the wall", "wrecking ball", "crane", "demolition", "parts fall when the support is gone", "repair tool", "rebuild the wall" (ไทย: "กำแพงพังได้", "สิ่งก่อสร้างพัง", "ลูกตุ้ม", "เครน", "ทุบตึก", "ซ่อมกำแพง", "เครื่องมือซ่อม", "ของร่วงเมื่อไม่มีอะไรรองรับ").
**Packages:** `Breakable` and `WreckingCrane`. The scripts below stop with a clear message if one is missing. You can use either one alone.
**You will create:** a Script `ServerScriptService/Demolition` and a LocalScript `StarterPlayer/StarterPlayerScripts/DemolitionControls`.

| Function | What it does |
|---|---|
| `Breakable.new(parts, { Holders, Strength })` | Joins parts that stand face to face. From then on they can break. |
| `structure:HitAhead(ball, dt)` | Breaks what the ball is about to hit. Fast balls do not jump through thin walls. |
| `structure:RepairBy(player, part)` | Puts a loose part back, after checking distance and cooldown. |
| `WreckingCrane.new({ Hub, Tip, Ball, Rope })` | Takes over a crane model and moves it on the server. |

## Step 1 — The wall and the crane on the server

Create a **Script** in **ServerScriptService** named **Demolition**. Paste this whole block into it:

```lua
-- Script: ServerScriptService/Demolition
local Players = game:GetService("Players")
local Gaxia = require(game:GetService("ReplicatedStorage").__GaxPkgs)
local GaxiaServer = require(game:GetService("ServerStorage").__GaxPkgs_Server)

assert(GaxiaServer.IsInstalled("Breakable"), "Demolition needs the Breakable package: install it (playbooks/start/01-install-packages.md)")
assert(GaxiaServer.IsInstalled("WreckingCrane"), "Demolition needs the WreckingCrane package: install it (playbooks/start/01-install-packages.md)")
local Net = Gaxia.Net
local AT = Vector3.new(0, 0, -60) -- where the wall stands; the floor's top is at Y = 1

local function part(name: string, size: Vector3, position: Vector3, color: Color3, parent: Instance): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Size = size
	p.Position = position
	p.Anchored = true
	p.Color = color
	p.Parent = parent
	return p
end

-- 1. The floor holds the wall. It stays anchored.
local floor = part("DemolitionFloor", Vector3.new(60, 1, 60), AT + Vector3.new(0, 0.5, 0), Color3.fromRGB(110, 115, 125), workspace)
local wall = Instance.new("Folder")
wall.Name = "Wall"
wall.Parent = workspace

-- 2. The crane: only the hub is anchored. The arm and the tip are welded to it, the ball hangs on a rope.
local crane = Instance.new("Model")
crane.Name = "Crane"
local yellow = Color3.fromRGB(240, 180, 40)
local hub = part("Hub", Vector3.new(4, 4, 4), AT + Vector3.new(0, 42, 42), yellow, crane)
local arm = part("Arm", Vector3.new(2, 2, 34), hub.Position + Vector3.new(0, 0, -17), yellow, crane)
local tip = part("Tip", Vector3.new(2, 1, 2), hub.Position + Vector3.new(0, -1.5, -34), yellow, crane)
part("Mast", Vector3.new(3, 40, 3), AT + Vector3.new(0, 20, 42), yellow, crane)
local ball = part("Ball", Vector3.new(7, 7, 7), tip.Position - Vector3.new(0, 12, 0), Color3.fromRGB(60, 60, 70), crane)
ball.Shape = Enum.PartType.Ball
ball.CustomPhysicalProperties = PhysicalProperties.new(4, 0.3, 0.2)
for _, piece in { arm, tip } do
	local weld = Instance.new("WeldConstraint")
	weld.Part0, weld.Part1 = hub, piece
	weld.Parent = piece
	piece.Anchored = false
end
local top, bottom = Instance.new("Attachment"), Instance.new("Attachment")
top.Parent, bottom.Parent = tip, ball
local rope = Instance.new("RopeConstraint")
rope.Attachment0, rope.Attachment1 = top, bottom
rope.Visible = true
rope.Parent = ball
crane.Parent = workspace
local driver = GaxiaServer.WreckingCrane.new({ Hub = hub, Tip = tip, Ball = ball, Rope = rope, LookAt = AT, RopeMin = 12, RopeMax = 38 })

-- 3. A new wall and a new structure for every round.
type Structure = typeof(GaxiaServer.Breakable.new({}, { Holders = {} }))
local current: Structure? = nil
local function newRound()
	if current then current:Destroy() end
	wall:ClearAllChildren()
	local blocks: { BasePart } = {}
	for x = -3, 3 do
		for y = 0, 4 do
			local block = part("Block", Vector3.new(4, 4, 4), AT + Vector3.new(x * 4, y * 4 + 3, 0), Color3.fromRGB(180, 120 - y * 10, 80), wall)
			table.insert(blocks, block)
		end
	end
	local structure = GaxiaServer.Breakable.new(blocks, { Holders = { floor }, Strength = 18, LooseSeconds = 12 })
	structure.Loosened:Connect(function(block, by)
		print(`[Demolition] {block.Name} came loose, hit by {if by then by.Name else "nothing"}`)
	end)
	current = structure
end
driver.BeforePhysics:Connect(function(movingBall, dt)
	if current then current:HitAhead(movingBall, dt) end
end)

-- 4. What clients may ask for. The crane and the structure check everything.
Net.OnServer("CraneInput", function(player: Player, turn: any, hoist: any, swing: any)
	driver:Input(player, turn, hoist, swing)
end, { rate = 30, burst = 40 })
Net.Server.RegisterFunction("RepairBlock", {
	schema = function(payload: any): boolean
		if type(payload) ~= "table" or typeof(payload.part) ~= "Instance" then return false end
		return (payload.part :: Instance):IsA("BasePart")
	end,
	validate = function(): boolean
		return current ~= nil
	end,
	handler = function(context: any, payload: any): string
		if not current then return "Stopped" end
		local ok, reason = current:RepairBy(context.player, payload.part)
		return if ok then "ok" else tostring(reason)
	end,
	allowInstances = true,
	rate = 5,
})

-- 5. Who drives: whoever asks first, held in place meanwhile. Without a driver, the server steers.
local function drive(player: Player, wants: boolean)
	local character = player.Character
	local root = if character then character:FindFirstChild("HumanoidRootPart") :: BasePart? else nil
	if wants and root and driver:GetDriver() == nil then
		driver:Take(player)
	elseif not wants and driver:GetDriver() == player then
		driver:Take(nil)
	end
	local drives = driver:GetDriver() == player
	if root then root.Anchored = drives end -- the keys that drive also walk
	player:SetAttribute("DrivesCrane", drives)
end
Net.OnServer("DriveCrane", function(player: Player, wants: any)
	drive(player, wants == true)
end, { rate = 2, burst = 4 })
Players.PlayerRemoving:Connect(function(player)
	drive(player, false)
end)
driver:Take(nil)
newRound()
print("[Demolition] ready")

local roundEnds = os.clock() + 90
while true do
	task.wait(0.1)
	if driver:IsServerDriven() then
		driver:SteerTo(AT + Vector3.new(math.sin(os.clock()) * 10, 6, 0))
	end
	if os.clock() > roundEnds then
		roundEnds = os.clock() + 90
		newRound()
	end
end
```

What it does: `BeforePhysics` runs before the engine moves the ball. `HitAhead` frees the blocks in its way at that moment, so the ball goes through instead of bouncing off.

## Step 2 — The driver's controls and the repair tool

Create a **LocalScript** in **StarterPlayer → StarterPlayerScripts** named **DemolitionControls**:

```lua
-- LocalScript: StarterPlayer/StarterPlayerScripts/DemolitionControls
local Players = game:GetService("Players")
local Gaxia = require(game:GetService("ReplicatedStorage").__GaxPkgs)
assert(Gaxia.IsInstalled("Breakable"), "DemolitionControls needs the Breakable package: install it (playbooks/start/01-install-packages.md)")
assert(Gaxia.IsInstalled("WreckingCrane"), "DemolitionControls needs the WreckingCrane package: install it (playbooks/start/01-install-packages.md)")

local player = Players.LocalPlayer
local gui = Instance.new("ScreenGui")
gui.Name = "Demolition"
gui.ResetOnSpawn = false
gui.Parent = player:WaitForChild("PlayerGui")
local function button(text: string, x: number): TextButton
	local b = Instance.new("TextButton")
	b.Name = text
	b.Text = text
	b.TextScaled = true
	b.AnchorPoint = Vector2.new(0.5, 1)
	b.Position = UDim2.new(0.5, x, 1, -20)
	b.Size = UDim2.fromOffset(90, 60)
	b.Parent = gui
	return b
end
local stick = Instance.new("Frame") -- drag left and right in it
stick.Name = "Stick"
stick.AnchorPoint = Vector2.new(0.5, 1)
stick.Position = UDim2.new(0.5, -250, 1, -20)
stick.Size = UDim2.fromOffset(160, 60)
stick.Active = true
stick.Parent = gui
local knob = Instance.new("Frame")
knob.AnchorPoint = Vector2.new(0.5, 0.5)
knob.Position = UDim2.fromScale(0.5, 0.5)
knob.Size = UDim2.fromOffset(50, 50)
knob.BackgroundColor3 = Color3.fromRGB(240, 180, 40)
knob.Parent = stick
local up, down, swing = button("Up", -110), button("Down", -10), button("Swing", 90)
local repair, driving = button("Repair", 190), button("Drive", 290)

-- 1. The crane, while this player drives it. Also A and D, W and S, Space.
type Controls = typeof(Gaxia.WreckingCrane.StartControls({ Send = function() end }))
local controls: Controls? = nil
local function driveOrNot()
	local drives = player:GetAttribute("DrivesCrane") == true
	if drives and not controls then
		controls = Gaxia.WreckingCrane.StartControls({
			Stick = stick, Knob = knob, Up = up, Down = down, Swing = swing,
			Send = function(turn, hoist, push)
				Gaxia.Net.FireServer("CraneInput", turn, hoist, push)
			end,
			OnUsed = function(control)
				print(`[DemolitionControls] used {control}`)
			end,
		})
	elseif not drives and controls then
		controls:Destroy()
		controls = nil
	end
end
player:GetAttributeChangedSignal("DrivesCrane"):Connect(driveOrNot)
driving.Activated:Connect(function()
	Gaxia.Net.FireServer("DriveCrane", player:GetAttribute("DrivesCrane") ~= true)
end)
driveOrNot()

-- 2. The repair tool: take it out, then click or tap an outlined block.
local aim = Gaxia.Breakable.StartAim({
	Folder = workspace:WaitForChild("Wall"),
	OnPick = function(block)
		local result = Gaxia.Net.Client.Invoke("RepairBlock", { part = block })
		print(`[DemolitionControls] repair: {if result.ok then result.data else result.code}`)
	end,
})
repair.Activated:Connect(function()
	aim:SetActive(not aim:IsActive())
	repair.BackgroundColor3 = if aim:IsActive() then Color3.fromRGB(120, 220, 140) else Color3.fromRGB(163, 162, 165)
end)
print("[DemolitionControls] ready")
```

## Check that it works

1. Press **Play**. Output shows `[Demolition] ready` and `[DemolitionControls] ready`, and no red errors. A wall and a crane stand in front of the spawn. The server steers the crane, and blocks come loose.
2. Press **Drive**: your character stands still and the crane is yours. Hold **S** to let the ball down, **A** and **D** to turn, and press **Space** when the ball swings towards the wall. Output names the blocks that come loose.
3. Hit the bottom row: the blocks above fall too, unless they still hang on their neighbours.
4. Press **Drive** again, then **Repair**, and walk up to a loose block that lies near its place. It gets a green outline. Click it: it jumps back, and Output shows `repair: ok`.
5. Click another one at once: `repair: Cooldown`. Stand in the gap: `repair: SomeoneThere`.
6. Loose blocks are gone after 12 seconds. After 90 seconds a new wall stands there.
7. **Test → Clients and Servers → 2 players**: while one drives, **Drive** does nothing for the other. Close the driver's client: the server steers again.

## Common mistakes

| Wrong | Right | Why |
|---|---|---|
| `ball.Touched` to break blocks | `HitAhead` in `BeforePhysics` | `Touched` comes after the ball has bounced, and misses thin parts when it is fast. |
| An anchored arm or tip | Weld them to the hub, `Anchored = false` | They would stay where they are when the hub turns. |
| A driver who can walk | `Anchored = true` on their root, or a seat | W, A, S, D and Space also move the character. |
| The ball hangs right in front of the wall | About 8 studs before it | Without room to swing it only leans on the wall, too slow to break anything. |
| No `Destroy` at the end of a round | `structure:Destroy()`, then clear the folder | Loose blocks and joints would pile up round after round. |
| The client says "I repaired it" | `RepairBy` on the server | A cheater would repair everything from anywhere. |
| A picture glued to a block with its own Anchored part | Weld it to the block | It would hang in the air when the block falls. |

## Change it

- Materials: `Strength = function(block) return if block.Material == Enum.Material.Metal then 40 else 16 end`.
- An explosion or a pickaxe: `structure:HitPart(block, 30)`.
- Dust and sound: `structure.Hit:Connect(function(block, position, speed) … end)`.
- Loose blocks that players walk through: make a collision group and pass `LooseGroup = "Debris"`.
- How much is left: `local standing, all = structure:Count()`. Freeze it at the end of the round: `structure:Stop()`.
- A driver who does nothing: `if driver:GetIdleTime() > 15 then driver:Take(nil) end`.
- Terrain is no holder: put a thin, invisible, anchored part on it.

## See also

- [API: Breakable](../api/Breakable.md) · [API: WreckingCrane](../api/WreckingCrane.md)
- [Bots, and turns in a special role](bots-and-role-turns.md) · [Building on a grid](top-down-camera-and-building.md) · [Effects and feel](effects-and-feel.md)
