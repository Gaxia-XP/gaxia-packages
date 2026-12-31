# Make rounds with teams (intermission, map, timer, winner)

> Players wait in the lobby, a countdown shows on every screen, then a random map loads. Players are split into Red and Blue, sent to the map, and the round runs on a timer. The team with the most players still alive wins Coins. Everyone goes back to the lobby, and it starts again.

**Use this when** the user asks for: "rounds", "round system", "game loop", "intermission", "countdown before the match", "teams", "split players into teams", "red vs blue", "random map", "round timer", "winner gets coins", "minimum players to start" (ไทย: "ระบบรอบ", "พักก่อนเริ่มรอบ", "นับถอยหลัง", "แบ่งทีม", "ทีมแดงทีมน้ำเงิน", "สุ่มแมพ", "เวลารอบ", "ทีมที่ชนะได้เหรียญ", "ต้องมีผู้เล่นครบก่อนเริ่ม").
**Packages:** `Round`, `Player` and `Economy` (it also installs `Data`). `State` and `Trove` are Core: always installed. The Script stops with a clear message if one is missing.
**You will create:** a ModuleScript `ServerStorage/GameModules/RoundMaps`, a Script `ServerScriptService/RoundManager` and a LocalScript `StarterPlayer/StarterPlayerScripts/RoundHud`.

How it works (it runs in an empty Baseplate: the module builds two maps by itself):

- **RoundManager** (server) makes one server-wide round named `Match` with `GaxiaServer.Round`. Its phases run in a loop: `Waiting` (minimum players) → `Intermission` (countdown) → `Round` (map, teams, timer) → `Results` (winner) → `Waiting` again.
- The round sends its phase and time limit to every client by itself. **RoundHud** reads them with `Gaxia.Round.Watch("Match")` and counts down on its own timer.
- The status line (the live score, the winner) is game data: RoundManager writes it into its own state container `RoundInfo` (`Gaxia.State`).
- Players are moved with `GaxiaServer.Player.Teleport`, so the anti-cheat does not flag the jump to the map.
- A player who dies or leaves is "out". A player who joins during a round waits in the lobby for the next one.

## Step 1 — Create the maps module

In **ServerStorage**, insert a **Folder** named **GameModules** (skip if it exists). In it, insert a **ModuleScript** named **RoundMaps** and paste:

```lua
-- ModuleScript: ServerStorage/GameModules/RoundMaps
-- The lobby position and the maps. Each map is a Model in ServerStorage/Maps
-- with one part named RedSpawn and one part named BlueSpawn.
local ServerStorage = game:GetService("ServerStorage")

local RoundMaps = {}

-- Where players go when a round ends: above the middle of the Baseplate.
RoundMaps.LOBBY_CFRAME = CFrame.new(0, 5, 0)

local function makePart(name: string, size: Vector3, position: Vector3, color: Color3, parent: Instance): Part
	local part = Instance.new("Part")
	part.Name = name
	part.Size = size
	part.Position = position
	part.Anchored = true
	part.Color = color
	part.Parent = parent
	return part
end

-- A flat island far from the Baseplate. A player who falls off dies and is out.
local function buildMap(name: string, center: Vector3, color: Color3): Model
	local map = Instance.new("Model")
	map.Name = name
	map.PrimaryPart = makePart("Floor", Vector3.new(80, 2, 80), center, color, map)
	makePart("RedSpawn", Vector3.new(6, 1, 6), center + Vector3.new(-30, 1.5, 0), Color3.fromRGB(220, 60, 60), map)
	makePart("BlueSpawn", Vector3.new(6, 1, 6), center + Vector3.new(30, 1.5, 0), Color3.fromRGB(60, 90, 220), map)
	return map
end

-- Returns ServerStorage/Maps. Builds two maps the first time if the folder is missing.
function RoundMaps.GetFolder(): Folder
	local existing = ServerStorage:FindFirstChild("Maps")
	if existing and existing:IsA("Folder") then
		return existing
	end
	local folder = Instance.new("Folder")
	folder.Name = "Maps"
	buildMap("Grassland", Vector3.new(1400, 50, 0), Color3.fromRGB(90, 170, 80)).Parent = folder
	buildMap("Desert", Vector3.new(-1400, 50, 0), Color3.fromRGB(220, 190, 120)).Parent = folder
	folder.Parent = ServerStorage
	return folder
end

return RoundMaps
```

What it does: maps wait in ServerStorage (players cannot see them there). The round copies one into Workspace.

## Step 2 — Create the round loop on the server

Create a **Script** in **ServerScriptService** named **RoundManager**. Paste this whole block into it:

```lua
-- Script: ServerScriptService/RoundManager
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ServerStorage = game:GetService("ServerStorage")
local Teams = game:GetService("Teams")
local Workspace = game:GetService("Workspace")
local GaxiaServer = require(game:GetService("ServerStorage").__GaxPkgs_Server)
local Gaxia = require(game:GetService("ReplicatedStorage").__GaxPkgs)
local RoundMaps = require(ServerStorage.GameModules.RoundMaps)

for _, package in { "Round", "Player", "Economy" } do
	assert(GaxiaServer.IsInstalled(package), `RoundManager needs the {package} package: install it (playbooks/start/01-install-packages.md)`)
end
local Round = GaxiaServer.Round
local PlayerService = GaxiaServer.Player
local Data = GaxiaServer.Data
local Economy = GaxiaServer.Economy

local INTERMISSION_SECONDS = 15
local ROUND_SECONDS = 60
local RESULTS_SECONDS = 5 -- how long the winner message shows
local MIN_PLAYERS = 2
local STUDIO_MIN_PLAYERS = 1 -- Studio Play has 1 player, so 1 is enough there. No effect in a live game.
local WIN_COINS = 25

-- The status line every client shows: the live score and the winner (RoundHud shows it).
local roundInfo = Gaxia.State.Create("RoundInfo", { Status = "Waiting for players" })

local function makeTeam(name: string, color: BrickColor): Team
	local existing = Teams:FindFirstChild(name)
	if existing and existing:IsA("Team") then
		return existing -- a team you made in Studio is reused
	end
	local team = Instance.new("Team")
	team.Name = name
	team.TeamColor = color
	team.AutoAssignable = false -- RoundManager picks the team, not Roblox
	team.Parent = Teams
	return team
end
local TEAMS = { makeTeam("Red", BrickColor.new("Bright red")), makeTeam("Blue", BrickColor.new("Bright blue")) }

local alive: { [Player]: Team } = {} -- players in the round who are still alive
local startTeams = 0 -- teams with players when the round started

local function minPlayers(): number
	return if RunService:IsStudio() then STUDIO_MIN_PLAYERS else MIN_PLAYERS
end

local function countAlive(team: Team): number
	local count = 0
	for _, playerTeam in alive do
		if playerTeam == team then count += 1 end
	end
	return count
end

local function teamsWithPlayers(): number
	local count = 0
	for _, team in TEAMS do
		if countAlive(team) > 0 then count += 1 end
	end
	return count
end

local function showScore()
	local parts = {}
	for _, team in TEAMS do
		table.insert(parts, `{team.Name} {countAlive(team)}`)
	end
	roundInfo:Set("Status", table.concat(parts, " vs "))
end

-- Takes a player out of the round. The round checks the counts every 0.25 s (endWhen below).
local function knockOut(player: Player, why: string)
	if alive[player] then
		alive[player] = nil
		print(`[RoundManager] {player.Name} is out ({why})`)
		showScore()
	end
end

local function pickMap(): Model?
	local maps: { Model } = {}
	for _, child in RoundMaps.GetFolder():GetChildren() do
		if child:IsA("Model") then table.insert(maps, child) end
	end
	if #maps == 0 then
		warn("[RoundManager] ServerStorage/Maps has no Model: add a map")
		return nil
	end
	local map = maps[math.random(1, #maps)]:Clone()
	map.Parent = Workspace
	print(`[RoundManager] map: {map.Name}`)
	return map
end

-- The spawn point of a team on a map. `index` spreads players apart.
local function spawnCFrame(map: Model, team: Team, index: number): CFrame
	local spawnPart = map:FindFirstChild(team.Name .. "Spawn", true)
	if spawnPart and spawnPart:IsA("BasePart") then
		return spawnPart.CFrame + Vector3.new(0, 4, (index % 5) * 3 - 6)
	end
	warn(`[RoundManager] map {map.Name} has no part named {team.Name}Spawn`)
	return map:GetPivot() + Vector3.new(0, 6, 0)
end

-- Puts every player who has a character on a team and on the map.
-- `trove` is the phase's trove: the Died connections end with the phase.
local function startRound(map: Model, trove: typeof(Gaxia.Trove.new()))
	local players = Players:GetPlayers()
	for i = #players, 2, -1 do -- shuffle, so the teams are different every round
		local j = math.random(1, i)
		players[i], players[j] = players[j], players[i]
	end
	for index, player in players do
		local character = player.Character
		local humanoid = if character then character:FindFirstChildOfClass("Humanoid") else nil
		if humanoid and humanoid.Health > 0 then -- no character yet (still loading): stays in the lobby
			local team = TEAMS[(index - 1) % #TEAMS + 1]
			player.Neutral = false
			player.Team = team
			alive[player] = team
			trove:Connect(humanoid.Died, function()
				knockOut(player, "died")
			end)
			local target = spawnCFrame(map, team, index)
			task.spawn(function()
				-- Load the map around the player first (StreamingEnabled), so they do not fall through it.
				pcall(function()
					player:RequestStreamAroundAsync(target.Position)
				end)
				if alive[player] == team then -- still in the round
					PlayerService.Teleport(player, target)
				end
			end)
			print(`[RoundManager] {player.Name} is on team {team.Name}`)
		end
	end
end

-- The team with the most players alive, or nil for a draw.
local function pickWinner(): Team?
	if startTeams < math.min(2, minPlayers()) then
		return nil -- only one team had players (someone had no character): no free win
	end
	local best: Team? = nil
	local bestCount, tie = 0, false
	for _, team in TEAMS do
		local count = countAlive(team)
		if count > bestCount then
			best, bestCount, tie = team, count, false
		elseif count == bestCount and count > 0 then
			tie = true
		end
	end
	return if tie then nil else best
end

-- Rewards the winners and sends everyone back to the lobby.
local function finishRound()
	local winner = pickWinner()
	roundInfo:Set("Status", if winner then `{winner.Name} team wins!` else "Draw! Nobody wins")
	if winner then
		print(`[RoundManager] winner: {winner.Name}`)
		for _, player in winner:GetPlayers() do
			if Data.IsLoaded(player) and Economy.Add(player, "Coins", WIN_COINS) then
				print(`[RoundManager] {player.Name} got {WIN_COINS} Coins`)
			end
		end
	else
		print("[RoundManager] draw")
	end
	for player in alive do -- players who died already respawned in the lobby
		PlayerService.Teleport(player, RoundMaps.LOBBY_CFRAME)
	end
	for _, player in Players:GetPlayers() do
		player.Neutral = true -- no team: Roblox also clears player.Team
	end
	table.clear(alive)
end

local match = Round.new({
	name = "Match",
	endWhenEmpty = false, -- a server-wide round keeps running when nobody is on the server
	phases = {
		{
			name = "Waiting",
			endWhen = function()
				return #Players:GetPlayers() >= minPlayers()
			end,
			onEnter = function(_round, phase)
				while phase:IsCurrent() do -- stops by itself when the phase ends
					roundInfo:Set("Status", `Waiting for players ({#Players:GetPlayers()}/{minPlayers()})`)
					task.wait(1)
				end
			end,
		},
		{
			name = "Intermission",
			length = INTERMISSION_SECONDS,
			onEnter = function()
				roundInfo:Set("Status", "Intermission")
			end,
			endWhen = function()
				return #Players:GetPlayers() < minPlayers() -- someone left during the countdown
			end,
			onExit = function(round, reason)
				if reason == "done" then
					round:GoTo("Waiting") -- not enough players: wait again instead of starting
				end
			end,
		},
		{
			name = "Round",
			length = ROUND_SECONDS,
			onEnter = function(_round, phase)
				local map = pickMap()
				if map == nil then
					startTeams = 0
					phase:Next() -- no map: a draw, then the loop tries again
					return
				end
				phase.trove:Add(map) -- the map is destroyed when the phase ends
				print("[RoundManager] round started")
				startRound(map, phase.trove)
				startTeams = teamsWithPlayers()
				showScore()
				if startTeams < math.min(2, minPlayers()) then
					print("[RoundManager] not enough players on teams")
					phase:Next()
				end
			end,
			endWhen = function()
				-- everyone is out, or only one team is left
				return next(alive) == nil or (startTeams >= 2 and teamsWithPlayers() == 1)
			end,
			onExit = function()
				finishRound()
			end,
		},
		{ name = "Results", length = RESULTS_SECONDS, nextPhase = "Waiting" },
	},
})

match.PhaseChanged:Connect(function(phase: string)
	print(`[RoundManager] phase: {phase}`)
end)
Players.PlayerAdded:Connect(function(player: Player)
	if match.phase == "Round" then
		print(`[RoundManager] {player.Name} joined during a round: waits in the lobby`)
	end
end)
Players.PlayerRemoving:Connect(function(player: Player)
	knockOut(player, "left")
end)

match:Start()
print("[RoundManager] ready")
```

What it does: the `phases` list is the whole game. The round ends each phase on time or when its `endWhen` returns true, then starts the next one. `Results` names `nextPhase = "Waiting"`, so it loops forever. `alive` holds who is still in the round.

## Step 3 — Show the countdown on every screen

Create a **LocalScript** in **StarterPlayer → StarterPlayerScripts** named **RoundHud**:

```lua
-- LocalScript: StarterPlayer/StarterPlayerScripts/RoundHud
local Players = game:GetService("Players")
local Gaxia = require(game:GetService("ReplicatedStorage").__GaxPkgs)

local player = Players.LocalPlayer

local screenGui = Instance.new("ScreenGui")
screenGui.Name = "RoundHud"
screenGui.ResetOnSpawn = false -- keep the label after the character respawns
screenGui.Parent = player:WaitForChild("PlayerGui")

local label = Instance.new("TextLabel")
label.Size = UDim2.fromOffset(320, 40)
label.Position = UDim2.new(0.5, -160, 0, 10)
label.BackgroundColor3 = Color3.fromRGB(0, 0, 0)
label.BackgroundTransparency = 0.4
label.TextColor3 = Color3.fromRGB(255, 255, 255)
label.Font = Enum.Font.GothamBold
label.TextScaled = true
label.Text = "..."
label.Parent = screenGui

-- State.Get and Round.Watch wait for the server to create them, then return them (or nil).
local roundInfo = Gaxia.State.Get("RoundInfo")
assert(roundInfo, "RoundHud: state 'RoundInfo' not found. Is the Script ServerScriptService/RoundManager running?")
local match = Gaxia.Round.Watch("Match")
assert(match, "RoundHud: round 'Match' not found. Is the Script ServerScriptService/RoundManager running?")

local function refresh()
	local status = tostring(roundInfo:Get("Status") or "...")
	local timeLeft = match:TimeLeft() -- math.huge when the phase has no time limit
	label.Text = if timeLeft > 0 and timeLeft < math.huge then `{status} - {math.ceil(timeLeft)} s` else status
end

local lastPhase = match:Get().phase
print(`[RoundHud] phase: {lastPhase}`) -- the phase right now
match.Changed:Connect(function(state)
	if state.phase ~= lastPhase then -- Changed also fires for other changes (players, freeze)
		lastPhase = state.phase
		print(`[RoundHud] phase: {state.phase}`)
	end
end)
roundInfo:OnChanged("Status", refresh)
print("[RoundHud] ready")

while true do -- the server sends only when the phase ends; the client counts down itself
	refresh()
	task.wait(0.2)
end
```

What it does: the round sends the phase and the time it ends once per phase. `match:TimeLeft()` turns that into seconds on the client, so the server sends nothing every second.

## Check that it works

1. Press **Play** in Studio. Output shows `[RoundManager] ready` and `[RoundHud] ready`, and no red errors.
2. The top label shows `Intermission - 15 s` (or a smaller number), counting down. Output shows `[RoundManager] phase: Intermission` and `[RoundHud] phase: Intermission` (or `Waiting` first, then `Intermission`).
3. After 15 seconds Output shows `[RoundManager] phase: Round`, `[RoundManager] map: Grassland` (or `Desert`), `[RoundManager] round started` and `[RoundManager] <YourName> is on team Red` (or Blue). You stand on a floating island. Your name in the player list is in the team color.
4. The label shows `Red 1 vs Blue 0 - 60 s`, counting down. When it ends, Output shows `[RoundManager] winner: Red`, `[RoundManager] <YourName> got 25 Coins` and `[RoundManager] phase: Results`. The label shows `Red team wins! - 5 s`, counting down to 1. You are back above the Baseplate and the island is gone.
5. After the 5 seconds Output shows `[RoundManager] phase: Waiting`, then `[RoundManager] phase: Intermission`: the loop starts again.
6. Walk off the island during a round. Output shows `[RoundManager] <YourName> is out (died)`, then `[RoundManager] draw` (nobody is left) and `[RoundManager] phase: Results`. If `AntiCheat` is installed, a yellow `[AntiCheat] observe mode ... Combat` warning may also show: that death did not go through `RegisterDamage` ([anticheat-and-bans](anticheat-and-bans.md)).
7. Two players: in the **Test** tab, set **Clients and Servers** to 2 players and click **Start**. When the round starts, Output shows one player on team Red and one on team Blue.
8. Minimum players (optional): Studio needs only `STUDIO_MIN_PLAYERS` (1) players, so first set `STUDIO_MIN_PLAYERS = 2` in RoundManager. Start 2 players again. Close one player window during the countdown: Output shows `[RoundManager] phase: Waiting` and the label shows `Waiting for players (1/2)`. Set `STUDIO_MIN_PLAYERS` back to `1` when you are done.

## Common mistakes

| Wrong | Right | Why |
|---|---|---|
| `character.HumanoidRootPart.CFrame = spawn.CFrame` | `PlayerService.Teleport(player, cframe)` | A big jump without it is a `Teleport` cheat flag. Teleport tells AntiCheat it is allowed. |
| The server writes the seconds left into a state every second | The client calls `match:TimeLeft()` on its own timer | The round already sends when the phase ends. A write every second costs network for nothing. |
| A countdown in RoundHud with its own `task.wait(1)` and a number it lowers | `match:TimeLeft()` | Each client would count on its own and drift. Players who join late would see a different number. |
| `roundInfo:Set(...)` in RoundHud | Only RoundManager sets the state | A client `Set` changes only that client's copy. The server never sees it. |
| `humanoid.Died:Connect(...)` every round, never disconnected | `trove:Connect(humanoid.Died, ...)` with the phase's trove | Old connections pile up. A death in a later round runs old code. The phase's trove is cleaned when the phase ends. |
| `while true do` in the `Waiting` phase's `onEnter` | `while phase:IsCurrent() do` | The loop would keep writing "Waiting for players" during the next phases. |
| `Round.new` with no `endWhenEmpty = false` | `endWhenEmpty = false` | A round ends by itself when its last player is removed. This round has no players in its list and must run forever. |
| `MIN_PLAYERS = 1` for the live game | `MIN_PLAYERS = 2`, `STUDIO_MIN_PLAYERS = 1` | One player alone always wins. Studio Play only lifts the limit while you test. |
| `State.Create("Round", ...)` | `State.Create("RoundInfo", ...)` | [show-values-on-screen](show-values-on-screen.md) already uses `Round` with other keys. Two scripts in one container overwrite each other. |
| `PlayerService.Teleport(...)` right after the map is cloned, with no `RequestStreamAroundAsync` | `pcall(function() player:RequestStreamAroundAsync(target.Position) end)` first, then Teleport | With `Workspace.StreamingEnabled` on (new places have it on), the far map may not be loaded on the client yet. The player falls through it, dies and is out. |
| A round that starts with players on one team only | `pickWinner` returns nil when `startTeams < math.min(2, minPlayers())` | The lone team would win `WIN_COINS` for free. An alt account that resets at the right moment could farm Coins. |
| Map parts with `Anchored = false` | Anchor every map part | Unanchored floors fall into the void before players arrive. |

## Change it

- Use your own maps: in **ServerStorage**, make a **Folder** named **Maps**. Put one **Model** per map in it. Each Model needs a part named `RedSpawn` and a part named `BlueSpawn`. Place them far from the lobby. RoundMaps then builds nothing.
- Times and reward: change `INTERMISSION_SECONDS`, `ROUND_SECONDS`, `RESULTS_SECONDS`, `MIN_PLAYERS` and `WIN_COINS` at the top of RoundManager.
- A third team: add `makeTeam("Green", BrickColor.new("Bright green"))` to `TEAMS`, and a part named `GreenSpawn` to every map.
- Your lobby somewhere else: change `RoundMaps.LOBBY_CFRAME` to a point above your lobby floor.
- Skip a phase while you test in Studio: with the `Admin` package installed, type `/round skip Match` in chat ([admin-and-chat-commands](admin-and-chat-commands.md)).
- One round per player or per plot, with waves: [waves-per-plot](waves-per-plot.md).
- Coins on the leaderboard and in a label: [currency-and-leaderstats](currency-and-leaderstats.md), [show-values-on-screen](show-values-on-screen.md). A message when a team wins: send it with `Gaxia.Net.FireAllClients` and show a toast ([ui](ui.md)).

## See also

- [API: Round](../api/Round.md) · [API: Player](../api/Player.md) · [API: State](../api/Core.ReplicatedState.md) · [API: Trove](../api/Core.Trove.md) · [API: Economy](../api/Economy.md)
- [Bots, and turns in a special role](bots-and-role-turns.md) · [Waves on each player's plot](waves-per-plot.md) · [Show values on screen](show-values-on-screen.md) · [Zones and interactions](zones-and-interactions.md) · [Signals, cleanup and timing](signals-cleanup-and-timing.md) · [Troubleshooting](../troubleshooting.md)
