# `Hitbox` package on Chrono — design

Date: 2026-12-29 · Status: draft, waiting for the owner's approval · Size: project

## Intent and why

In games built on Gaxia, attacks miss targets that were clearly inside the hitbox on the
player's screen, and traps hurt players who had already stepped away. The owner asked for a fix
for everything that moves, as one shared module in Gaxia Packages.

The cause is time. A player sees other things where they were a moment ago (network delay plus
Roblox's own smoothing), and the server checks where they are now. The fix is to check the hit
against what that player saw.

Trial, 2026-12-29, Studio on the 3G network preset. Median distance between where the player saw
the target and where the server checked:

| Target | Server's current position | Rewind by ping + 0.1 s | Chrono |
|---|---|---|---|
| NPC, 16 studs/s | 9.1 | 0.95 (95th percentile 8.7) | 0.001 |
| Anchored trap, 30 studs/s | 13.8 | 3.0 | 0.002 |
| Player against player | 8.3 | 0.99 | 0.16 (95th percentile 1.0) |

The player row has 76 samples from two clients at about 13 FPS, with Chrono drawing the target
in every column.

## Goals

- A player's melee hit counts when it touched the target on that player's screen.
- An NPC attack, trap, moving part or server-fired projectile hurts a player only when it touched
  them on that player's screen.
- The server still decides. A client can't choose damage, reach, cooldown or how far back to look.
- Game code writes one definition and one callback. It never sees clocks or snapshots.

## Non-goals (version 1)

- Projectiles fired by players. They need muzzle, path and speed checks of their own: version 2.
- Limb or animation accuracy. Chrono stores the root position and turn, so a target is one box.
- Targets more than 100 studs away. Chrono stops sending them there.
- Damage, knockback, teams, hit effects, wall checks. The game does these in the callback.
- Chrono's bandwidth-saving modes (`NATIVE_WITH_LOCK`, `CUSTOM`). Not verified in the trial.

## Anti-goals

- Changing how a game without `Hitbox` behaves. Chrono starts only when `Hitbox` is used.
- Editing Chrono's source. Updating it means replacing one folder.
- Opening a way around AntiCheat (see "Position check").

## Approaches

1. **Chrono as the base, a Gaxia module on top** (picked by the owner after the trial). Accurate
   for all three kinds of target. Cost: 45 vendored files (231 KB) and extra position traffic.
2. Own rewind from ping and a fixed smoothing guess. Small, but the trial shows a long tail and a
   wrong answer for anchored parts, which Roblox delays differently from characters.
3. Trust the client's hit and allow a wide distance. Simple, but on 3G the margin must exceed
   9 studs, which gives cheaters the same reach.

## What game code looks like

Server:

```lua
GaxiaServer.Hitbox.Define("Sword", {
	Size = Vector3.new(6, 5, 7),
	Offset = CFrame.new(0, 0, -3.5), -- from the attacker's HumanoidRootPart
	Delay = 0.2,      -- seconds from the swing until the blade can hit
	Duration = 0.15,  -- seconds it can hit
	Cooldown = 0.5,
	CanUse = function(player: Player): boolean ... end,
	OnHit = function(player: Player, target: Model) ... end,
})

local untrack = GaxiaServer.Hitbox.Track(enemy)               -- can be hit
GaxiaServer.Hitbox.Track(saw, { OnTouch = function(player) ... end }) -- also hurts players
for _, player in GaxiaServer.Hitbox.PlayersIn(enemy, CFrame.new(0, 0, -3), Vector3.new(5, 5, 6)) do ... end
```

Client: `Gaxia.Hitbox.Swing("Sword"): boolean` (false when the name is unknown or it is cooling
down). `Gaxia.Hitbox.Start()` starts Chrono on clients of a game that only has traps and NPCs.

- Player characters are tracked automatically.
- `Track` takes a Model with a PrimaryPart, or a BasePart. `Size` is optional: a part uses its own
  size, a Model with a Humanoid uses `Config.Hitbox.CharacterSize`, any other Model its extents
  when tracked. Tracking ends by itself when the instance is destroyed.
- `OnHit` runs once per target per swing. `OnTouch` runs once each time a player enters the box.
- Before `TakeDamage` on a player the game still calls `AntiCheat.Combat.RegisterDamage`.

## How it works

### A. A player attacks

1. `Swing` tells the server the attack name and the client's clock. The server checks the name,
   `CanUse` and the cooldown (20% slack, because jitter moves two arrivals closer together), then
   opens a swing for that player.
2. While the blade can hit, the client compares the attack box with each target's box every frame.
   It reads the target from Chrono at the current render time, not from the part: Chrono does not
   move off-screen parts every frame.
3. For each new target it sends the target's id, the target's render time and its own clock.
4. The server accepts the hit when the swing is open, the clock is inside the swing's hit window,
   the target was not hit by this swing, and the two boxes overlap. Both positions come from
   `ServerClock.ToServerTime` + `Entity.GetAt`, limited to `MaxRewind`. The attack box is grown by
   `Tolerance`, because the attacker's last position update can be 50 ms old.

The client sends no positions, sizes or damage.

### B. Something on the server hurts a player

A client that decides its own damage can simply not report it, so the server checks.

1. Each client reports, twice a second, its clock and the render time of server-owned things.
   From this the server knows how old that player's picture is.
2. Every server frame, for each `OnTouch` thing and nearby player, the server takes the player's
   newest position and the thing's position as old as that player's picture, limited to
   `MaxRewind`. It sweeps the box between two frames, so a fast part can't jump over a player.
3. `PlayersIn` does the same once, for an NPC attack at the moment it lands.

A cheater who lies about the picture's age gains at most `MaxRewind`.

### Position check

Read in Chrono's source (`src/Server/Receiver.luau`), not yet reproduced: in `NATIVE` mode a
client sends Chrono its position separately from Roblox physics. Other clients and the rewind use
Chrono's value; Gaxia's detectors read `HumanoidRootPart`. A cheater could stand in one place and
report another, and AntiCheat would not see it.

`Hitbox` registers a Chrono middle man that drops an update further than `MaxPositionGap` from
the server's `HumanoidRootPart`. This is required for version 1, with a test that fakes a position.

### Chrono settings `Hitbox` fixes

- `CHECK_NEW_VERSION = false`: it calls the GitHub API from the game server.
- `REPLICATE_DEATHS = "NONE"`: on death Chrono sets Health 0, 10, 0. CombatGuard would see an
  unregistered drop and flag the player "Combat" / hard. Roblox already replicates deaths here.
- One entity type for tracked things: 20 updates a second, 0.1 s buffer, `STORE_SNAPSHOTS = true`,
  full rotation. `NATIVE` mode for everything. `PRINT_STARTED = false`.

## Settings (`Config/Hitbox.lua`)

| Name | Default | Meaning |
|---|---|---|
| `MaxRewind` | 0.5 s | **Owner decides.** How far back a hit may be judged |
| `Tolerance` | 1 stud | Added to each side of the attack box on the server |
| `CharacterSize` | (4, 6, 4) | Box of a player or Humanoid, whatever they wear |
| `MaxPositionGap` | set by measurement | Largest honest gap on 3G at dash speed, plus a margin |

`MaxRewind` trades fairness. From the trial, a hit on an NPC needs about 0.3 s on 4G and 0.55 s on
3G; player against player needed about 0.8 s on 3G. With 0.5 s, 4G is covered and 3G players miss
some hits. With 1 s, 3G is covered, but a player can be hit up to a second after leaving.

## Files

- `Shared/Chrono/`: Chrono v2.4.3 `src/`, unchanged (MIT, commit 67c2d01). Not a public
  `Gaxia.Chrono` key. Added to `THIRD_PARTY_NOTICES.md`, and excluded from the architecture and
  type checks like `Component` and `Jecs`.
- `Shared/HitboxMath.lua`: box overlap and swept box. Pure functions, tested headlessly.
- `Client/HitboxController.lua` (`Gaxia.Hitbox`), `Lib/HitboxService.lua` (`GaxiaServer.Hitbox`),
  `Config/Hitbox.lua`.
- `Packages.lua`: package `Hitbox`, `Boot = false`.
- New playbook `playbooks/game/hitboxes.md`, CHANGELOG, MANUAL and AGENTS.md lines. The existing
  sword playbook keeps working and only gets a link.
- Messages go through Gaxia Net with a rate limit.

## Done when

1. Every check in `playbooks/framework/change-the-framework.md`, Step 7, passes.
2. In Studio on 4G and 3G: hits on a walking NPC, a moving trap and a second player register when
   the boxes overlapped on the attacker's screen, and not otherwise. Hits needing more than
   `MaxRewind` are counted separately.
3. Refused by the server: a hit with no swing, too early or late, twice on one target, out of
   reach, a faked render time, a faked Chrono position.
4. AntiCheat raises no flag while walking, jumping, dashing, dying, respawning, sitting,
   ragdolling and being teleported by the server with a whitelist; a real teleport is still flagged.
5. Measured and written in the playbook: traffic and server time with 50 and 150 tracked NPCs.
6. A game without `Hitbox` starts no Chrono code and has no Chrono remotes in use.

Stop and ask the owner if 4 fails in a way that needs a change in AntiCheat, or if 5 shows more
than 50 KB/s per player at 50 NPCs.

## Left to the builder

- The exact overlap and sweep algorithm, message names, rate limits and how nearby players are found.
- Whether `luau-ast`, `gen-api.mjs`, `packages.mjs` and the headless harness accept Chrono's
  `const` syntax and `.model.json` remotes. `lune`, `luau-lsp` and `selene` parse `const`.
- How a second `Define` with the same name, or `Swing` before Chrono is ready, is reported.
