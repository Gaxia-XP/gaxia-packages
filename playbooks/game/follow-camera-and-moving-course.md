# Follow the player along a course: turning camera, glassy walls, moving parts

> The camera follows the player and turns where the course turns. A wall in the way turns glassy. A platform and a steam jet run by the clock, the same for everyone. A model lies over the grey platform once it has loaded.

**Use this when** the user asks for: "follow camera", "camera that turns with the level", "camera zones", "see through walls", "fade walls in front of the player", "moving platform", "timed trap", "grey-box then models", "on-screen action button", "hide the jump button" (ไทย: "กล้องตามตัว", "กล้องหันตามด่าน", "กำแพงบังกล้อง", "กำแพงใส", "แพลตฟอร์มเลื่อน", "กับดักเปิดปิดตามเวลา", "วางโมเดลทับบล็อกเทา", "ปุ่มบนจอ", "ซ่อนปุ่มกระโดด").
**Packages:** `Camera`, `SeeThrough`, `ClockMotion`, `Skin`, `Input`, `Player`. The scripts stop with a clear message if one is missing.
**You will create:** a Script `ServerScriptService/CourseBuilder` and a LocalScript `StarterPlayer/StarterPlayerScripts/CourseView`.

| Function | What it does |
|---|---|
| `Gaxia.Camera.StartRig({ Follow, Areas })` | Follows the player. Parts tagged `CameraArea` set `Yaw`, `Pitch` and `Zoom` where they lie. |
| `Gaxia.SeeThrough.Start()` | Parts tagged `SeeThrough` turn glassy while they hide the player. |
| `Gaxia.ClockMotion.Swing` / `IsOn` | Where a platform is, and whether a trap is on, at a time. |
| `Gaxia.Skin.Cover` / `Follow` | Hides a grey part once its model has loaded; keeps the model on a moving part. |
| `Gaxia.Input.AddButton(name, button)` | An on-screen button that is held like a key. |

The pattern: the **server** builds the parts and decides who is hurt. Each **client** shows the course and moves its own copy of the platform. Both read the same clock, `workspace:GetServerTimeNow()`, so the moving platform and the steam need no messages.

## Step 1 — Build the course and run it on the server

Create a **Script** in **ServerScriptService** named **CourseBuilder**. Paste this whole block into it:

```lua
-- Script: ServerScriptService/CourseBuilder
local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Gaxia = require(game:GetService("ReplicatedStorage").__GaxPkgs)
local GaxiaServer = require(game:GetService("ServerStorage").__GaxPkgs_Server)

assert(Gaxia.IsInstalled("ClockMotion") and GaxiaServer.IsInstalled("Player"), "CourseBuilder needs the ClockMotion and Player packages: install them (playbooks/start/01-install-packages.md)")
local ClockMotion = Gaxia.ClockMotion

local course = Instance.new("Folder")
course.Name = "Course"
local function part(name: string, size: Vector3, at: Vector3, tag: string?): Part
	local p = Instance.new("Part")
	p.Name, p.Size, p.Position, p.Anchored = name, size, at, true
	if tag then
		CollectionService:AddTag(p, tag)
	end
	p.Parent = course
	return p
end
-- Tells the AntiCheat first: it flags ("Combat") every loss of health it was not told about.
local function hurt(humanoid: Humanoid, damage: number)
	local combat = if GaxiaServer.IsInstalled("AntiCheat") then GaxiaServer.AntiCheat.Combat else nil
	if combat then
		combat.RegisterDamage(humanoid, damage)
	end
	humanoid:TakeDamage(damage)
end
-- A camera area: an unseen box over the ground. Yaw in degrees, Zoom in studs.
local function cameraArea(size: Vector3, at: Vector3, yaw: number, zoom: number)
	local area = part("Area", size, at, "CameraArea")
	area.Transparency, area.CanCollide, area.CanQuery, area.CanTouch = 1, false, false, false
	area:SetAttribute("Yaw", yaw)
	area:SetAttribute("Zoom", zoom)
end
part("Start", Vector3.new(20, 2, 60), Vector3.new(0, 20, -30))
part("Wall", Vector3.new(10, 12, 2), Vector3.new(0, 27, -20), "SeeThrough")
part("Turn", Vector3.new(60, 2, 20), Vector3.new(60, 20, -50))
cameraArea(Vector3.new(20, 1, 40), Vector3.new(0, 20, -20), 0, 30) -- looks along -Z
cameraArea(Vector3.new(80, 1, 20), Vector3.new(50, 20, -50), -90, 24) -- looks along +X
local spawnPoint = Instance.new("SpawnLocation")
spawnPoint.Size, spawnPoint.Position, spawnPoint.Anchored = Vector3.new(6, 1, 6), Vector3.new(0, 21.5, -5), true
spawnPoint.Parent = course
for _, other in workspace:GetDescendants() do -- the Baseplate may have a spawn of its own, below the course
	if other:IsA("SpawnLocation") then
		other.Enabled = other == spawnPoint
	end
end
-- The platform between the two floors. The clients move it, each one its own copy.
local platform = part("Platform", Vector3.new(8, 1, 8), Vector3.new(14, 20.5, -50))
platform:SetAttribute("Base", platform.Position)
platform:SetAttribute("By", Vector3.new(12, 0, 0))
platform:SetAttribute("Period", 8)
-- The steam jet: on for 2 seconds, off for 2. The clients read On and Off to show it.
local steam = part("Steam", Vector3.new(6, 8, 6), Vector3.new(60, 25, -50))
steam.CanCollide, steam.CanTouch, steam.Transparency = false, false, 0.5
steam:SetAttribute("On", 2)
steam:SetAttribute("Off", 2)
course.Parent = workspace
RunService.Heartbeat:Connect(function(dt: number)
	local on = ClockMotion.IsOn(2, 2, workspace:GetServerTimeNow())
	for _, player in Players:GetPlayers() do
		local character = player.Character
		local root = if character then character:FindFirstChild("HumanoidRootPart") else nil
		local humanoid = if character then character:FindFirstChildOfClass("Humanoid") else nil
		if humanoid and root and root:IsA("BasePart") then
			if root.Position.Y < 12 then
				GaxiaServer.Player.Teleport(player, CFrame.new(0, 25, -5)) -- fell off: back to the start
			elseif on and (root.Position - steam.Position).Magnitude < 5 then
				hurt(humanoid, 40 * dt)
			end
		end
	end
end)
print("[CourseBuilder] ready")
```

What it does: it builds two floors with a gap, a platform, a wall and a steam jet, in an empty Baseplate. The server hurts players in the steam and brings back who falls.

## Step 2 — Camera, glass and models on the client

Create a **LocalScript** in **StarterPlayer → StarterPlayerScripts** named **CourseView**:

```lua
-- LocalScript: StarterPlayer/StarterPlayerScripts/CourseView
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Gaxia = require(game:GetService("ReplicatedStorage").__GaxPkgs)

for _, package in { "Camera", "SeeThrough", "ClockMotion", "Skin", "Input" } do
	assert(Gaxia.IsInstalled(package), `CourseView needs the {package} package: install it (playbooks/start/01-install-packages.md)`)
end
local player = Players.LocalPlayer
local course = workspace:WaitForChild("Course")
local platform = course:WaitForChild("Platform") :: Part
local steam = course:WaitForChild("Steam") :: Part

-- 1. The camera follows the player. The areas turn it; a respawn is shown at once.
local lastSeen = Vector3.new(0, 23, -5)
Gaxia.Camera.StartRig({
	Pitch = 30,
	Yaw = 0,
	Fov = 60,
	Zoom = { Min = 10, Max = 40, Start = 30 },
	Smoothing = 12,
	SnapDistance = 40,
	Areas = { Blend = 12 },
	Follow = function(): Vector3
		local character = player.Character
		local root = if character then character:FindFirstChild("HumanoidRootPart") else nil
		if root and root:IsA("BasePart") then
			lastSeen = root.Position
		end
		return lastSeen
	end,
})
-- 2. Parts tagged SeeThrough turn glassy while they hide the player.
Gaxia.SeeThrough.Start()

-- 3. The platform follows the clock. Its velocity carries who stands on it.
local base = platform:GetAttribute("Base") :: Vector3
local by = platform:GetAttribute("By") :: Vector3
local period = platform:GetAttribute("Period") :: number
RunService.PreSimulation:Connect(function(dt: number)
	local now = workspace:GetServerTimeNow()
	platform.Position = Gaxia.ClockMotion.Swing(base, by, period, now)
	platform.AssemblyLinearVelocity = Gaxia.ClockMotion.SwingVelocity(base, by, period, now, dt)
end)

-- 4. A model over the grey platform. Use your own MeshPart here.
local deck = Instance.new("Part")
deck.Size, deck.Color, deck.Material = platform.Size + Vector3.new(0.2, 0.2, 0.2), Color3.fromRGB(200, 140, 80), Enum.Material.WoodPlanks
deck.Anchored, deck.CanCollide, deck.CanQuery, deck.CanTouch = true, false, false, false
deck.Parent = workspace
Gaxia.Skin.Follow(deck, platform, CFrame.identity)
Gaxia.Skin.Cover(deck, { platform }, function(loaded: boolean)
	print(`[CourseView] platform model loaded: {loaded}`)
end)

-- 5. The steam shows by the clock, exactly when the server's steam hurts.
RunService.RenderStepped:Connect(function()
	local on, off = steam:GetAttribute("On"), steam:GetAttribute("Off")
	if type(on) == "number" and type(off) == "number" then
		steam.Transparency = if Gaxia.ClockMotion.IsOn(on, off, workspace:GetServerTimeNow()) then 0.4 else 0.95
	end
end)

-- 6. A WAVE button on the screen: the same action as the E key.
local gui = Instance.new("ScreenGui")
gui.Name = "CourseGui"
gui.ResetOnSpawn = false
gui.Parent = player:WaitForChild("PlayerGui")
local button = Instance.new("TextButton")
button.Text, button.TextSize = "WAVE", 20
button.Size, button.Position, button.AnchorPoint = UDim2.fromOffset(90, 90), UDim2.new(1, -130, 1, -24), Vector2.one
button.Parent = gui
Gaxia.Input.Bind("Wave", { Enum.KeyCode.E, Enum.KeyCode.ButtonX }, function(_name: string, state: "Begin" | "End")
	button.BackgroundColor3 = if state == "Begin" then Color3.fromRGB(90, 200, 120) else Color3.fromRGB(163, 162, 165)
end)
Gaxia.Input.AddButton("Wave", button)
print("[CourseView] ready")
```

## Check that it works

1. Press **Play**. Output shows `[CourseBuilder] ready`, `[CourseView] ready`, `[CourseView] platform model loaded: true` and no red errors.
2. Walk forward past the wall: it turns glassy while it hides you, and solid again when it does not.
3. Walk to the end of the first floor and to the right: the camera turns a quarter and comes closer.
4. Stand on the wooden platform. It carries you over the gap and rests at both ends. Fall into the gap: you are back at the start.
5. The steam hurts only while it shows. For the first seconds after a spawn it does not hurt: Roblox gives each new character a ForceField.
6. Hold **E**, then the **WAVE** button: it is green for as long as you hold.

## Common mistakes

| Wrong | Right | Why |
|---|---|---|
| `os.clock()` or `tick()` for `ClockMotion` | `workspace:GetServerTimeNow()` on both sides | Each device has its own `os.clock()`. |
| Moving the platform on the server and on the client | Move it in one place, from the clock | The server's copy arrives late and pulls the part back. |
| Camera areas with a gap wider than `Blend` | Let areas touch or overlap | In a gap the view stays as it was, then turns late. |
| Tagging the floor `SeeThrough` with no attribute | Give it the attribute `SeeThrough` = `"Under"` | Then it stays solid while the player stands on it. |
| A `Skin` model with `CanCollide` on | Turn off `CanCollide`, `CanQuery`, `CanTouch` | The grey part is the collider. |

## Change it

- To hide Roblox's jump button when you show your own: `local show = Gaxia.Input.HideJumpButton()`. Then make yours jump, or phones cannot: `Gaxia.Input.Bind("Jump", {}, function(_name, state) if state == "Begin" and humanoid.FloorMaterial ~= Enum.Material.Air then humanoid:ChangeState(Enum.HumanoidStateType.Jumping) end end)` and `Gaxia.Input.AddButton("Jump", jumpButton)`.
- To keep a long body in view: `SeeThrough.Start({ Points = function() return { head.Position, tail.Position } end })`.
- To read a quick tap in a simulation step: `Gaxia.Input.IsHeld("Wave", 0.05)`.
- To hide the server's corrections of something you predict (Server Authority), install `Smoother`, then every frame draw at the result:
  `model.Position = smoother:Step(root.Position, root.AssemblyLinearVelocity, dt)`. Make one with `Gaxia.Smoother.new()`. Call `smoother:Clear()` when you respawn it.
- To judge a long performance test, use package `Perf`: `local meter = Gaxia.RateMeter.new(30)`, then `meter:Add(Gaxia.Perf.GetFPS())` once a second. `meter.Lowest` is the worst minute.

## See also

- [API: Camera](../api/Camera.md) · [API: SeeThrough](../api/SeeThrough.md) · [API: ClockMotion](../api/ClockMotion.md) · [API: Skin](../api/Skin.md) · [API: Input](../api/Input.md) · [API: Smoother](../api/Smoother.md) · [API: Perf](../api/Perf.md)
- [Obby checkpoints](obby-checkpoints.md) · [Hitboxes](hitboxes.md) · [Top-down camera](top-down-camera-and-building.md)
