# Tips for new players

> A new player sees one short tip at a time, with an arrow over the button or place it means. Each tip shows once, and never again after a rejoin.

**Use this when** the user asks for: "tutorial", "tips for new players", "onboarding", "show an arrow to the button", "hint", "how to play" (ไทย: "สอนเล่น", "คำแนะนำผู้เล่นใหม่", "ลูกศรชี้ปุ่ม", "ทูทอเรียล", "บอกวิธีเล่น", "คำใบ้").
**Packages:** `Tips` (it brings `Data`). The scripts below stop with a clear message if it is missing.
**You will create:** a Script `ServerScriptService/TipsServer` and a LocalScript `StarterPlayer/StarterPlayerScripts/FirstSteps`.

## Step 1 — Start the server's half

Create a **Script** in **ServerScriptService** named **TipsServer**. It keeps in the save file which tips a player has seen.

```lua
-- Script: ServerScriptService/TipsServer
local GaxiaServer = require(game:GetService("ServerStorage").__GaxPkgs_Server)
assert(GaxiaServer.IsInstalled("Tips"), "TipsServer needs the Tips package: install it (playbooks/start/01-install-packages.md)")

local _ = GaxiaServer.Tips -- the first use starts it

-- A golden pad to walk to, for the second tip.
local pad = Instance.new("Part")
pad.Name = "GoldPad"
pad.Size = Vector3.new(8, 1, 8)
pad.Position = Vector3.new(30, 0.5, 30)
pad.Anchored = true
pad.Color = Color3.fromRGB(255, 200, 60)
pad.Parent = workspace
print("[TipsServer] ready")
```

## Step 2 — Write the tips

Create a **LocalScript** in **StarterPlayer → StarterPlayerScripts** named **FirstSteps**:

```lua
-- LocalScript: StarterPlayer/StarterPlayerScripts/FirstSteps
local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")
local Gaxia = require(game:GetService("ReplicatedStorage").__GaxPkgs)
assert(Gaxia.IsInstalled("Tips"), "FirstSteps needs the Tips package: install it (playbooks/start/01-install-packages.md)")

local Tips = Gaxia.Tips
local player = Players.LocalPlayer
local pad = workspace:WaitForChild("GoldPad") :: BasePart

local gui = Instance.new("ScreenGui")
gui.Name = "FirstStepsButton"
gui.ResetOnSpawn = false
gui.Parent = player:WaitForChild("PlayerGui")
local button = Instance.new("TextButton")
button.Text = "Shop"
button.Size = UDim2.fromOffset(110, 50)
button.Position = UDim2.new(0, 20, 0.6, 0)
button.Parent = gui
button.Activated:Connect(function()
	Tips.Done("OpenShop") -- the player did it: the tip goes away for good
end)

local function distanceToPad(): number
	local character = player.Character
	local root = if character then character:FindFirstChild("HumanoidRootPart") else nil
	return if root and root:IsA("BasePart") then (root.Position - pad.Position).Magnitude else math.huge
end

-- In order: of the tips whose time has come, the first one shows.
Tips.Define({
	{
		Id = "OpenShop", -- it is saved: never use the same Id for another tip
		Text = function()
			return if UserInputService.TouchEnabled then "Tap here to open the shop" else "Click here to open the shop"
		end,
		Target = button,
	},
	{
		Id = "GoldPad",
		Text = "Walk to the golden pad",
		Target = pad,
	},
	{
		Id = "Welcome",
		Text = "Well done. Have fun!",
		Seconds = 5, -- nothing to do: it counts as seen after 5 seconds
	},
})
Tips.Shown:Connect(function(id)
	print(`[FirstSteps] tip: {id}`)
end)
print("[FirstSteps] ready")

while not Tips.IsSeen("GoldPad") do
	task.wait(0.2)
	if Tips.GetCurrent() == "GoldPad" and distanceToPad() < 6 then
		Tips.Done("GoldPad")
	end
end
```

## Check that it works

1. In **Game Settings → Security** turn on *Enable Studio Access to API Services*, or nothing is saved between two tests.
2. Press **Play**. Output shows `[TipsServer] ready` and `[FirstSteps] ready`, then `tip: OpenShop`. An arrow bounces over the button.
3. Press the button. The next tip shows an arrow over the golden pad. Turn the camera away from the pad: the arrow disappears.
4. Walk to the pad, wait 5 seconds, stop and play again. No tip shows any more.
5. See them again: run `GaxiaServer.Tips.Reset(player)` on the server, then rejoin.

## Common mistakes

| Wrong | Right | Why |
|---|---|---|
| Hiding the tip when the player reads it | `Tips.Done(id)` when the player **does** it | People close what they have not understood. |
| Showing tips from your own code before the save file is known | `Tips.Define` | An old player would see the tutorial again whenever loading is slow. |
| `Id = "Tip1"` used for another tip later | A new Id for a new tip | Players who saw the first one would never see it. |
| A `When` function that waits | Return `true` or `false` at once | It is asked every frame. |
| Only the client script | Also `TipsServer` | Without the server's half no tip shows, and Output says so after 5 seconds. |

## Change it

- A tip that waits for its moment: `When = function() return isWrecking end`.
- An arrow over a place: `Target = Vector3.new(0, 5, 0)`, or a function that returns where it is now (nil = no arrow).
- Your own look: `Tips.Define(tips, { Frame = myFrame, Label = myFrame.Text, Arrow = myArrow })`. The arrow picture must point down. A `UIScale` around it is fine.
- While a menu is open: `Tips.SetPaused(true)`, later `Tips.SetPaused(false)`.
- Turn the camera to what the tip means: `OnShow = function() … end`.

## See also

- [API: Tips](../api/Tips.md) · [Player data](player-data.md) · [UI](ui.md) · [Translation](translation.md)
