# Run waves on each player's plot (wave defence)

> Every player gets a plot of their own. Each plot runs its own waves: build time, a wave of enemies, a short rest, the next wave. Clear the last wave to win; a wave that runs out of time is lost. A HUD shows the wave and the countdown.

**Use this when** the user asks for: "waves", "wave defence", "tower defence", "waves on each player's plot", "each player has their own round", "enemies come in waves", "build phase then wave", "lose when the wave is not cleared in time" (ไทย: "เวฟ", "ระบบเวฟ", "ป้องกันฐาน", "ทาวเวอร์ดีเฟนซ์", "แต่ละคนมีพล็อตของตัวเอง", "มอนออกเป็นเวฟ", "ช่วงสร้างแล้วตามด้วยเวฟ", "เคลียร์เวฟไม่ทันแพ้").
**Packages:** `Round`. `State` and `Trove` are Core: always installed. The Script stops with a clear message if `Round` is missing.
**You will create:** a Script `ServerScriptService/PlotWaves` and a LocalScript `StarterPlayer/StarterPlayerScripts/WaveHud`.

How it works (it runs in an empty Baseplate: the Script builds the plots and the enemies by itself):

- **PlotWaves** (server) builds 6 plots. Each player who joins gets a free plot and a round of their own, named after the plot (`Plot1` … `Plot6`). The rounds run at the same time, each on its own clock. When every plot is taken, the player waits in a queue and gets the next plot that is freed.
- A round's phases loop: `Build` → `Wave` → `Rest` → `Wave` (the wave number goes up by 1) … Enemies are red blocks: click one to destroy it.
- The wave ends early when every enemy is gone. Clear wave 5 and the round ends `"won"`. If the wave's time runs out first, the round ends `"lost"`. After 5 seconds the plot starts again at wave 1.
- **WaveHud** (client) finds the player's own round with `Gaxia.Round.Mine()` and draws `Wave N`, the phase and the seconds left. It shows the result when the round ends.

## Step 1 — Create the plots and their rounds on the server

Create a **Script** in **ServerScriptService** named **PlotWaves**. Paste this whole block into it:

```lua
-- Script: ServerScriptService/PlotWaves
local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")
local GaxiaServer = require(game:GetService("ServerStorage").__GaxPkgs_Server)

assert(GaxiaServer.IsInstalled("Round"), "PlotWaves needs the Round package: install it (playbooks/start/01-install-packages.md)")
local Round = GaxiaServer.Round

local PLOT_COUNT = 6
local BUILD_SECONDS = 15 -- time to get ready before wave 1
local WAVE_SECONDS = 40 -- clear the wave before this runs out, or the round is lost
local REST_SECONDS = 8 -- pause between waves
local LAST_WAVE = 5 -- clear this wave to win
local RESTART_SECONDS = 5 -- after a win or a loss, the plot starts again at wave 1
local FREE_SECONDS = 2.5 -- a plot is free this long after its player left (the round's name needs 2 s)

type Plot = { name: string, floor: Part, enemies: Folder, owner: Player? }
local plots: { Plot } = {}
local waiting: { Player } = {} -- players with no plot yet, first come first served

-- Builds the plots in a row in front of the spawn, on top of the Baseplate.
local plotsFolder = Instance.new("Folder")
plotsFolder.Name = "Plots"
plotsFolder.Parent = Workspace
for index = 1, PLOT_COUNT do
	local floor = Instance.new("Part")
	floor.Name = `Plot{index}`
	floor.Size = Vector3.new(30, 1, 30)
	floor.Position = Vector3.new((index - 3.5) * 36, 0.5, 60)
	floor.Anchored = true
	floor.Color = Color3.fromRGB(110, 160, 90)
	floor.Parent = plotsFolder
	local enemies = Instance.new("Folder")
	enemies.Name = "Enemies"
	enemies.Parent = floor
	table.insert(plots, { name = floor.Name, floor = floor, enemies = enemies, owner = nil })
end

-- A placeholder enemy: a red block on the plot. Clicking it destroys it.
local function makeEnemy(plot: Plot): Part
	local enemy = Instance.new("Part")
	enemy.Name = "Enemy"
	enemy.Size = Vector3.new(3, 3, 3)
	enemy.Anchored = true
	enemy.Color = Color3.fromRGB(220, 50, 50)
	enemy.Position = plot.floor.Position + Vector3.new(math.random(-12, 12), 2, math.random(-12, 12))
	local clicker = Instance.new("ClickDetector")
	clicker.MaxActivationDistance = 1000 -- click it from anywhere you can see it
	clicker.MouseClick:Connect(function(player: Player)
		if player == plot.owner then -- only the plot's owner fights its enemies
			enemy:Destroy()
		end
	end)
	clicker.Parent = enemy
	enemy.Parent = plot.enemies
	return enemy
end

local startPlot: (plot: Plot, player: Player) -> ()

function startPlot(plot: Plot, player: Player)
	local spawning = false -- true while the current wave is still spawning enemies
	local round = Round.new({
		name = plot.name, -- the client finds it with Gaxia.Round.Mine()
		players = { player }, -- the round ends by itself ("empty") when this player leaves
		phases = {
			{ name = "Build", length = BUILD_SECONDS },
			{
				name = "Wave",
				length = WAVE_SECONDS,
				onEnter = function(r, phase)
					spawning = true
					local count = 2 + r.wave * 2
					for _ = 1, count do
						if not phase:IsCurrent() then
							return -- the wave ended while spawning: stop, spawn nothing more
						end
						phase.trove:Add(makeEnemy(plot)) -- destroyed when the wave ends
						task.wait(1)
					end
					if phase:IsCurrent() then
						spawning = false
					end
				end,
				endWhen = function()
					return not spawning and #plot.enemies:GetChildren() == 0
				end,
				onExit = function(r, reason)
					if reason == "time" then
						r:End("lost") -- enemies were left when the time ran out
					elseif reason == "done" and r.wave >= LAST_WAVE then
						r:End("won")
					end
				end,
			},
			{ name = "Rest", length = REST_SECONDS, nextPhase = "Wave", nextWave = true },
		},
		onEnd = function(_r, result)
			print(`[PlotWaves] {plot.name} ended: {result}`)
			if result == "empty" then
				return -- the player left; the plot is already free
			end
			task.delay(RESTART_SECONDS, function()
				if plot.owner == player and player.Parent == Players then -- still in the game: play again from wave 1
					startPlot(plot, player)
				end
			end)
		end,
	})
	round.PhaseChanged:Connect(function(phase: string, wave: number)
		print(`[PlotWaves] {plot.name}: {phase} (wave {wave})`)
	end)
	round:Start()
end

-- Gives `player` the first free plot and starts its round; false when every plot is taken.
local function givePlot(player: Player): boolean
	for _, plot in plots do
		if plot.owner == nil then
			-- Round.new errors while the plot's old round still holds its name (about 2 s after it ended).
			local result = table.pack(pcall(startPlot, plot, player))
			local ok, err = result[1] == true, result[2]
			if ok then
				plot.owner = player -- only once its round runs
				player:SetAttribute("WaitingForPlot", nil) -- WaveHud stops showing the queue message
				print(`[PlotWaves] {player.Name} got {plot.name}`)
				return true
			end
			warn(`[PlotWaves] {plot.name} could not start: {err}`)
		end
	end
	return false
end

-- Gives free plots to the waiting players, in the order they joined.
local function serveQueue()
	while #waiting > 0 do
		local player = waiting[1]
		if player.Parent ~= Players then
			table.remove(waiting, 1) -- left while waiting: skip them
		elseif givePlot(player) then
			table.remove(waiting, 1)
		else
			return -- no free plot yet
		end
	end
end

local function onPlayerAdded(player: Player)
	if not givePlot(player) then
		table.insert(waiting, player)
		player:SetAttribute("WaitingForPlot", true) -- WaveHud shows "All plots are taken ..."
		print(`[PlotWaves] all {PLOT_COUNT} plots are taken: {player.Name} gets the next free one`)
	end
end

Players.PlayerAdded:Connect(onPlayerAdded)
for _, player in Players:GetPlayers() do
	onPlayerAdded(player)
end
Players.PlayerRemoving:Connect(function(player: Player)
	local at = table.find(waiting, player)
	if at ~= nil then
		table.remove(waiting, at)
	end
	for _, plot in plots do
		if plot.owner == player then
			-- The round ends by itself ("empty"); its name is free about 2 s later. Free the plot after that.
			task.delay(FREE_SECONDS, function()
				if plot.owner == player then
					plot.owner = nil
					serveQueue() -- the first waiting player gets this plot
				end
			end)
		end
	end
end)

print("[PlotWaves] ready")
```

What it does: each call to `startPlot` makes one round. A player who finds every plot taken goes in `waiting`; when a plot is freed, `serveQueue` gives it to the first one still in the game. Enemies go in `phase.trove`, so the round removes them when the wave ends. The spawn loop checks `phase:IsCurrent()`, so a late loop from a lost wave never spawns into the next one.

## Step 2 — Show the wave and the countdown

Create a **LocalScript** in **StarterPlayer → StarterPlayerScripts** named **WaveHud**:

```lua
-- LocalScript: StarterPlayer/StarterPlayerScripts/WaveHud
local Players = game:GetService("Players")
local Gaxia = require(game:GetService("ReplicatedStorage").__GaxPkgs)

local player = Players.LocalPlayer

local screenGui = Instance.new("ScreenGui")
screenGui.Name = "WaveHud"
screenGui.ResetOnSpawn = false -- keep the label after the character respawns
screenGui.Parent = player:WaitForChild("PlayerGui")

local label = Instance.new("TextLabel")
label.Size = UDim2.fromOffset(360, 40)
label.Position = UDim2.new(0.5, -180, 0, 10)
label.BackgroundColor3 = Color3.fromRGB(0, 0, 0)
label.BackgroundTransparency = 0.4
label.TextColor3 = Color3.fromRGB(255, 255, 255)
label.Font = Enum.Font.GothamBold
label.TextScaled = true
label.Text = "Waiting for a plot..."
label.Parent = screenGui

local watched: { [any]: boolean } = {} -- views we already listen to
local message = "Waiting for a plot..." -- shown while the player has no round

local function redraw()
	local view = Gaxia.Round.Mine()[1] -- this player's own round (one plot each)
	if view == nil then
		if player:GetAttribute("WaitingForPlot") == true then -- set by PlotWaves while every plot is taken
			label.Text = "All plots are taken - you'll get the next free one"
		else
			label.Text = message
		end
		return
	end
	if not watched[view] then
		watched[view] = true
		print(`[WaveHud] watching {view.name}`)
		view.Changed:Connect(function(state)
			print(`[WaveHud] {view.name}: {state.phase} (wave {state.wave})`)
		end)
		view.Ended:Connect(function(result: string)
			watched[view] = nil
			message = if result == "won" then "You won!" elseif result == "lost" then "Wave lost!" else `Round over ({result})`
			print(`[WaveHud] {view.name} ended: {result}`)
		end)
	end
	local state = view:Get()
	local timeLeft = view:TimeLeft() -- math.huge when the phase has no time limit
	local seconds = if timeLeft < math.huge then ` - {math.ceil(timeLeft)} s` else ""
	label.Text = `Wave {state.wave} - {state.phase}{seconds}`
end

print("[WaveHud] ready")
while true do -- the server sends only when a phase ends; the client counts down itself
	redraw()
	task.wait(0.2)
end
```

What it does: `Mine()` returns only rounds that list this player, so each player sees their own plot. After a round ends, `Mine()` is empty until the plot starts again, and the label shows the result.

## Check that it works

1. Press **Play** in Studio. Output shows `[PlotWaves] ready`, `[PlotWaves] <YourName> got Plot1`, `[PlotWaves] Plot1: Build (wave 1)` and `[WaveHud] ready`, and no red errors.
2. Six green plots stand in a row in front of you. Output shows `[WaveHud] watching Plot1`. The top label shows `Wave 1 - Build - 15 s`, counting down.
3. After 15 seconds Output shows `[PlotWaves] Plot1: Wave (wave 1)`. Red blocks appear on the first plot, one per second (4 in wave 1).
4. Click every red block. When the last one is gone, Output shows `[PlotWaves] Plot1: Rest (wave 1)`, then after 8 seconds `[PlotWaves] Plot1: Wave (wave 2)`. Wave 2 has 6 blocks.
5. Do not click in wave 2. After 40 seconds the blocks disappear and Output shows `[PlotWaves] Plot1 ended: lost` and `[WaveHud] Plot1 ended: lost`. The label shows `Wave lost!`.
6. 5 seconds later Output shows `[PlotWaves] Plot1: Build (wave 1)` and `[WaveHud] watching Plot1`: the plot starts again.
7. Two players: in the **Test** tab, set **Clients and Servers** to 2 players and click **Start**. Output shows one player on `Plot1` and one on `Plot2`. Each label counts its own plot. Clicking the other player's blocks does nothing.
8. A player leaves: with 2 players, close the window of the player on `Plot1`. Output shows `[PlotWaves] Plot1 ended: empty` and no red errors. `Plot1` stays taken for 2.5 seconds (`FREE_SECONDS`), so a player who joins in that time gets the next free plot (or waits, as in check 10), never a plot whose old round still holds the name.
9. Win (optional): set `LAST_WAVE = 1` in PlotWaves and clear wave 1. Output shows `[PlotWaves] Plot1 ended: won` and the label shows `You won!`. Set it back to `5`.
10. All plots taken: set `PLOT_COUNT = 1` in PlotWaves and start 2 players. Output shows `[PlotWaves] all 1 plots are taken: Player2 gets the next free one`, and Player2's label shows `All plots are taken - you'll get the next free one`. Close Player1's window: 2.5 seconds later Output shows `[PlotWaves] Player2 got Plot1` and Player2's label counts down `Wave 1 - Build`. Set it back to `6`.

## Common mistakes

| Wrong | Right | Why |
|---|---|---|
| `enemy.Parent = workspace` and nothing else | `phase.trove:Add(makeEnemy(plot))` | Enemies of a lost wave would stay on the plot forever. The phase's trove destroys them when the wave ends. |
| `while true do ... task.wait(1) end` to spawn a wave | `if not phase:IsCurrent() then return end` in the loop | The loop would keep spawning into the next phase or a new round on the same plot. |
| `round:NextPhase()` from a late callback (a `task.delay`, an enemy's death) | `phase:Next()` with the handle `onEnter` got | A round call always acts. A leftover from wave 3 would end wave 4. The handle does nothing once its phase is over. |
| `endWhen = function() task.wait(1) ... end` | `endWhen` only reads values and returns | `endWhen` must return at once. A yield counts as an error and ends the phase with `"error"`. |
| One round for the whole server with every plot in it | One `Round.new` per plot, named after the plot | Each player starts, wins and loses on their own clock. A player who joins late starts at once. |
| `Round.new` again right after the round ended | `task.delay(RESTART_SECONDS, ...)` (more than 2 s) | The name stays taken about 2 s after `End`, so the clients see the result first. `Round.new` errors until then. |
| `plot.owner = nil` at once when the player leaves, and `plot.owner = player` before `Round.new` | Free the plot after `FREE_SECONDS` (2.5 s); set `plot.owner` only once `startPlot` worked | A player who joins within 2 s would get the plot, `Round.new` would error on the taken name, and the plot would stay owned with no round. |
| `onPlayerAdded` tries each plot once and gives up | Put the player in `waiting`; `serveQueue()` when a plot is freed | A player who joins while every plot is taken (or while the only free one is in its `FREE_SECONDS`) would wait on the label forever. |
| The restart checks only `plot.owner == player` | `plot.owner == player and player.Parent == Players` | The plot stays owned 2.5 s after its player left. A restart in that time would make a round for a player who is gone, and nothing would end it. |
| `Gaxia.Round.Watch("Plot1")` in WaveHud | `Gaxia.Round.Mine()[1]` | The player does not know their plot's name. `Mine()` finds the rounds that list them. |
| A countdown in WaveHud with its own `task.wait(1)` and a number it lowers | `view:TimeLeft()` | Each client would count on its own and drift from the server. |

## Change it

- Times and waves: change `BUILD_SECONDS`, `WAVE_SECONDS`, `REST_SECONDS` and `LAST_WAVE` at the top of PlotWaves. More enemies per wave: change `2 + r.wave * 2`.
- Your own plots: build 6 parts named `Plot1` … `Plot6` in **Workspace → Plots**, and replace the building loop with one that reads them.
- Real enemies (move, attack the base): build them in `makeEnemy` and keep `phase.trove:Add(...)`. Lose when the base falls: call `phase:End("lost")` from the base's damage code ([combat-and-npcs](combat-and-npcs.md)).
- Reward a win: in `onEnd`, give Coins when `result == "won"` ([currency-and-leaderstats](currency-and-leaderstats.md)).
- Skip a phase while you test in Studio: with the `Admin` package installed, type `/round skip Plot1` in chat ([admin-and-chat-commands](admin-and-chat-commands.md)).
- One round for the whole server, with teams and a lobby: [rounds-and-teams](rounds-and-teams.md).

## See also

- [API: Round](../api/Round.md) · [API: Trove](../api/Core.Trove.md)
- [Rounds with teams](rounds-and-teams.md) · [Combat and NPCs](combat-and-npcs.md) · [Signals, cleanup and timing](signals-cleanup-and-timing.md) · [Troubleshooting](../troubleshooting.md)
