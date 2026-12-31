# Bots, and a special role that everybody gets a turn in

> A tag game that works with one player: bots fill the empty places, everybody gets a fair turn as "it", and a bot takes over when "it" leaves or stands around.

**Use this when** the user asks for: "bots", "fill the server with bots", "NPC players", "fair turns", "choose the seeker / murderer / boss", "who is it", "role queue", "AFK player has the important role" (ไทย: "บอท", "เติมบอทให้ครบ", "คนน้อยให้บอทเล่นแทน", "สลับบทบาท", "คิวคนล่า", "สุ่มคนเป็นแบบยุติธรรม", "คนถือบทบาทหลุด", "ผู้เล่นไม่ขยับ").
**Packages:** `Participants` and `RoleQueue`. The scripts below stop with a clear message if one is missing.
**You will create:** a Script `ServerScriptService/TagGame` and a LocalScript `StarterPlayer/StarterPlayerScripts/TagActivity`.

| Piece | What it does |
|---|---|
| `Participants` | One list of players and bots, each with a role. Your rules need no second path for bots. |
| `RoleQueue` | Nobody gets a second turn before everybody had one. Leaving and coming back does not help. |
| `Participants.WatchRole` | Tells you once when somebody with a role left or did nothing for too long. |

## Step 1 — Rounds with bots and fair turns

Create a **Script** in **ServerScriptService** named **TagGame**. Paste this whole block into it:

```lua
-- Script: ServerScriptService/TagGame
local Gaxia = require(game:GetService("ReplicatedStorage").__GaxPkgs)
local GaxiaServer = require(game:GetService("ServerStorage").__GaxPkgs_Server)

assert(GaxiaServer.IsInstalled("Participants"), "TagGame needs the Participants package: install it (playbooks/start/01-install-packages.md)")
assert(Gaxia.IsInstalled("RoleQueue"), "TagGame needs the RoleQueue package: install it (playbooks/start/01-install-packages.md)")
local Players = game:GetService("Players")
local ParticipantsModule = require(game:GetService("ServerStorage").__GaxPkgs_Server.Lib.ParticipantsService)
type Participant = ParticipantsModule.Participant
local Participants = GaxiaServer.Participants

local FILL_TO = 4 -- players and bots together
local ROUND_SECONDS = 30
local TAG_DISTANCE = 6
local FIELD = 60 -- bots stay within this many studs of the middle

-- 1. A bot is any model with a Humanoid and a HumanoidRootPart, in the Workspace.
local function makeBot(number: number): (Model, string?)
	local model = Players:CreateHumanoidModelFromDescriptionAsync(Instance.new("HumanoidDescription"), Enum.HumanoidRigType.R15)
	model.Name = `Bot{number}`
	model:PivotTo(CFrame.new(math.random(-20, 20), 5, math.random(-20, 20)))
	model.Parent = workspace
	return model, `Bot {number}`
end

-- 2. Whose turn it is. Real players wait in the queue; bots only fill the places left over.
local queue = Gaxia.RoleQueue.new({
	Needed = 1,
	Fill = function(_missing: number, _chosen: { Participant }): { Participant }
		local bots: { Participant } = {}
		for _, who in Participants.WithRole("Runner") do
			if who.Bot then table.insert(bots, who) end
		end
		return bots
	end,
	Key = function(who: Participant): any
		return who.Id
	end,
})
Participants.Observe(function(who): (() -> ())?
	if who.Bot then return nil end
	queue:Add(who)
	return function()
		queue:Remove(who)
	end
end)

-- 3. "It" left, or has done nothing for 10 seconds: a bot takes over.
Participants.WatchRole("It", {
	WarnAfter = 5,
	IdleAfter = 10,
	OnWarn = function(who, secondsLeft)
		print(`[TagGame] {who.Name} is not moving, {math.round(secondsLeft)} s left`)
	end,
	OnVacant = function(who, reason)
		Participants.SetRole(who, "Out")
		for _, other in Participants.WithRole("Runner") do
			if other.Bot then
				Participants.SetRole(other, "It")
				print(`[TagGame] {who.Name} {reason}: {other.Name} takes over`)
				return
			end
		end
	end,
})
Gaxia.Net.OnServer("TagMoved", function(player)
	local who = Participants.Get(player)
	if who then Participants.MarkActive(who) end
end, { rate = 2, burst = 4 })

-- 4. One thought per bot: "it" runs to the nearest runner, a runner runs away.
local function think(who: Participant)
	local _, root, humanoid = Participants.GetBody(who)
	if not root or not humanoid then return end
	local nearest: BasePart? = nil
	for _, other in Participants.WithRole(if who.Role == "It" then "Runner" else "It") do
		local _, otherRoot = Participants.GetBody(other)
		if otherRoot and (not nearest or (otherRoot.Position - root.Position).Magnitude < (nearest.Position - root.Position).Magnitude) then
			nearest = otherRoot
		end
	end
	if nearest then
		local way = nearest.Position - root.Position
		local goal = root.Position + (if who.Role == "It" then way else -way)
		humanoid:MoveTo(Vector3.new(math.clamp(goal.X, -FIELD, FIELD), goal.Y, math.clamp(goal.Z, -FIELD, FIELD)))
	end
end

local function tag()
	for _, it in Participants.WithRole("It") do
		local _, root = Participants.GetBody(it)
		for _, runner in Participants.WithRole("Runner") do
			local _, other = Participants.GetBody(runner)
			if root and other and (root.Position - other.Position).Magnitude < TAG_DISTANCE then
				Participants.SetRole(runner, "Out")
				print(`[TagGame] {it.Name} caught {runner.Name}`)
			end
		end
	end
end

-- 5. The rounds.
print("[TagGame] ready")
while true do
	task.wait(3)
	if #Players:GetPlayers() == 0 then continue end
	Participants.FillTo(FILL_TO, makeBot) -- also replaces bots that died
	Participants.ForgetMemory() -- no bot follows last round's plan
	for index, who in Participants.GetAll() do
		Participants.SetRole(who, "Runner")
		Participants.MoveTo(who, CFrame.new(index * 12 - 30, 5, 20))
	end
	for _, who in queue:Pick() do
		Participants.SetRole(who, "It")
		Participants.MoveTo(who, CFrame.new(0, 5, -20))
		print(`[TagGame] it: {who.Name}`)
	end
	local ends = os.clock() + ROUND_SECONDS
	while os.clock() < ends and #Participants.WithRole("Runner") > 0 and #Participants.WithRole("It") > 0 do
		task.wait(0.1)
		tag()
		for _, who in Participants.GetAll() do
			if who.Bot then think(who) end
		end
	end
	print("[TagGame] round over")
end
```

What it does: it tops the server up to four, picks "it" from the queue, and runs the round. One player alone is "it" every second round, so they play both sides.

## Step 2 — Tell the server that the player is there

Create a **LocalScript** in **StarterPlayer → StarterPlayerScripts** named **TagActivity**:

```lua
-- LocalScript: StarterPlayer/StarterPlayerScripts/TagActivity
local Players = game:GetService("Players")
local Gaxia = require(game:GetService("ReplicatedStorage").__GaxPkgs)

local player = Players.LocalPlayer
player:GetAttributeChangedSignal("Role"):Connect(function()
	print(`[TagActivity] my role: {player:GetAttribute("Role")}`)
end)
print("[TagActivity] ready")

while true do
	task.wait(1)
	local character = player.Character
	local humanoid = if character then character:FindFirstChildOfClass("Humanoid") else nil
	if player:GetAttribute("Role") == "It" and humanoid and humanoid.MoveDirection.Magnitude > 0 then
		Gaxia.Net.FireServer("TagMoved")
	end
end
```

## Check that it works

1. Press **Play**. Output shows `[TagGame] ready`, `[TagActivity] ready` and no red errors. Three bots appear.
2. Output shows `[TagGame] it: Bot …` in one round and `it: <YourName>` in the next.
3. Be "it" and stand still. After 5 seconds Output shows `is not moving, 5 s left`. After 10 seconds a bot takes over.
4. **Test → Clients and Servers → 3 players**: in three rounds each of them is "it" once.
5. Close the client of the player who is "it": Output shows `left: Bot … takes over`.

## Common mistakes

| Wrong | Right | Why |
|---|---|---|
| `math.random` to choose the special player | `RoleQueue` | Somebody is chosen three times in a row and somebody else never. |
| `queue:Preview()` to start the round | `queue:Pick()` once per round | `Preview` changes nothing: the same player would be chosen every time. |
| `FillTo` in the middle of a round | Between rounds | It removes bots when a player joins. |
| `Players.PlayerAdded` for joining code | `Participants.Observe` | It also runs for those who are there already, and cleans up when they leave. |
| Moving a player with `model:PivotTo` | `Participants.MoveTo` | It takes them out of a seat, stops them, and tells the anti-cheat. |

## Change it

- Two special players in a big round: `Needed = function() return if #Participants.GetAll() >= 8 then 2 else 1 end`.
- A "you are next" sign: `queue:Preview()` between two rounds.
- One player alone is always (1) or every third time (3) "it": `SoloEvery = 1` or `3`.
- A bot's plan for the round: keep it in `who.Memory`. `ForgetMemory` empties it.
- Bots that find their way around walls: `GaxiaServer.AI.MoveTo(who.Bot, position)` (package `AI`).

## See also

- [API: Participants](../api/Participants.md) · [API: RoleQueue](../api/RoleQueue.md) · [API: AI](../api/AI.md)
- [Rounds and teams](rounds-and-teams.md) · [Combat and NPCs](combat-and-npcs.md) · [Tips for new players](new-player-tips.md)
