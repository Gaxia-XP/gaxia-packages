# Hitbox Package Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A `Hitbox` package: hits are judged by what the player saw, for players, NPCs and moving traps.

**Architecture:** Chrono (vendored, unchanged) sends positions and keeps their history. `HitboxService` (server) defines attacks, tracks things and judges; `HitboxController` (client) finds the hits on screen and reports ids and times. All decisions that need no Roblox service are pure functions in `Shared/HitboxMath`.

**Tech Stack:** Luau `--!strict`, Gaxia Lifecycle/Net/Signal/Trove, Chrono v2.4.3, Lune harness, Node checks, Roblox Studio.

**Spec:** `docs/superpowers/specs/2026-12-29-hitbox-package-design.md`

## Global Constraints

- Framework rules: `playbooks/framework/change-the-framework.md` R1–R13. No connections, threads or instances in a module body; `Lifecycle.Define` last; `Init` never yields.
- Chrono's files are copied unchanged from commit `67c2d0112f3901e8332e4a770830447d5e3bff35`. Only `Hitbox` modules require it. It is not a key on `Gaxia`.
- Chrono functions take the entity first: `Chrono.Entity.GetAt(entity, t)`, never `entity:GetAt(t)`.
- **`Chrono.Entity.Destroy` on the server destroys the model**, and on a client it moves the model away. Never call it directly: use `releaseEntity` (Task 3).
- Chrono settings, before `Chrono.Start()` on both sides: `CHECK_NEW_VERSION = false`, `PRINT_STARTED = false`, `PLAYER_REPLICATION = "CUSTOM"`, `REPLICATE_DEATHS = "NONE"`, `MAX_SNAPSHOT_COUNT = 60`.
- `Config.Hitbox`: `MaxRewind = 0.5`, `Tolerance = 1`, `CharacterSize = Vector3.new(4, 6, 4)`, `PositionGap = 6`, `PositionLag = 0.5` (the last two are starting values; Task 7 replaces them with measured ones).
- Net refuses Vector3 and CFrame from clients. Messages carry numbers and strings only.
- Commits are local. Do not push. Windows setup for the checks: LF worktree, `wally install`, `LUAU_AST` and `LUAU_LSP` set to full paths.

## Review Focus

- A player who leaves, dies or respawns in the middle of a swing, a sweep or a pause: no error, no hit at the old place, and the character is never destroyed by us.
- `untrack()` on a live enemy: the enemy stays in the world, on the server and on every client.
- An `OnHit`, `OnTouch` or `CanUse` that errors or yields: reported in red, and other hits and players carry on.
- `Track` called twice on one thing, or on a player's character: a clear error, not a second entity.
- An attack whose `Duration` is shorter than one frame at 15 FPS still hits.

---

### Task 1: Chrono in the framework, and the tools that read it

**Files:**
- Create: `src/ReplicatedStorage/__GaxPkgs/Shared/Chrono/` (Chrono's `src/`, 46 files)
- Create (scaffold): `src/ServerStorage/__GaxPkgs_Server/Lib/HitboxService.lua`; Create: `…/Config/Hitbox.lua`
- Modify: `…/Config/init.lua`, `…/Packages.lua`, `tools/packages.mjs`, `tools/check-architecture.mjs`, `tools/harness/runtime/{world,datatypes}.luau`, `THIRD_PARTY_NOTICES.md`, the `luau-lsp` lines in `playbooks/framework/{change-the-framework,add-a-service,add-an-anticheat-detector}.md`
- Test: `tools/harness/tests/hitbox-chrono/`

**Interfaces:**
- Produces: `require(Shared.Chrono)`; package `Hitbox` (category `Gameplay & world`, `Boot = true`, Replicated `{ "Shared/Chrono" }`); `Config.Hitbox`.

- [ ] **Step 1: Write the failing test** `hitbox-chrono`: a server script starts Chrono with the settings above and an entity type `{ TICK_RATE = 1/20, BUFFER = 0.1, STORE_SNAPSHOTS = true, FULL_ROTATION = true, MODEL_REPLICATION_MODE = "NATIVE" }`, moves an anchored part 1 stud per 1/20 s for 3 s, and asserts that `Entity.GetAt(e, os.clock() - 0.5)` is within 1.5 studs of 10 studs behind the newest position. A client script starts Chrono too and finds the entity with `Holder.GetEntityFromModel`. Print `[Chrono] ok`. Expect exit 0 and no errors.
- [ ] **Step 2: Run it; it fails** because the module is missing.
- [ ] **Step 3: Copy Chrono and scaffold.** `node scaffold.mjs new:service Hitbox --category "Gameplay & world" --description "Hits judged by what the player saw, for players, NPCs and moving traps."`, then add `Replicated = { "Shared/Chrono" }` and `Boot = true`. List only `"Shared/Chrono"`: it covers the modules inside. Remove the scaffold's example code.
- [ ] **Step 4: Teach the tools.** Each was tried in a copy of the repo:
  - `tools/packages.mjs`, `aliasRe`: `local\s+` → `(?:local|const)\s+`. Without it Chrono gives 64 "unresolved" errors; with it, 0.
  - `tools/check-architecture.mjs`: `/\/Shared\/Chrono\//` in `EXEMPT`.
  - Harness `g.vector`: wrap each function so it takes and returns the harness's Vector3, plus `zero` and `one` (in Roblox a `vector` is a Vector3). The existing 74 self-tests still pass with this.
  - Harness global `InstanceHandle`: `InstanceHandle.new(instance)`, `handle:Get()` returns the instance, `typeof(handle) == "InstanceHandle"`, and it can cross a remote.
  - Documented `luau-lsp` commands: `--ignore="**/Shared/Chrono/**"`. Chrono adds 83 errors to the old solver and 12 to the new one.
- [ ] **Step 5: Run the test (`[Chrono] ok`), then** `node tools/packages.mjs check`, `node tools/gen-api.mjs`, `node tools/check-architecture.mjs --complete` (0 violations), `node tools/run-game.mjs --self-test` (all pass), `node tools/run-game.mjs --quiet --players 3` (exit 0), and `node tools/packages.mjs build --select Hitbox --out <dir outside the repo>` followed by `rojo build` on it: all 46 Chrono files are there.
- [ ] **Step 6: Commit** `feat(hitbox): vendor Chrono v2.4.3 and teach the tools to read it`.

### Task 2: HitboxMath

**Files:** Create `src/ReplicatedStorage/__GaxPkgs/Shared/HitboxMath.lua`; Modify `Packages.lua`, `src/ReplicatedStorage/__GaxPkgs/init.lua` (type line); Test `tools/harness/tests/hitbox-math/`

**Interfaces — Produces:**
- `BoxesOverlap(a: CFrame, aSize: Vector3, b: CFrame, bSize: Vector3): boolean`: separating axis test, 15 axes, near-zero cross products skipped.
- `SweptOverlap(a0: CFrame, a1: CFrame, aSize: Vector3, b0: CFrame, b1: CFrame, bSize: Vector3): boolean`: when either box moved more than 20 studs, only the end positions. Otherwise steps no longer than half of the smallest `(aSize + bSize)` component along the relative movement, both CFrames lerped.
- `NextSwing(nextAt: number, now: number, cooldown: number): (boolean, number)`: allowed when `now >= nextAt - 0.1`; the new `nextAt` is `max(nextAt, now) + cooldown`.
- `InHitWindow(clientElapsed: number, serverElapsed: number, delay: number, duration: number, maxRewind: number): "ok" | "early" | "late"`: the client's time in `[delay - 0.05, delay + duration + 0.1]`, the server's in `[delay - 0.1, delay + duration + maxRewind]`. NaN gives `"late"`.
- `GapAllowed(gap: number, speed: number, baseGap: number, lag: number): boolean`: `gap <= baseGap + speed * lag`; NaN gives false.

- [ ] **Step 1: Write the failing test** with these cases: boxes touching at 0.1 stud overlap and at 0.1 stud apart do not; one box rotated 45° whose corner reaches in; an edge-against-edge case that only a cross-product axis separates; a 0.2-stud blade moving 18 studs past a (4, 6, 4) box hits, and a 25-stud jump over it does not; both boxes moving together 18 studs and never meeting do not hit; 100 swings each 0.1 s early at `cooldown = 0.5` take at least 49.4 s; each window edge on both sides; NaN in every number.
- [ ] **Step 2: Run; it fails. Step 3: Implement. Step 4: Run;** `[HitboxMath] ok`.
- [ ] **Step 5: Commit** `feat(hitbox): box, sweep and timing maths`.

### Task 3: Server: start, track, define, judge

**Files:** Modify `Lib/HitboxService.lua`, `src/ReplicatedStorage/__GaxPkgs/Features.lua`; Create `Shared/HitboxChrono.lua` (starts Chrono the same way on both sides); Test `tools/harness/tests/hitbox-server/` with `scenario.lua`

**Interfaces:**
- Consumes: Task 1's Chrono, Task 2's functions.
- Produces:
  - `HitboxChrono.Start(): ()` (once; later calls do nothing) and `HitboxChrono.TYPE = "GaxiaHitbox"`. It registers `GaxiaHitbox` and re-registers `PLAYER` (Chrono's own values), both with a `DELOAD_FUNCTION` that returns `true`.
  - `type AttackDef = { Size: Vector3, Offset: CFrame?, Delay: number?, Duration: number, Cooldown: number, CanUse: ((Player) -> boolean)?, OnHit: (Player, Instance) -> () }`; `HitboxService.Define(name: string, def: AttackDef): ()`; a wrong field or a repeated name errors with the attack's name.
  - `type TrackOptions = { Size: Vector3?, OnTouch: ((Player) -> ())? }`; `HitboxService.Track(thing: Model | BasePart, options: TrackOptions?): () -> ()`.
  - `HitboxService.OnRejected: Signal<Player, string>` with the reasons `"unknown"`, `"cooldown"`, `"no-swing"`, `"early"`, `"late"`, `"repeat"`, `"self"`, `"dead"`, `"reach"`, `"untracked"`.
  - For clients: tag `GaxiaHitbox` and attributes `HitboxId: number`, `HitboxSize: Vector3` on every tracked thing and character; a folder `ReplicatedStorage.GaxiaHitboxAttacks` with one `Configuration` per attack, attributes `Size`, `Offset`, `Delay`, `Duration`, `Cooldown`.
  - Net events: `Hitbox.Ready ()`, `Hitbox.Swing (name: string, clock: number)`, `Hitbox.Hit (id: number, renderTime: number, clock: number)`. Rates 1, 10 and 40 per second; every number checked finite by a validator.
  - Internal, used by Tasks 5 and 6: `poseAt(tracked, renderTime: number?): CFrame?` (history limited to `MaxRewind`; the part itself when there is no entity or it is paused) and `releaseEntity(entity)`.

- [ ] **Step 1: Write the failing test.** The scenario fires the remotes with chosen times (`harness.runClient` calling `Net.FireServer`), and the server moves an anchored target 1 stud per 1/20 s:
  - a hit whose render time matches the place the box covered is accepted, and `OnHit` runs once with that target;
  - the same hit with the current time instead is refused with `"reach"`;
  - each other reason once, in the order listed above;
  - a render time 5 s old is judged at 0.5 s;
  - `untrack()` and leaving: the enemy still has a parent; the player's character is not destroyed;
  - `OnHit` that errors shows one red error, and the next target is still hit;
  - a character is registered only after `Hitbox.Ready`, and again after a respawn.
- [ ] **Step 2: Run; it fails. Step 3: Implement.**
  - `releaseEntity`: `Chrono.Entity.SetModel(entity, nil, nil, true)`, then `Chrono.Entity.Destroy(entity)`.
  - Characters: `Chrono.Player.RegisterPlayer(player, character, { config = "PLAYER" })`.
  - Attacker's position: `ToServerTime(attackerEntity, hitClock, MaxRewind)` then `GetAt`. Attack box: that CFrame × `Offset`, `Size + 2 × Tolerance` on each axis. Target box: its `HitboxSize`.
  - One swing record per player, replaced by the next swing, cleared on death, respawn and leaving.
  - `Features.lua`: `{ Key = "Hitbox", RequiresServer = "Hitbox" }`. `Init` warns when it runs while players are already in the game: `[Hitbox] started after players joined: list "Hitbox" in ServerStorage.GaxiaFeatures, or require it from a server script that runs at start`.
- [ ] **Step 4: Run; `[Hitbox] ok`. Run Task 1 Step 5's checks.**
- [ ] **Step 5: Commit** `feat(hitbox): define attacks, track things, judge hits in the past`.

### Task 4: Client: swing and report

**Files:** Create `src/ReplicatedStorage/__GaxPkgs/Client/HitboxController.lua`; Modify `src/ReplicatedStorage/__GaxPkgs/init.lua` (`Hitbox = "HitboxController"`, type line), `Packages.lua`; Test `tools/harness/tests/hitbox-client/`

**Interfaces:**
- Consumes: Task 3's tag, attributes, folder, Net events and `HitboxChrono.Start`.
- Produces: `HitboxController.Swing(name: string): boolean`.

- [ ] **Step 1: Write the failing test:** with a still enemy in front of the player, `Swing("Sword")` returns true and the server's `OnHit` runs once; a second `Swing` inside the cooldown returns false; an unknown name returns false; an enemy behind the player is not hit; `Duration = 0.01` still hits; with no `Swing` at all, the player is registered with Chrono on the server.
- [ ] **Step 2: Run; it fails. Step 3: Implement.** Load: `HitboxChrono.Start()`, then `Hitbox.Ready`. Swing: send `Hitbox.Swing` with `Chrono.GetClientClock()`; then, on `RunService.PostSimulation`, from `Delay` until `Delay + Duration` and at least one frame, test each tagged thing except the player's own character with `BoxesOverlap`. A thing with an entity that isn't paused uses `GetTargetRenderTime` and `GetAt`; otherwise its part's CFrame and render time 0. Report each thing once per swing.
- [ ] **Step 4: Run; `[HitboxClient] ok`; Task 1 Step 5's checks. Step 5: Commit** `feat(hitbox): client swings and reports what it saw`.

### Task 5: Things that hurt players

**Files:** Modify `Lib/HitboxService.lua`, `Client/HitboxController.lua`; Test `tools/harness/tests/hitbox-touch/`

**Interfaces — Produces:** `HitboxService.PlayersIn(from: Model | BasePart, offset: CFrame, size: Vector3): { Player }`; Net event `Hitbox.Age (renderTime: number)`, 4 per second at most, sent twice a second with the render time of any server-owned tracked thing.

- [ ] **Step 1: Write the failing test:** a saw at 30 studs/s passes through a still player whose reported age is 0.3 s: `OnTouch` fires once, 0.3 s (±0.1) after the saw's server position reached the player; it fires again only after leaving and returning; a (0.5, 6, 6) saw at 200 studs/s is not skipped; a saw teleported 50 studs across a player does not hit; `PlayersIn` returns the player where the NPC was 0.3 s ago; an age of 9 s counts as 0.5 s; no report, or 2 s of silence, counts as 0; a dead player is not hit.
- [ ] **Step 2: Run; it fails. Step 3: Implement.** Age is `os.clock() - renderTime` when the report arrives, limited to `[0, MaxRewind]`, smoothed by 0.2 per report. One `Heartbeat` loop, connected only while something has `OnTouch`; players more than 20 studs plus both box sizes away are skipped before the sweep.
- [ ] **Step 4: Run; `[HitboxTouch] ok`; Task 1 Step 5's checks. Step 5: Commit** `feat(hitbox): traps and NPC attacks`.

### Task 6: Position check

**Files:** Modify `Lib/HitboxService.lua`; Test `tools/harness/tests/hitbox-position/`

- [ ] **Step 1: Write the failing test:** the test calls the check through `HitboxService._checkPosition(player, claimed: CFrame, now: number): boolean`. A claim 5 studs from a still `HumanoidRootPart` is kept, 7 is dropped, 13 at 16 studs/s is kept; the 41st update within a second is dropped. When Chrono's newest position stays 30 studs from `HumanoidRootPart` for 0.6 s, the player's entity is paused, `poseAt` gives `HumanoidRootPart`, and 5 s later it runs again. A respawn during the pause gives a fresh entity that isn't paused.
- [ ] **Step 2: Run; it fails. Step 3: Implement** the check as a Chrono middle man (`Chrono.ServerReceiver.RegisterMiddleMan("GaxiaHitbox", 0, …)`, returning `true` to drop) and a 10 Hz loop using `Entity.PauseReplication` / `ResumeReplication`. Paused, Chrono leaves a `NATIVE` model to Roblox.
- [ ] **Step 4: Run; `[HitboxPosition] ok`; Task 1 Step 5's checks. Step 5: Commit** `feat(hitbox): never trust a position far from the real one`.

### Task 7: Studio: measure, tune, prove

**Files:** Create nothing in `src/`; Modify `Config/Hitbox.lua` (measured values). Test places and scripts live in the scratchpad.

Use an own throwaway place built with `rojo build`, never another session's Studio. Two players: `StudioTestService:ExecuteMultiplayerTestAsync(2, args)`. Record `settings().Network` first, and restore and read it back at the end.

- [ ] **Step 1: Stopping is safe.** Two players and one enemy: `untrack()`, a pause and a resume, a respawn. On both clients the enemy and the characters stay visible, in the right place, and keep moving. Fail here = stop and rework `releaseEntity` before going on.
- [ ] **Step 2: Measure the honest gap** between Chrono's position and `HumanoidRootPart` on 3G while walking, falling, dashing and jumping. Set `PositionGap` and `PositionLag` to cover the largest one plus 20%.
- [ ] **Step 3: Accuracy.** Spec "Done when" 2–4: targets at 16 and 30 studs/s on 4G and 3G, NPC, trap and second player, near misses at 2 studs, one unequal pair. At least 50 swings per cell. Pass: at least 95% agreement with what the attacker's screen showed, counting separately hits that need more than `MaxRewind`. With rewind forced to 0 the same run must fall below that. Repeat one cell with the clients' `os.clock` shifted by +1000 s and −5000 s in a test copy of Chrono.
- [ ] **Step 4: Cheats and AntiCheat.** Spec "Done when" 6–8.
- [ ] **Step 5: Traffic** with 50 and 150 moving NPCs: KB/s per player and server frame time. **Stop and ask the owner** above 50 KB/s per player at 50 NPCs, or when Step 4 needs a change in AntiCheat.
- [ ] **Step 6: Commit** `feat(hitbox): position limits from measurements on 3G`.

### Task 8: Documents

**Files:** Create `playbooks/game/hitboxes.md`; Modify `CHANGELOG.md`, `MANUAL.md`, `AGENTS.md`, `playbooks/game/combat-and-npcs.md` (one link)

- [ ] **Step 1: Write the playbook** following `playbooks/WRITING.md`: sword, NPC attack, moving saw, server-fired projectile, the settings and what `MaxRewind` trades, `AntiCheat.Combat.RegisterDamage` before `TakeDamage`, the late-start warning, the numbers from Task 7, and what it does not do (limbs, projectiles that players fire).
- [ ] **Step 2: Run every command of `change-the-framework.md` Step 7**, the playbook type check in about 8 parallel groups. Compare the `luau-lsp` error counts with a baseline from `upstream/master`: no more than before, and 0 in the new files.
- [ ] **Step 3: A game without `Hitbox`** (`packages.mjs build --preset Default`) has no Chrono files, no new remotes and the same boot output.
- [ ] **Step 4: Commit** `docs(hitbox): playbook, manual and changelog`.
