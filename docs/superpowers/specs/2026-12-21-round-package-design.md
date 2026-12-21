# Round package — design

Status: draft for the owner's approval (2026-12-21).

## Why

Several of the owner's games run rounds, and each wrote its own loop: cooking-battle (a 618-line match
module), human-vs-machine, soul-knight and mad-arrow. Gaxia only has the paste-in playbook
`playbooks/game/rounds-and-teams.md`, which runs one server-wide loop and writes `TimeLeft` every second.

The first game to use the package is **Catching in the depth**: wave defence on 6 plots, one player per
plot. Each plot runs its own waves: a player starts, wins or loses without waiting for the others, and a
player who joins late starts at once. So one server runs up to 6 rounds at the same time. mad-arrow (one
round per player) and who-dares-to-drink (several tables) need the same.

## Goals

- A game creates any number of rounds on one server; each runs independently.
- A round is an ordered list of phases. Each phase has a length (or none), can end early, and can repeat
  (wave 1, 2, 3 …).
- Every client sees each round's phase, wave number and time left, the same on every screen, without the
  server writing the time every second.
- A round has a set of players. A player who leaves is removed; when none are left, the round ends and
  cleans up.
- An error in a phase's code never leaves a round stuck.
- In Studio, a developer can skip to a phase or wave and freeze the clock.
- The rounds-and-teams playbook is rewritten on top of the package.

## Non-goals

- Spawning enemies, enemy AI, damage, teams, maps, rewards: game code. The package only paces the round.
- Matchmaking and moving players between servers (set E).
- Saving round progress across servers or sessions.
- A ready-made HUD. The package gives the values; the game draws them (the playbook shows one way).

## Anti-goals

- A round that freezes: no phase may wait forever without the game asking for it.
- Code that runs after its round or phase ended (a late callback spawning a wave into a cleared plot).
- Replication traffic every frame or every second.
- Breaking a game that uses only the old playbook.

## Constraints

- Gaxia framework rules (`playbooks/framework/change-the-framework.md`, `add-a-service.md`): the module
  body only defines things; Init is synchronous; static requires; `Lifecycle.Define` last;
  `check-architecture`, `packages.mjs check`, `gen-api --check`, `check-playbooks --v2 --run` and the
  headless self-test must pass.
- Replication uses `Gaxia.State` (Core), one state container per round. Times are
  `workspace:GetServerTimeNow()` seconds, the clock `CentralManager` already uses.
- `--!strict`, typed, documented (the comment above each function becomes its API description).

## Approaches considered

| | What | Trade-off |
|---|---|---|
| **A. New `Round` package (chosen)** | A server service that runs round objects, plus a client module that reads them | Most work; several rounds at once from day one; every game reuses it |
| B. Phases inside `Gaxia.State` | Add timers and phases to the state module | Less code, but mixes pacing, players and error recovery into a module whose job is replication |
| C. Playbook only | A longer paste-in recipe | Fastest; every game keeps its own copy, and the current playbook already shows this is not enough for several rounds |

The owner picked A on 2026-12-21.

## The design

### Server: `GaxiaServer.Round`

```lua
local round = GaxiaServer.Round.new({
	name = "Plot_3",                 -- unique per server; also the state container name ("Round_Plot_3")
	players = { player },            -- may be empty and filled later with :AddPlayer
	phases = {
		{ name = "Build",  length = 20 },
		{ name = "Wave",   length = 90,
			onEnter = function(r, phase) spawnWave(r.wave, phase) end,
			endWhen = function(r) return enemiesLeft(plot) == 0 end,
			onExit = function(r, reason) if reason == "time" then r:End("lost") end end },
		{ name = "Rest",   length = 10, nextPhase = "Wave", nextWave = true }, -- loops back
	},
	onPlayerRemoved = function(r, player) end,      -- optional
	onEnd = function(r, result) end,                -- optional; result is whatever End was given
})
round:Start()
```

- **Phases.** In order. `length` in seconds, or nil for "until ended". `endWhen(r)` is checked every
  `Config.Round.CheckInterval` seconds (default 0.25) and ends the phase early when true. `onEnter(r, phase)`
  and `onExit(r, reason)` run at the boundaries. After the last phase the round ends, unless a phase names
  `nextPhase` (a loop). `nextWave = true` adds 1 to `r.wave` when it hands over. There is no built-in last
  wave or win rule: the game calls `End` (for example after wave 10, or when the base falls).
- **Why a phase ended.** `onExit` and `PhaseChanged` get the reason: `"time"` (its length ran out),
  `"done"` (`endWhen` was true), `"skipped"` (`NextPhase` / `GoTo` / a debug skip), `"error"` or `"end"`
  (the round ended). Wave defence uses it to tell a cleared wave from a timed-out one.
- **Yielding.** `onEnter` and `onExit` run on their own thread and may yield (`task.wait` in a spawn
  loop); the round does not wait for them. The phase clock starts when the phase starts, not when `onEnter`
  returns. `endWhen` must not yield: it is called protected, and one that yields or errors counts as an
  error for that phase.
- **Control.** `round:Start()`, `round:NextPhase()`, `round:GoTo(phaseName, wave?)`, `round:End(result)`,
  `round:AddPlayer(p)`, `round:RemovePlayer(p)`.
- **Reading.** `r.phase` (name), `r.wave` (starts at 1), `r.endsAt` (server time or nil), `r:TimeLeft()`,
  `r:GetPlayers()`, `r:IsRunning()`, `r.trove` (a `Trove` cleaned when the phase ends: connections, spawned
  instances), `r.roundTrove` (cleaned when the round ends).
- **Signals.** `round.PhaseChanged(phase, wave, reason)` (reason: why the previous phase ended),
  `round.Ended(result)`; and on the service,
  `Round.Created(round)`, `Round.Get(name)`, `Round.All()`.
- **Players.** A player who leaves the server is removed from every round. Option `endWhenEmpty`
  (default true) ends the round with result `"empty"` when its last player is removed. A server-wide round
  sets it to false and keeps running with nobody on the server.
- **Errors.** `onEnter`, `onExit`, `endWhen` run protected. An error is printed red with the round and
  phase name, and the round moves on as if that phase ended. An error in `onEnd` is printed only.
- **Late callbacks.** Anything a phase starts goes in `r.trove`; the package cleans it when the phase ends.
  `onEnter` also gets a `phase` handle for this phase only: `phase:IsCurrent()`, `phase:Next()`,
  `phase:End(result)`, `phase.trove`. Once the phase is over the handle is dead: its calls do nothing (a
  warning once, in Studio only). Game code that may run late (a `task.delay`, an enemy's death handler)
  uses the handle, so a leftover from wave 3 cannot end wave 4. Calls on the round object itself always
  act: they are the game deciding now.
- **Ending.** `End` runs `onExit` of the current phase, `onEnd`, cleans both troves, destroys the state
  container, and frees the name.

### Replication

One `Gaxia.State` container per round, named `Round_<name>`, with: `Phase` (string), `Wave` (number),
`EndsAt` (number, server time, or 0 for no limit), `Frozen` (bool), `Players` (comma-separated UserIds),
and `Result` (string, set when the round ends). These change only at a phase boundary, a wave change, a
player change, a freeze or the end: no per-second writes. On `End` the package writes `Result`, then
destroys the container about 2 s later, so clients see the result first.

### Client: `Gaxia.Round`

```lua
local view = Gaxia.Round.Watch("Plot_3")     -- waits up to 10 s; nil when it does not exist
view:TimeLeft()                               -- from EndsAt and the server clock; math.huge when no limit
view:Get()                                    -- { phase, wave, endsAt, frozen, players }
view.Changed:Connect(function(state) end)     -- phase, wave, players or freeze changed
view.Ended:Connect(function(result) end)      -- "lost", "won", "empty" … then the view is dead
Gaxia.Round.Mine()                            -- the views whose Players include the local player
Gaxia.Round.Added:Connect(function(name) end) -- also when a round with a used name starts again
```

A view belongs to one round. When a plot's round ends and a new one starts under the same name, the old
view fires `Ended` and goes dead, and `Added` fires for the new one; the HUD watches it again.

A HUD reads `Mine()` (the player's own plot) and redraws `TimeLeft()` on its own timer.

### Studio tools

Server, Studio only (they do nothing in a live server): `Round.Debug.Skip(name)` (next phase),
`Round.Debug.GoTo(name, phase, wave)`, `Round.Debug.Freeze(name, on)` (the clock stops; `EndsAt` is
replaced by the time left at the moment of freezing), `Round.Debug.SetLengths(name, { Wave = 5 })`. Also
as chat commands through the Admin package when it is installed (`/round skip Plot_3`).

### Config

`Config/Round.lua`: `CheckInterval = 0.25`, `MaxRounds = 64` (a guard against a game creating rounds in a
loop: `new` errors beyond it).

### Package

`Round`, category "Progression & live ops", not Boot (no work before its first call). Server
`Lib/RoundService`, Replicated `Shared/Round` (client view). Requires nothing beyond Core.

### Tests (headless harness)

- Phases advance on time; `endWhen` ends early; a loop with `nextWave` counts waves.
- 6 rounds at once with different timings stay independent.
- A player leaving removes them; the last one ends the round with `"empty"`.
- An erroring `onEnter` moves the round on and prints the error.
- A late callback from an ended phase cannot advance the round.
- The client view's `TimeLeft` and `Changed` match the server; no attribute writes between boundaries.
- Debug tools work in Studio mode and do nothing otherwise.

### Playbooks

- Rewrite `playbooks/game/rounds-and-teams.md` on top of the package. Keep what a player sees (the
  phases, the countdown, the teams, the live score, the minimum players). The score stays in the
  playbook's own `RoundInfo` state (it is game data). The script and its "Check that it works" lines may
  change; `check-playbooks --run` must pass.
- New section or playbook: one round per plot (waves), the Catching in the depth shape.

## Calls made without asking the owner (check these)

- Callbacks get a per-phase handle for late code; calls on the round object always act.
- `onEnter`/`onExit` may yield and run on their own threads; `endWhen` may not yield.
- The phase-end reason is passed to `onExit` and `PhaseChanged`; there is no built-in win or last wave.
- `endWhenEmpty` defaults to true; the result is sent to clients and the container lives 2 s more.
- The rewritten rounds playbook keeps what players see, not the exact script.

## Left to the builder

- Internal structure (one loop per round or one shared loop), names of private functions.
- Exact error text, as long as it names the round and the phase.
- How the client view finds new rounds (a folder watch is fine).
- The exact chat command words.
