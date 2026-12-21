# Round Package Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A `Round` package: the server runs any number of independent rounds (ordered phases, waves, players), and clients read each round's phase, wave and time left.

**Architecture:** Server service `Lib/RoundService` (`GaxiaServer.Round`) creates round objects; each round mirrors its public state into one `Gaxia.State` container `Round_<name>`, written only at boundaries. A shared module `Shared/Round` (`Gaxia.Round`) gives clients read-only views over those containers. Tests run in the headless harness (`node tools/run-game.mjs`).

**Tech Stack:** Luau (`--!strict`), Gaxia framework (Lifecycle, Signal, Trove, ReplicatedState), Lune harness, Node checks.

**Spec:** `docs/superpowers/specs/2026-12-21-round-package-design.md`

## Global Constraints

- Framework rules from `playbooks/framework/add-a-service.md` Step 5 (body defines only; static requires at the top; Init sync; `Lifecycle.Define` last; never require `ReplicatedState` at the top of a Lib module: resolve it in a function).
- Times are `workspace:GetServerTimeNow()` seconds. State keys exactly: `Phase` (string), `Wave` (number), `EndsAt` (number, 0 = no limit), `Frozen` (bool), `Players` (comma-separated UserIds), `Result` (string, "" until ended).
- State container name `Round_<name>`; it is destroyed about 2 s after `End`.
- `Config.Round.CheckInterval = 0.25`, `Config.Round.MaxRounds = 64`.
- Phase-end reasons exactly: `"time"`, `"done"`, `"skipped"`, `"error"`, `"end"`.
- Package `Round`, category `"Progression & live ops"`, not Boot; Server `Lib/RoundService`, Replicated `Shared/Round`.
- Every check in `playbooks/framework/change-the-framework.md` passes; new self-test cases live in `tools/harness/tests/round-*`.

## Review Focus

- `End` called from inside `onEnter`/`onExit`/`endWhen` of the same round: no double `onExit`, no error, round ends once.
- Two rounds created with the same name while the first is still in its 2 s teardown: `new` errors with a clear message until the name is free; a client view of the old one fires `Ended`, `Added` fires for the new.
- `length = 0` and `nextPhase` loops with no length and no `endWhen`: a 0-length phase hands over on the next check, never in a tight loop in the same frame.
- A player removed while being the round's last player during `onEnter` yields: the round ends `"empty"` once, and the yielding `onEnter` thread's later calls on its dead `phase` handle do nothing.
- `MaxRounds` reached: `new` errors; ended rounds free their slot.

---

### Task 1: Server rounds: phases, waves, reasons, handles, errors

**Files:**
- Create (scaffold): `src/ServerStorage/__GaxPkgs_Server/Lib/RoundService.lua`
- Create: `src/ServerStorage/__GaxPkgs_Server/Config/Round.lua`
- Modify: `src/ServerStorage/__GaxPkgs_Server/Config/init.lua` (add `Round = require(script.Round),` above `Features`), `CHANGELOG.md` (Added — Round)
- Test: `tools/harness/tests/round-phases/` (`expect.json`, `game/ServerScriptService/Phases.server.lua`)

**Interfaces:**
- Produces (exported types in RoundService):
  - `type PhaseDef = { name: string, length: number?, endWhen: ((Round) -> boolean)?, onEnter: ((Round, PhaseHandle) -> ())?, onExit: ((Round, string) -> ())?, nextPhase: string?, nextWave: boolean? }`
  - `type RoundDef = { name: string, phases: { PhaseDef }, players: { Player }?, endWhenEmpty: boolean?, onPlayerRemoved: ((Round, Player) -> ())?, onEnd: ((Round, any) -> ())? }`
  - `type PhaseHandle = { trove: Trove, IsCurrent: (self) -> boolean, Next: (self) -> (), End: (self, result: any?) -> () }`
  - Round object: fields `name: string, phase: string, wave: number, endsAt: number?, trove: Trove, roundTrove: Trove`; methods `Start(), NextPhase(), GoTo(phase: string, wave: number?), End(result: any?), TimeLeft(): number, IsRunning(): boolean, AddPlayer(Player), RemovePlayer(Player), GetPlayers(): {Player}`; signals `PhaseChanged: Signal<string, number, string>` (phase, wave, reason of the previous phase), `Ended: Signal<any>`
  - Service: `RoundService.new(def: RoundDef): Round`, `RoundService.Get(name: string): Round?`, `RoundService.All(): {Round}`, `RoundService.Created: Signal<Round>`

- [ ] **Step 1: Scaffold.** Run `node scaffold.mjs new:service Round --category "Progression & live ops" --description "Rounds and waves: ordered phases with timers, several rounds per server, synced to clients."`. Expected: a line starting `✓ wired GaxiaServer.Round`.
- [ ] **Step 2: Write the failing test** `round-phases`: a server script creating rounds with `RoundService.new` and recording events, then printing `[Round] ok` or `[Round] FAIL: …`. Assertions (seconds of simulated time, tolerance one check interval):
  - phases `A(2) → B(3)` then end: `PhaseChanged` order `A, B`; `Ended` fires with result `nil` at ≈5 s; `IsRunning()` false after.
  - `endWhen` true at 1 s on a 10 s phase: next phase starts at ≈1 s; reason `"done"`. Timeout reason `"time"`.
  - loop `Wave(1) → Rest(1, nextPhase="Wave", nextWave=true)`: after ≈6 s, `wave == 4`; game calls `End("lost")`; `onExit` of the current phase gets `"end"`; `Ended` gets `"lost"`.
  - `onEnter` that `error("boom")`: round moves on with reason `"error"`; the harness shows the error once (expect `errors` contains `boom`).
  - `onEnter` yielding `task.wait(5)` on a 1 s phase: phase still ends at ≈1 s.
  - a `phase` handle kept from wave 1, used at wave 2 (`handle:Next()`, `handle:End()`): no effect; `handle:IsCurrent()` false.
  - `End` inside `onEnter`: `onExit` runs once, `Ended` fires once.
  - a phase with `length = 0` and no `endWhen` hands over on the next check, and a loop of two `length = 0` phases advances at most once per check interval (count ≤ 1/0.25 per second).
  - `r.trove` gets a Part in `onEnter`; it is destroyed when the phase ends. `roundTrove` objects survive phases and go at `End`.
  - `expect.json`: `"players": 1`, `"seconds": 30`, `"exit": 1`, `"errors": [{ "contains": "boom" }]`, `"prints": [{ "contains": "[Round] ok" }]`.
- [ ] **Step 3: Run it to verify it fails.** `node tools/run-game.mjs --game tools/harness/tests/round-phases/game --seconds 30`. Expected: `[Round] FAIL` or a missing-function error.
- [ ] **Step 4: Implement** `Config/Round.lua` (typed `RoundConfig = { CheckInterval: number, MaxRounds: number }`) and `RoundService` per the Interfaces. One `task.spawn` loop per round stepping every `CheckInterval`; a phase token (incrementing number) guards boundaries; callbacks run with `task.spawn(xpcall …)` (`onEnter`, `onExit`) or `xpcall` inline (`endWhen`); an error prints with `` `[Round] {round.name}/{phase}: {err}` `` through `task.spawn(error, …)` so it is red. `MaxRounds` and duplicate live names error in `new`.
- [ ] **Step 5: Run the test; expect `[Round] ok`** and exit 1 only because of `boom`.
- [ ] **Step 6: Framework checks.** `node tools/packages.mjs fix && node tools/packages.mjs check && node tools/check-architecture.mjs && node tools/gen-api.mjs && node tools/gen-api.mjs --check`. Expected: each prints its ✓ / `0 violation(s)` line.
- [ ] **Step 7: Commit** `feat(round): server rounds with phases, waves and per-phase handles`.

### Task 2: Players, empty rounds, many rounds at once

**Files:**
- Modify: `src/ServerStorage/__GaxPkgs_Server/Lib/RoundService.lua`
- Test: `tools/harness/tests/round-players/` (`expect.json`, `scenario.lua`, `game/ServerScriptService/Plots.server.lua`)

**Interfaces:**
- Consumes: Task 1's `RoundService.new`, `Round:AddPlayer/RemovePlayer/GetPlayers`, `Ended`.
- Produces: player removal on `Players.PlayerRemoving` for every round (connected in the service Init); `onPlayerRemoved(round, player)` callback.

- [ ] **Step 1: Write the failing test** `round-players` (scenario with 6 players `P1…P6` joining 1 s apart): the server creates one round per player, `Plot_1…Plot_6`, phases `Wave(3 + i) → Rest(1, nextPhase="Wave", nextWave=true)`. Assertions printed as `[Plots] ok`:
  - after 20 s each round's `wave` matches its own timing (`Plot_1` ≠ `Plot_6`), none affected the others;
  - `P3` leaves: `onPlayerRemoved` fired once, `Plot_3` ends `"empty"`, other five still running;
  - a round with `endWhenEmpty = false` and no players keeps running after everyone leaves;
  - `RoundService.new{ name = "Plot_1", … }` while `Plot_1` runs errors with a message naming `Plot_1`; after `Plot_1:End()` and 3 s, the same call works;
  - with `Config.Round.MaxRounds` set to 8 in the script before creating rounds (`GaxiaServer.Config.Round.MaxRounds = 8`), the 9th `new` errors and ending one frees a slot.
- [ ] **Step 2: Run it to verify it fails.** `node tools/run-game.mjs --game tools/harness/tests/round-players/game --scenario tools/harness/tests/round-players/scenario.lua`. Expected: `[Plots] FAIL`.
- [ ] **Step 3: Implement** player tracking (a set per round; `RemovePlayer` fires `onPlayerRemoved` then ends `"empty"` when `endWhenEmpty ~= false` and the set became empty), the PlayerRemoving hook in Init, name/slot release when teardown finishes.
- [ ] **Step 4: Run both round tests; expect `[Plots] ok` and `[Round] ok`.**
- [ ] **Step 5: Commit** `feat(round): players, empty rounds, independent rounds`.

### Task 3: Replication and the client view

**Files:**
- Modify: `src/ServerStorage/__GaxPkgs_Server/Lib/RoundService.lua` (state writes)
- Create: `src/ReplicatedStorage/__GaxPkgs/Shared/Round.lua`
- Modify: `src/ReplicatedStorage/__GaxPkgs/init.lua` (type line `Round : typeof(require(script.Shared.Round)),` in `GaxiaPackage`), `Packages.lua` (add `Replicated = { "Shared/Round" }` to `Round`, then `packages.mjs fix`)
- Test: `tools/harness/tests/round-client/` (`expect.json`, `game/ServerScriptService/Server.server.lua`, `game/StarterPlayer/StarterPlayerScripts/Hud.client.lua`)

**Interfaces:**
- Consumes: Task 1/2 round object and lifecycle.
- Produces (client, `Gaxia.Round`): `Round.Watch(name: string): View?` (waits up to 10 s), `Round.Mine(): { View }`, `Round.Added: Signal<string>`; `View = { name: string, Get: (self) -> { phase: string, wave: number, endsAt: number?, frozen: boolean, players: { number } }, TimeLeft: (self) -> number, Changed: Signal<{...}>, Ended: Signal<string> }`. `TimeLeft` returns `math.huge` when `endsAt` is nil.
- Server writes the six keys of Global Constraints at: Start, every phase change, wave change, player change, freeze change, and End (`Result` = `tostring(result or "")`, container destroyed 2 s later).

- [ ] **Step 1: Write the failing test** `round-client`: the server runs `Plot_1` for player 1 (`Wave(5) → Rest(2, loop, nextWave)`) and `Other` without player 1; it counts writes by connecting `GetAttributeChangedSignal` on the container in a server script. The client prints `[Hud] ok` when:
  - `Mine()` holds only `Plot_1`; `Watch("Plot_1"):Get().phase/wave` follow the server within one frame of each change;
  - `TimeLeft()` at 1 s into `Wave` is ≈4 (±0.1);
  - `Changed` fired once per boundary; the server saw 0 attribute writes between boundaries (server prints `[Writes] ok`);
  - after the server calls `End("won")`, `Ended` fires with `"won"`, then a new `Plot_1` round starts: `Added` fires with `"Plot_1"` and a fresh `Watch` works.
- [ ] **Step 2: Run it to verify it fails.** `node tools/run-game.mjs --game tools/harness/tests/round-client/game --seconds 20`.
- [ ] **Step 3: Implement** the state writes in RoundService (resolve `ReplicatedState` with a require inside a function or through Lifecycle per R7) and `Shared/Round.lua` (client-only body behind `RunService:IsClient()`, server stub returns the same API shape with `Watch` returning nil). Views watch the `GaxiaState` folder for `Round_*` children.
- [ ] **Step 4: Run all three round tests; expect `[Hud] ok`, `[Writes] ok`, `[Plots] ok`, `[Round] ok`.**
- [ ] **Step 5: Checks** as Task 1 Step 6, plus `node tools/run-game.mjs --quiet --players 3` (exit 0).
- [ ] **Step 6: Commit** `feat(round): replicate rounds and add the client view`.

### Task 4: Studio debug tools and the /round chat command

**Files:**
- Modify: `src/ServerStorage/__GaxPkgs_Server/Lib/RoundService.lua`
- Test: `tools/harness/tests/round-debug/` and `tools/harness/tests/round-debug-live/` (same game folder copied; the live case sets studio off)

**Interfaces:**
- Produces: `RoundService.Debug.Skip(name: string)`, `.GoTo(name: string, phase: string, wave: number?)`, `.Freeze(name: string, on: boolean)`, `.SetLengths(name: string, lengths: { [string]: number })`. Each does nothing and returns false when `RunService:IsStudio()` is false; true when it acted. Freeze stops the phase clock and sets `Frozen = true` and `EndsAt = 0`; unfreeze sets a new `EndsAt` from the time left. When the Admin package is running (`Lifecycle.Find("Admin")` in Start), register `/round skip|goto|freeze|unfreeze <name> [phase] [wave]` through `AdminCommands.Register` with the admin role.

- [ ] **Step 1: Write the failing tests.** `round-debug` (Studio, default): `Skip` moves to the next phase with reason `"skipped"`; `GoTo("Plot_1","Wave",7)` sets wave 7; `Freeze` for 3 s keeps `TimeLeft` constant and `Frozen` true, unfreeze resumes; `SetLengths({Wave = 1})` shortens the next Wave. Prints `[Debug] ok`. `round-debug-live`: same calls return false and change nothing; prints `[Debug live] ok`. The self-test runner passes `studio` only through `expect.json`, so add `"studio": false` support to `selfTest` in `tools/run-game.mjs` (`studio: expect.studio`).
- [ ] **Step 2: Run both; expect FAIL.** `node tools/run-game.mjs --game <dir>` and the same with `--no-studio`.
- [ ] **Step 3: Implement** the Debug table and the optional Admin command.
- [ ] **Step 4: Run all round tests and `node tools/run-game.mjs --self-test`; expect every case `✓`.**
- [ ] **Step 5: Commit** `feat(round): Studio debug tools and /round command`.

### Task 5: Playbooks and docs

**Files:**
- Modify: `playbooks/game/rounds-and-teams.md` (rewrite on the package), `AGENTS.md` (router row for waves per plot), `MANUAL.md` (new section for Round), `CHANGELOG.md`
- Create: `playbooks/game/waves-per-plot.md`

**Interfaces:**
- Consumes: the API pages generated by `gen-api` (`playbooks/api/Round.md` and the client page). Only names on those pages may appear.

- [ ] **Step 1: Rewrite `rounds-and-teams.md`.** Keep what a player sees: Waiting (minimum players), intermission countdown, random map, Red/Blue teams, round timer, live score in the playbook's own `RoundInfo` state, winner reward. The loop becomes one server-wide round (`endWhenEmpty = false`) with phases `Waiting → Intermission → Round → Results` and `nextPhase = "Waiting"` on Results. Update its "Check that it works" list to the new Output lines.
- [ ] **Step 2: Write `waves-per-plot.md`** (template of `playbooks/TEMPLATE.md`): one round per plot owner, `Build → Wave → Rest` loop, enemies spawned in `onEnter` through the `phase` handle and `phase.trove`, `onExit` reason `"time"` → `r:End("lost")`, a HUD from `Gaxia.Round.Mine()` drawing `Wave N` and the countdown, `Ended` shows won/lost. Runs in an empty Baseplate (builds plots and placeholder enemies itself).
- [ ] **Step 3: Router and manual.** AGENTS.md row: "waves on each player's plot, tower defence, wave defence / เวฟ, ป้องกันฐาน" → `game/waves-per-plot`. MANUAL section with the API summary.
- [ ] **Step 4: Run** `node tools/check-playbooks.mjs --v2 --run` (types with `LUAU_LSP` and `ROBLOX_DEFS` set; on Windows pass the files in groups) and `--no-types --run`. Expected: `0 problem(s)`.
- [ ] **Step 5: Commit** `docs(round): rounds playbook on the Round package, waves per plot`.
