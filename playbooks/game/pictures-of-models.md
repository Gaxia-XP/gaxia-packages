# 3D pictures of items on shop cards

> Every card in a shop or inventory shows a real 3D picture of its item, always in the middle and always filling the card.

**Use this when** the user asks for: "item preview", "3D icon", "ViewportFrame", "show the model in the shop", "portrait of a unit" (ไทย: "ภาพตัวอย่างของในร้าน", "รูปไอเทม 3 มิติ", "โชว์โมเดลในการ์ด", "รูปตัวละครบนปุ่ม").
**Packages:** client: `Portrait`. The LocalScript below stops with a clear message if it is missing.
**You will create:** a Script `ServerScriptService/ShowcaseModels` and a LocalScript `StarterPlayer/StarterPlayerScripts/ItemCards`.

## Step 1 — Put the models where clients can see them

Create a **Script** in **ServerScriptService** named **ShowcaseModels**. In a real game you put your own models in the folder instead.

```lua
-- Script: ServerScriptService/ShowcaseModels
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local folder = Instance.new("Folder")
folder.Name = "ShowcaseModels"
local function item(name: string, size: Vector3, color: Color3, shape: Enum.PartType)
	local part = Instance.new("Part")
	part.Name = name
	part.Size = size
	part.Color = color
	part.Shape = shape
	part.Anchored = true
	part.Parent = folder
end
item("Pumpkin", Vector3.new(6, 6, 6), Color3.fromRGB(230, 130, 40), Enum.PartType.Ball)
item("Sword", Vector3.new(0.4, 9, 1), Color3.fromRGB(190, 200, 215), Enum.PartType.Block)
item("Crate", Vector3.new(2, 2, 2), Color3.fromRGB(150, 105, 65), Enum.PartType.Block)
folder.Parent = ReplicatedStorage
print("[ShowcaseModels] ready")
```

## Step 2 — Draw the cards

Create a **LocalScript** in **StarterPlayer → StarterPlayerScripts** named **ItemCards**:

```lua
-- LocalScript: StarterPlayer/StarterPlayerScripts/ItemCards
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Gaxia = require(ReplicatedStorage.__GaxPkgs)
assert(Gaxia.IsInstalled("Portrait"), "ItemCards needs the Portrait package: install it (playbooks/start/01-install-packages.md)")

local gui = Instance.new("ScreenGui")
gui.Name = "ItemCards"
gui.ResetOnSpawn = false
gui.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")

local models = ReplicatedStorage:WaitForChild("ShowcaseModels")
for index, name in { "Pumpkin", "Sword", "Crate" } do
	local picture = Instance.new("ViewportFrame")
	picture.Name = name
	picture.Position = UDim2.new(0, 20 + (index - 1) * 130, 0.5, 0)
	picture.Size = UDim2.fromOffset(120, 120)
	picture.BackgroundColor3 = Color3.fromRGB(45, 52, 70)
	picture.Parent = gui
	Gaxia.Portrait.Show(picture, models:WaitForChild(name) :: BasePart)
end

-- The player's own character, framed by the body: a long tool does not make it small.
local me = Instance.new("ViewportFrame")
me.Name = "Me"
me.Position = UDim2.new(0, 410, 0.5, 0)
me.Size = UDim2.fromOffset(90, 160)
me.BackgroundColor3 = Color3.fromRGB(70, 52, 45)
me.Parent = gui
local player = Players.LocalPlayer
local character = player.Character or player.CharacterAdded:Wait()
task.wait(1) -- clothes and hair arrive a moment later
Gaxia.Portrait.Show(me, character, { Fit = "Body", Yaw = 20, Pitch = 5 })
print("[ItemCards] ready")
```

## Check that it works

1. Press **Play**. Output shows `[ShowcaseModels] ready` and `[ItemCards] ready`, and no red errors.
2. A big pumpkin, a long sword and a small crate all fill their cards, and nothing is cut off.
3. The fourth card shows your character from the front, a little from the side.

## Common mistakes

| Wrong | Right | Why |
|---|---|---|
| A camera distance per item | `Portrait.Show` | It fits any size and any card, also after the screen turns. |
| `Show` with a function and no `Key` | Give a `Key` | Without it nobody can tell whether the picture is there already. |
| Painting the model in ReplicatedStorage | `Prepare = function(copy) … end` | `Prepare` changes the copy only. Give each colour its own `Key`. |
| A picture that changes with the model | Call `Show` again with a new `Key` | A picture is a copy of that moment. |
| Hundreds of pictures at once | Only the cards on the screen | Each ViewportFrame is drawn by itself. |

## Change it

- The angle: `Yaw` (0 = from the front) and `Pitch` (down). Flat like an icon: `FieldOfView = 10`.
- More room around it: `Margin = 0.15`.
- A model that must be loaded first: `Portrait.Show(picture, function() return loadModel(id) end, { Key = id })`. It waits, and returns `false` when the card asked for something else meanwhile.
- An empty card: `Gaxia.Portrait.Clear(picture)`.

## See also

- [API: Portrait](../api/Portrait.md) · [Shop](shop.md) · [Items and inventory](items-and-inventory.md) · [UI](ui.md)
