# Changelog — GaxiaPackages

All notable changes to the GaxiaPackages in-game framework. Runtime version is
exposed as `Gaxia.VERSION` (shared) and `GaxiaServer.VERSION` (server).

The format is loosely based on [Keep a Changelog](https://keepachangelog.com/);
this framework uses a single rolling version until a public release cut.

## Unreleased

### Added — a camera that turns with the course, glassy walls, clock-driven parts, models over grey parts, on-screen buttons

- `Gaxia.Camera.StartRig` takes `Areas = { Tag?, Blend? }`: parts tagged `CameraArea` set `Yaw`, `Pitch` and `Zoom` where
  they lie, and the view blends between two of them (put a 90° area in a U-turn for a calm view). `SnapDistance` shows a respawn at once instead of sweeping over the
  map. `Camera.GetYaw()` tells which way the rig looks now. The maths is `CameraRigMath.AreaView` and `ShortTurn`.
- New package `SeeThrough` (client): parts with the tag turn glassy while they stand between the camera and the player.
- New package `ClockMotion` (shared): `Swing`, `SwingVelocity` and `IsOn` give a platform's place and a trap's state from
  the time alone, so the server and every client agree with nothing sent.
- New package `Skin` (client): `Cover` hides plain parts once the model over them has loaded, and keeps them when it
  cannot; `Follow` keeps an anchored model on a part that moves.
- New package `Smoother` (shared): hides the server's corrections of something this client predicts (Server Authority).
- `Gaxia.RateMeter` (package `Perf`): judges a long test by its worst minute.
- `Gaxia.Input.AddButton(name, button)`: an on-screen button holds the same action as the keys. `IsHeld(name, atLeast?)`
  counts a quick tap for at least that many seconds. `HideJumpButton()` hides Roblox's own jump button.
- **What changes for games:** nothing until you use them. A game with a picked install adds the new packages to its pick.
- Harness: `InputAction:Fire` and `GetState` work, and `PreloadAsync` calls back for each asset of an Instance
  (`rbxassetid://0` fails).
- New playbook: `playbooks/game/follow-camera-and-moving-course.md`.

### Added — bring the saves of an older DataStore in, and write one last value

- `Data.AddImport({ Name, Read, Merge, EveryJoin? })`: for a game that saved with its own DataStore before Gaxia. Each
  player's old save is merged into their data as it loads, before `Data.WaitFor` returns it. While the old store does
  not answer it is asked again, and the player's data counts as not loaded, so nobody starts from zero by mistake. The
  old store is never written. `EveryJoin` keeps merging while servers of the old version still run.
- `Data.OnReleasing` (player, data) fires just before the last save of a player's data (leave, kick, shutdown), while
  `Get` and `Set` still work. `OnReleased` still fires after it, when they no longer do.
- **What changes for games:** nothing until you call `AddImport`. The saved field `__imports` is reserved for it.
- Playbook: `playbooks/game/player-data.md` Step 4.

### Added — best-ever boards

- `Leaderboard.Record(name, userId, value)`: raises a score and never lowers it. A write that fails is tried again
  every 30 seconds and when the server closes, also after the player left.
- `Leaderboard.GetBoard(name, player, { Count, Own, Record })`: the board as one player sees it. It has display names,
  shared ranks for equal scores, the player's own row and rank, and `failed` when the list could not be read.
- **What changes for games:** `Update`, `GetTop` and `GetRank` work as before.

### Added — game passes that are watched for you

- `Monetization.WatchGamePasses(ids)` and `Monetization.OnGamePassOwned` (player, gamePassId, justBought): tells once
  per player and pass who has bought it, on join and right after a purchase. Roblox is asked again for as long as it
  does not answer, or does not know of the purchase yet. A free trial does not count.
- **What changes for games:** nothing until you call it. Passes that are not watched behave as before.

### Added — daily quests, 2D games seen from the side, dragging from a button

- New package `DailyQuests` (shared, pure): one quest a day from each tier of your own list, the same for a player on
  every server. The game saves the list and pays.
- New package `Playback` (shared, pure): shows a fight that only the server runs from small snapshots. Movement is
  smooth, events come when they are due, and the whole stage can run faster, slower or stand still.
- New package `SideView` (shared, pure): studs to pixels and back for a level seen from the side, with panning.
- New package `Sprite` (client): one picture of a sprite sheet as an ImageLabel: mirrored, cut or as a 9-slice frame.
- `Pointer.BindButton(button, name)`: a press may begin on a GUI button and be dragged off it. `Pointer.CancelPress()`
  ends a press without a Tap. `Pointer.Configure({ Pinch = false })` ignores a second finger. `Pointer.IsTouch()`
  tells a finger from the mouse.
- Harness: `run-game.mjs --build` runs a game's own Rojo project too, where a service is one `$path`; it was built as
  a folder beside the service, and its scripts never ran. Properties set on a service count.
  `require("./Name")` and the other path forms work.
- **What changes for games:** `Pointer.DragEnd` has a third argument, `cancelled`: true when nobody let go. A touch that
  the system takes away (a call, a notification) now ends the press with it, and gives no Tap any more.
  A game with a picked install adds the new packages to its pick to get them.
- New playbook: `playbooks/game/side-view-2d.md`. Daily quests: `playbooks/game/live-ops.md` Step 5.

### Added — harness

- `harness.passes("fail" | "ok")` makes game pass lookups fail and work again. New self-test cases: `data-import`,
  `leaderboard-best`, `pass-watch`, `daily-quests`, `playback`, `side-view`.

### Added — update without disconnects, bots and fair turns, tips, breakable structures, a wrecking crane, model pictures

- New package `SoftShutdown`. When a server closes for an update, `GaxiaServer.SoftShutdown.Start` moves its players to a
  reserved waiting server on the new version and back to the public game. Refused teleports are tried again until
  25 seconds have passed. `IsReservedServer()` is for `ServerStorage.GaxiaFeatures`, `IsWaitingServer()` for the game's
  main script: a server reserved for a match is not mistaken for a waiting one. `Gaxia.SoftShutdown.OnMoving` shows
  the player a screen, without a remote.
- New package `RoleQueue`: `Gaxia.RoleQueue.new({ Needed, Fill, SoloEvery })` gives everybody a turn before anybody gets
  a second one. Leaving and coming back does not help. `Preview` tells who is next.
- New package `Participants`: players and bots in one list with roles. `FillTo` tops up with bots, `MoveTo` moves either
  kind safely, `WatchRole` tells once when somebody with a role left or did nothing for too long.
- New package `Tips`: one tip at a time for new players, with an arrow over a button, a part or a point. Seen tips are
  saved (key `SeenTips`), and nothing shows before the save file is known.
- New package `Breakable`: parts that stand face to face hold each other. A hit frees them, and what nothing holds up
  falls. `HitAhead` breaks what a ball is about to hit, so fast balls do not jump through thin walls. `RepairBy` checks
  distance and cooldown. `Gaxia.Breakable.StartAim` is the repair tool's aim for mouse and touch.
- New package `WreckingCrane`: a crane that a player or the server drives. The server owns the physics and checks every
  input. `Gaxia.WreckingCrane.StartControls` has keys, a stick and buttons. It has no gamepad controls.
- New package `Portrait` (client): `Gaxia.Portrait.Show(viewport, model)` draws a model in the middle of a
  ViewportFrame and fills it, whatever its size.
- **What changes for games:** nothing until you use them. Only `Tips` is in the list of services that start at boot, and
  it does nothing without tips. A game with a picked install adds the names to its pick to get them.
- Harness: `harness.join` takes teleport data, `harness.close()` closes the server while players are in it,
  `--reserved` runs a reserved server, and `Players:CreateHumanoidModelFromDescriptionAsync` works.
- New playbooks: `update-without-disconnects`, `bots-and-role-turns`, `new-player-tips`, `breakable-and-wrecking-crane`
  and `pictures-of-models` in `playbooks/game/`.

### Added — hits that land where the player saw them

- New package `Hitbox`. `GaxiaServer.Hitbox.Define` describes an attack, `Gaxia.Hitbox.Swing` (client) uses it, and the
  server checks each hit at the moment the player saw it, at most `Config.Hitbox.MaxRewind` (0.5) seconds ago.
  `Track(thing, { Size, OnTouch })` makes an enemy, trap or prop hittable; `PlayersIn` is for an NPC's own attack;
  `OnRejected` tells why a hit was refused. Player characters need no setup.
- Positions and their history come from Chrono v2.4.3 (MIT), vendored in `Shared/Chrono` with one change,
  marked "Gaxia change" in `Server/Receiver.luau`: an empty or cut-off position packet from a client is dropped. Before,
  each one made the server throw an error. Make this change again when updating Chrono.
- **What changes for games:** nothing until a server script uses `GaxiaServer.Hitbox` or `ServerStorage.GaxiaFeatures`
  lists `"Hitbox"`. Then every client starts Chrono, which shows other players and tracked things. A game with a picked
  install adds `Hitbox` to its pick to get it.
- New playbook: `playbooks/game/hitboxes.md`.

### Added — dash, landing rings, cartoon words, a bouncy spring, music settings per track

- New package `Dash` (client): `Gaxia.Dash.Start(direction?, { Speed, Time })` pushes the player's own character. It
  looks ahead every physics step, slows down before a wall and slides along it instead of bouncing off. `Dash.Stop`,
  `Dash.IsDashing`. It has no cooldown of its own. The maths is in `Gaxia.DashMath`.
- `Gaxia.Effects.ShowWord(text, at, options?)`: a word that pops up over a point, a part or an attachment, floats and
  fades. The default font has Thai letters.
- `Gaxia.Effects.ShowLanding(at, seconds, options?)`: a ring on the ground that closes at the moment something lands.
  Returns a function that takes it away early. `Effects.ClearAll` removes both.
- `Gaxia.Spring.Bouncy(value, frequency?, damping?)`: a spring that swings past its target and back, for a number,
  Vector2 or Vector3. The result does not depend on the frame rate.
- `Gaxia.Sound.PlayMusic` takes a third argument, the same props as `Play`: `{ volume = 0.4, PlaybackSpeed = 1.1 }`.
  The track's volume is kept under the `music` category volume.
- **What changes for games:** nothing until you use them. `Spring.new`, `PlayMusic(id, fadeIn)` and the other `Effects`
  functions work as before. A game with a picked install adds `Dash` to its pick to get it.
- New playbook: `playbooks/game/dash-and-cartoon-effects.md`. MANUAL §5.6 described `Spring.Speed` and `Spring.Damper`,
  which never existed; it now shows the real arguments.

### Fixed — a type the server refuses no longer vanishes in silence, or counts against the player

- `Net.FireServer`, `Net.InvokeServer`, `Net.Client.Fire` and `Net.Client.Invoke` check the types before sending. For
  a Vector3, CFrame, Color3, EnumItem, an Instance (without `allowInstances`) or a table key that is not a string or a
  number, nothing is sent and Output shows a red error with your script's line, the remote, the type and where it is:
  `Net.FireServer('Dash') was not sent: argument 2 has the type Vector3, ...`. At most one per remote and type every
  10 seconds, and your script goes on. Before, the server dropped the whole message without a word and added a soft
  AntiCheat flag (`RemoteUnsupportedType` or `RemoteMalformed`) to an honest player.
- **What changes for games:** no message that arrived before is refused now, and none that was refused arrives. A red
  error of this kind points at a message your game was already losing: send numbers instead (`v.X, v.Y, v.Z`).
  `Net.Client.Invoke` answers `"UNSUPPORTED_TYPE"` for all of these types (it was `"MALFORMED"` for most). The server's
  own checks are the same: a forged message with such a type is still refused and flagged.
- Server → client messages are not affected: they carry every one of these types.

### Added — Instances from the client, per endpoint

- `Net.Server.RegisterEvent` and `RegisterFunction` take `allowInstances = true`: the payload may then carry
  Instances (a ProximityPrompt, a model the player clicked). `validate` is required with it. Other Roblox values
  (CFrame, Color3, ...) are still refused, and every endpoint without the option refuses Instances as before.
- A request whose Instance the server cannot see (one made on the client) gets code `"SCHEMA"`, never reaches the
  handler and raises no AntiCheat flag. One the server has just destroyed usually still arrives, with `Parent = nil`:
  check in the handler that it is still in place.

### Fixed — money lost at a full balance, negative trade removals

- `Economy.Transfer` into a balance that would pass `Economy.MaxBalance` now returns `false` and moves
  nothing. Before, it returned `true`, took the money from the sender and dropped the excess.
- `Raid.Resolve` steals no more than the attacker can hold (`loot` is that amount, possibly 0). Before,
  the defender lost the full loot and what did not fit was destroyed.
- `Trade.RemoveItem` and `Trade.RemoveCurrency` refuse a count below 1 or NaN. Before, a negative count
  raised the offer and NaN removed all of it.

### Fixed — bad counts, full caps and long shields

- `Inventory.Remove` refuses a `count` below 1 or NaN. Before, a negative count added to the stack and
  NaN removed all of it.
- A trade that would take an item or a currency over its cap (`Inventory.MaxItemCount`,
  `Economy.MaxBalance`) is now refused before anything moves (`Confirm` returns "A has no room" or
  "B has no room"). Before, it succeeded and the excess was destroyed.
- New `Item.GetMaxItemCount()`.
- `Level.AddXP` ignores NaN and infinite amounts. Before, it looped forever.
- `Raid.Resolve` no longer replaces a longer shield on the defender with the shorter revenge shield.

### Fixed — guild names, tags and descriptions are filtered

- Guild text was saved and shown without Roblox's text filter, which can get a game limited or taken down.
  `Guild.Create` now refuses a name or tag the filter changes (`"name not allowed"`, `"tag not allowed"`), and
  `Guild.SetDescription` saves the filtered text. Both answer `"text filter unavailable"` when the filter fails.
- Guilds saved before this update are covered: `Guild.GetGuild`, `Guild.GetById`, invites and the `Guild.Get` remote
  filter the saved text again before they return it, and give `"###"` while the filter has no answer. The saved name
  is not changed.
- **What changes for games:** one guild creation and one description per player every 60 seconds
  (`"wait <n> seconds"`; `Config.Social.Guild.TextCooldownSec`), as Roblox asks for player text. `GetGuild` and
  `GetById` may yield, and return a copy.

### Changed — eggs follow Roblox's rules for paid random items

- `Pet.BuyEgg` asks `PolicyService` first. A player who may not buy paid random items gets
  `"not available in your region"` and pays nothing; when Roblox does not answer it is
  `"could not check your region, try again"`. The call can yield the first time for each player.
- **Every egg counts as paid by default**, because Gaxia cannot know whether your game sells Coins for Robux. If Robux
  can never buy the egg's currency: `EConfig.Set("Pets.PaidEggs", false)`, or `paid = false` in `RegisterEgg`.
- The pet panel shows every pet's chance under the Buy button. New `Pet.GetOddsText(eggId, player)`: **put it on a
  sign at every egg in the world** (pets playbook, Step 3).
- New in Loot, for your own chests: `CanBuyPaidRandom(player)`, `GetOdds(tableId, player)`,
  `DescribeOdds(tableId, player, nameOf)`, `IsPaidRandomBlocked(player)`. `Loot.Roll` does not ask the policy.
- `Loot.Roll`: an item listed twice with `Pity` counts one miss per roll (it counted two), and when two pity items are
  due on the same roll the most overdue one drops first. Tables with one pity item behave as before.

### Changed — melee damage in the combat playbook lands when the weapon reaches the target

- `playbooks/game/combat-and-npcs.md`: the Sword and the Zombies dealt their damage as soon as the attack
  started. The server now waits for the wind-up and the swing (`SWING_HIT_AT`, `ATTACK_HIT_AT`), then checks
  the reach again: whoever stepped away, or an attacker who died or put the Sword away, changes the result.
  The Sword plays Roblox's slash and a Zombie turns red before it hits. No package changed.

### Fixed — ragdoll works on Avatar Joint Upgrade characters

- `Ragdoll.Enable` looked only for `Motor6D`. On an Avatar Joint Upgrade rig (`AnimationConstraint` joints;
  Roblox forces it for every R15 game on 2027-02-18) it returned `true` and no joint went limp.
  It now switches off those constraints, except the root joint, and `Disable` switches them back on.
  `Motor6D` rigs behave as before.

### Fixed — a game pass free trial is no longer treated as a purchase

- `Monetization.OnGamePassPurchased` fires only after Roblox confirms a purchase. Before, starting a
  free trial fired it, so a game that gave a permanent reward there gave it for free.
- **Games that sell passes with a free trial:** connect the new `Monetization.OnGamePassTrialStarted` too,
  or the perk does not start until the next join. Give temporary perks only; a trial ends without an event.
- New `Monetization.HasPurchasedGamePass(player, passId)`: check it before a permanent reward.
- `Monetization.OwnsGamePass` still means "can use the pass now". It now caches only purchases: for
  everyone else each call asks Roblox again (it yields), so a finished trial is seen.
- In Studio a test purchase is never recorded by Roblox, so there the finished prompt counts as a purchase.

### Removed — Maid and Janitor

- **Breaking for games that still use them:** `Gaxia.Maid` and `Gaxia.Janitor` are gone, with their packages
  (`Maid`, `Janitor`), the files `Shared/Maid.lua` and `Shared/Janitor/`, and their API pages. Both were
  deprecated in favour of `Trove` (always installed); the framework itself no longer used either. After this
  update, `Gaxia.Maid` and `Gaxia.Janitor` are `nil` and `require(...__GaxPkgs.Shared.Maid)` errors.
- Move game code to `Gaxia.Trove`: `Maid.new` / `Janitor.new` → `Trove.new`; `maid:GiveTask(x)` /
  `jan:Add(x)` → `trove:Add(x)`; `maid:GiveTask(sig:Connect(fn))` → `trove:Connect(sig, fn)`;
  `maid:GiveBindToRenderStep(name, prio, fn)` → `trove:BindToRenderStep(name, prio, fn)`;
  `maid:DoCleaning()` / `jan:Cleanup()` → `trove:Clean()`; `:Destroy()` → `trove:Destroy()`. Janitor's named
  indexes have no Trove equivalent: keep the object in a variable and call `trove:Remove(obj)`. Trove does not
  clean in LIFO order (MANUAL §5.2).
- Games get this change only after the Gaxia bundle of gaxia-rbx-tools is rebuilt and installed.

### Removed — ComponentLegacy

- **Breaking for games that still use it:** `Gaxia.ComponentLegacy` is gone, with its package (`ComponentLegacy`),
  the file `Shared/ComponentLegacy.lua` and its API page. It was deprecated in favour of `Gaxia.Component`
  (sleitnick/Component); nothing in the framework used it. After this update `Gaxia.ComponentLegacy` is `nil`.
- Move game code to `Gaxia.Component`: a `ComponentLegacy.Bind(tag, { Added, Removed })` becomes
  `Component.new({ Tag = tag })` with the `Added` work in `:Start()` and the `Removed` work in `:Stop()`; the
  instance is `self.Instance` and per-instance state goes on `self`. See playbooks/api/Component.md.
- Games get this change only after the Gaxia bundle of gaxia-rbx-tools is rebuilt and installed.

### Added — camera rig, `Pointer`, and Placement areas, zones, Move and a client side

- New package `Pointer` (`Gaxia.Pointer`, client): `Tap`, `DragStart`, `Drag`, `DragEnd`, `Zoom` (wheel and pinch) and
  `Hover`, the same for mouse and touch. A press the UI took starts nothing. Grabbers (`AddGrabber`, `Claim`) let game
  code own a press, so the camera does not pan while a building is dragged. Settings: `Pointer.Configure({ DragPixels,
  TapSeconds, WheelStep })` on the client (defaults 10, 0.3, 0.1); there is no server Config for them.
- `Gaxia.Camera` has a fixed-angle camera rig: `StartRig`, `StopRig`, `Pan`, `SetFocus`, `SetZoom`, `RigChanged`. Fixed
  pitch and yaw, pan bounds, zoom limits, `ViewWidth` (the same world width on phones and tablets) and smoothing. With
  `Pointer` installed it pans on drags nobody owns and zooms on pinch and wheel. `Shake` works on top of it.
- `GaxiaServer.Placement`: named areas per player (`AssignArea`, `RemoveArea`, `GetAreas`), each with its own corner
  CFrame and yaw, size, cell size and zones. `DefineObject` takes optional `Areas` and `Zones`. `Move` keeps the id and
  fires the new `OnMove`. `CanPlace` and `Place` take optional trailing `rot`, `area` (default `"Main"`) and, for
  `CanPlace`, `ignoreId`. Saved records without an area read as `"Main"`.
- `RemoveArea` hides that area's placements (`OnRemove` with reason `"area"`) and keeps them saved. `AssignArea` fires
  `OnPlace` for the saved placements of the area once the player's `Rebuild` has run this session, or when
  `RemoveArea` took that name away this session (an island sold last session and bought again after `Rebuild` gets
  its buildings back). Before the player's first `Rebuild` it fires nothing: call `Rebuild` once after the areas are
  assigned and the player's data is loaded. Calls on a player who left change nothing.
- Shared rules `Gaxia.PlacementRules` (server and client), a client view `Gaxia.Placement` (`GetAreas`,
  `GetPlacements`, `CanPlace`, `Changed`) and a green/red ghost `Gaxia.Placement.Ghost` that follows the pointer and
  checks the same rules as the server. The `Placement` package now also installs `Pointer`.
- Known limits: one ghost at a time (every ghost uses the `PlacementGhost` grabber); a `Model` ghost's pivot should sit
  at its base.
- New playbook `game/top-down-camera-and-building`; MANUAL §8.38 and §8.38.1.

### Changed — Placement behaviour that old games may notice

- `CanPlace` and `Place` refuse an object id that was never passed to `DefineObject` (`"unknown object"`). Before, it
  was allowed as 1×1. Define every object.
- With no plot or area, the reason is `"no area"` (before: `"no plot assigned"`). Update code that compares the text.
- `OnRemove` gets a third argument, `"removed"` or `"area"`. Handlers that ignore it keep working.
- `Rebuild` before `AssignPlot` / `AssignArea` now replays nothing: it replays only placements in assigned areas.
  Call `AssignPlot` first, then `Rebuild`.
- `Rebuild` also rewrites the player's client view (the `Placement_<UserId>` state container). Every call still fires
  `OnPlace` for every visible placement: clear old models first or skip ids you already spawned.
- A rotation other than 0, 90, 180 or 270 is refused with `"bad rotation"`.
- A cell that is not a whole number (or is NaN) is refused with `"out of bounds"`.
- `AssignArea` after the player's `Rebuild` fires `OnPlace` for that area's saved placements (see Added). A game that
  calls `Rebuild`, then `AssignArea`, then `Rebuild` again gets `OnPlace` twice for the new area's placements.

### Added — `Jecs` (entity component system)

- New package `Jecs`: `Gaxia.Jecs` is [jecs](https://github.com/Ukendio/jecs) **v1.0.15** (MIT), a fast entity
  component system for games that update many things every frame (for example enemies in a wave). It works on
  server and client and needs no other package.
- The file `Shared/Jecs.luau` is the upstream `src/jecs.luau` unchanged. Updating jecs means replacing that one
  file; jecs has changed its API between versions before, so read its changelog first.
- Gaxia adds nothing on top: no enemy service and no replication of entities. Use jecs' own API
  (`Gaxia.Jecs.world()`, `world:component()`, `world:entity()`, `world:set`, `world:get`, `world:query`).
- Framework checks: `luau-lsp analyze` of `src` now also passes `--ignore="**/Jecs.luau"` (the framework playbooks
  show it) and selene and stylua skip the file, as for the vendored ProfileService: upstream code is not type-checked here.

### Changed — `Input` runs on the Input Action System

- `Gaxia.Input` binds keys with Roblox's Input Action System instead of `ContextActionService`: each bound
  name is a Bool `InputAction` with one `InputBinding` per key, in one `InputContext` named `GaxiaInput` under
  the local player. The API (`Bind`, `Unbind`, `Rebind`, `IsHeld`, `GetBindings`, `OnAction`) is unchanged.
- `Enum.UserInputType.MouseButton1/2/3` keys bind as `Enum.KeyCode.MouseLeftButton/RightButton/MiddleButton`
  and `Enum.UserInputType.Touch` as `Enum.KeyCode.TouchPosition`; `GetBindings` still returns the keys as given.
  Any other `UserInputType` (such as `Keyboard`) cannot be bound: `Bind` warns and skips that key.
- An action with several keys sends one `"Begin"` when the first key goes down and one `"End"` when the last
  one comes up. With `ContextActionService` each key sent its own `Begin` / `End`.
- Unchanged: a press made while typing in a TextBox or in the chat bar is ignored; `Unbind`, and `Bind` /
  `Rebind` of a held action, send its `"End"` first.

### Fixed — `check-architecture` on Windows

- On Windows the checker skipped every Lib/AntiCheat rule (R6, R7, the `--complete` R9 check) and its
  allow-lists, because it matched `/Lib/` against `\`-separated paths. It now normalizes repo paths to `/`, so a
  local run gives the same result as CI (a `--complete` run no longer reports ~55 false R9 violations).

### Removed — the `RemoteRate` anti-cheat detector

- `AntiCheat/RemoteRateLimiter` and `GaxiaServer.AntiCheat.RemoteRate.Wrap` are gone, with the
  `Config.AntiCheat.RemoteRate` section. The detector only journaled fast fires of raw remotes under
  `ReplicatedStorage.Events`, and could not stop them. Every client-to-server remote of Gaxia goes through
  `Net`, which rate-limits before the handler and flags `RemoteRate:<remote>`; outbound remotes are watched by
  `RemoteTrap`. A game with its own raw remote: move it to `Net`.

### Added — Round

- New package `Round` (`GaxiaServer.Round`): `Round.new{ name, phases }` creates a round of ordered phases with
  a length, an early end (`endWhen`) and loops that count waves (`nextPhase`, `nextWave`). A server runs any
  number of rounds at once, each on its own clock. `onExit` and `PhaseChanged` say why a phase ended
  (`"time"`, `"done"`, `"skipped"`, `"error"`, `"end"`); an error in a phase moves the round on. `round.trove`
  is cleaned when the phase ends, `round.roundTrove` when the round ends, and the `phase` handle `onEnter` gets
  does nothing once its phase is over, so late callbacks cannot move a later phase on.
- Rounds have players (`players`, `AddPlayer`, `RemovePlayer`); a player who leaves the server is removed from
  every round, and a round with no players left ends `"empty"` unless `endWhenEmpty = false`.
- Clients read rounds with `Gaxia.Round`: `Watch(name)` and `Mine()` return views with `Get()`, `TimeLeft()`,
  `Changed` and `Ended`. Each round is the state container `Round_<name>`, written only when a phase, wave,
  player list or freeze changes, never every second.
- Studio tools: `Round.Debug.Skip`, `GoTo`, `Freeze` and `SetLengths`, and `/round skip|goto|freeze|unfreeze`
  when `Admin` is installed. They do nothing in a live server.
- Playbook `game/rounds-and-teams` now runs its loop on the `Round` package: one server-wide round
  (`Waiting → Intermission → Round → Results`). Players see the same phases, countdown, teams, score and reward;
  the HUD counts down from `Gaxia.Round.Watch("Match")`, and `RoundInfo` keeps only `Status` (no `Phase` or
  `TimeLeft` keys any more). New playbook `game/waves-per-plot`: one round per player's plot,
  `Build → Wave → Rest`, a HUD from `Gaxia.Round.Mine()`. MANUAL §8.54.

### Changed — Net sends buffers (smaller and faster)

- Net messages travel as buffers (new `Shared/NetCodec`, a Core module) instead of obfuscated tables.
  Measured in Lune, for example: an effect broadcast 333 → 52 bytes (estimated for the old format),
  encode 19.6 → 1.7 µs.
- Client → server messages stay masked with the per-player key and keep their nonce; every gateway check
  is unchanged. Server → client messages are not masked (the client holds the key anyway), are encoded
  once per `FireAllClients` / `FireOtherClients` call, and a player's messages of one frame go out in one
  remote call, in order, at Heartbeat. A game's own remotes fired in the same frame can arrive before them.
  A message that carries a Roblox value (Instance, CFrame, …) goes out at once with what is queued before
  it, so an Instance the client already has still arrives when the server destroys it later in the frame
  (checked in Studio). An Instance created and destroyed in the same frame arrives as nil, as with any
  RemoteEvent. An Instance the client cannot see arrives as nil without losing the other arguments (the old
  format dropped the whole message). Before an invoke answers, the messages its
  handler fired to that player are sent, so the client's handlers still run before `Invoke` returns.
- `Net.DeclareEvent(name, { unreliable = true })` sends that event through an UnreliableRemoteEvent
  (may be dropped or reordered; a message over about 900 bytes, counting the Roblox values it carries,
  goes reliably).
- `Net.OnClient` no longer waits for the session handshake, and messages that arrive before it is called
  are delivered to it (the latest 64 per remote).
- `Net.Client.Fire` / `Invoke` make short request ids (a random prefix per Luau VM plus a counter) instead
  of GUIDs.
- **Server and clients must run the same Gaxia version**: the old and new formats do not read each other.
- `Gaxia.RemoteObfuscator` is no longer used by Net. It stays for now and will be removed later.

### Fixed — client modules

- The client boot no longer warns `Failed to require 'UI.PetController': thread is not yieldable` and
  `UI.PetController unavailable`. `Gaxia.UI.PetController` waited for the server while it was loading;
  it now subscribes to its remotes on their own threads.
- `Gaxia.UI.RebindMenu`: a gamepad input without a button is ignored again. Roblox renamed
  `Enum.KeyCode.Unknown` to `None`, so the menu bound it as a key.

### Fixed — receipts, AI.Follow, pooled sounds

- `Monetization`: a developer product receipt answers `PurchaseGranted` only once the player's data, with the
  PurchaseId, is saved. Before, a server crash or a DataStore outage right after the purchase could lose a
  paid item. The reward and `OnPurchase` still come at once. A game that calls `HandleReceipt` from its own
  router: it now yields until the save lands.
- The same receipt arriving again while its grant still yields no longer runs the grant twice.
- `AI.Follow` computes a new path every `Interval` while the model walks, if the target moved; it used to
  finish the old path first. Within `StopDistance` it now stops and fires `OnReached`, instead of walking on
  to the target.
- `Gaxia.Sound`: a reused Sound no longer keeps `SoundGroup`, roll-off, `Parent` or other properties from its
  last use, and a Sound destroyed with its part is not reused. `PlayMusic` soon after `StopAll` is no longer
  silenced by the fade-out of the track before it.

### Added — `Data.SaveAndWait(player, isSaved)`

- Saves and yields until the data in the DataStore passes `isSaved(savedData)`; false when the player left
  and the last save failed.
- Harness: `harness.dataStore("fail" | "ok")` starts and ends a DataStore outage in a scenario.

### Changed — tools

- Rojo 7.8.1, StyLua 2.7.0, selene 0.33.0 and Lune 0.11.2 (`rokit.toml`, `aftman.toml`; CI uses the same
  Rojo and Lune). Run `rokit install`. The Rojo Studio plugin protocol is unchanged (5).
- The headless harness runs each ModuleScript on its own thread, like Roblox: a module that waits while it
  loads inside an `__index` metamethod now fails with `thread is not yieldable`. It also accepts
  `Enum.KeyCode.Unknown`, and its tracebacks hide its own files on Windows.

### Fixed — bugs found while comparing with other libraries

- `Party` matchmaking: the shared pool is keyed by server and party. Every server has a `party_1`, so a
  party could replace or remove another server's in the queue. Pool entries have a new field `jobId`:
  in `PollMatch` / `OnMatchFound`, `partyId` names a party only together with it. The pool has a new
  name, so servers of the old and the new version do not match with each other during an update.
- `Party.PollMatch` matches only parties queued for the same place (`QueueForMatch`'s `placeId`): it
  used to mix them and send everyone to the place of the last party it picked.
- `Party.PollMatch` fills a match with exactly `neededPlayers`: it used to add parties until the total
  reached it, so 3 + 2 players could fill a 4-player match. It takes the oldest parties that can make an
  exact match; a party that would overfill it keeps waiting.
- `Party.PollMatch` claims the parties of a match, then marks them taken (both atomic) before it removes
  them, so two servers polling at once never put one party in two matches. When a claim fails it takes
  nothing and returns nil; the next poll tries again. A claim left by a server that died runs out after
  30 s. A party that was taken stays out of matches until its queue time ends, even when removing it
  failed. `QueueForMatch` keeps such a claim when a party is queued again, and returns
  `false, "MemoryStore failed"` when it cannot write the entry safely. A party that changed while a
  poll was taking it is not matched with its old players. A party's time in the pool no longer grows
  when a poll claims and releases it.
- `Party.PollMatch` reserves the server before it removes the parties. When `ReserveServer` fails on a
  live server it warns (once a minute per match type), keeps the parties queued, lets them wait 10 s so
  other parties can match, and returns nil (it used to return a match with no access code, and the
  parties were gone from the pool). A party that changed while the server was being reserved is put
  back instead of matched. In Studio, where reserving always fails, the
  match still forms without an access code, as before.
- `Party.Unqueue` marks the party as out of the queue (no poll takes it after that) and returns
  `(true)` when the party is in no match, or `(false, "being matched")` when a `PollMatch` had already
  taken it: that match forms, or if it falls apart the party is out of the queue too. A party never
  leaves the queue and joins a match at the same time. `QueueForMatch` puts it back. The marked entry
  goes to the back of the pool and disappears after 30 s, so cancelled parties never hide queued ones.
- `Memory.MapUpdate(mapName, key, transform, ttl)`: changes one sorted-map entry atomically. When the
  real store fails it returns false and writes no local copy, also during the 60 s after another call
  failed. An entry this server kept during an outage is changed in place.
- `Party` invites carry the server's `jobId` too. An invite queued on another server is still announced
  (`OnInvite`) but cannot be accepted here: before, the player could join this server's party with the
  same id (strangers), and it could replace a real invite from this server.
- `Guard.array` rejects a table with any other key than 1..n. Such values used to pass unchecked.
- `State.SetTable` / `Serializer` keep tables that JSON cannot hold: number keys such as a UserId, list
  items mixed with named keys, and lists with gaps. An entry whose key cannot be stored (an Instance, an
  EnumItem) is left out with a warning. Other tables are stored as before. If you save
  `Serializer` output, a server on an older version reads such a table as `{ __t = "Map", ... }`.
- `AI.MoveTo` returns false, and `OnReached` does not fire, when the model gets stuck (Roblox's 8 s
  timeout, with no progress). It used to walk on and report that it arrived.
- `UI.Motion`: an interrupted `FadeOut` no longer hides the GUI; `SlideIn` and `Shake` called again
  mid-way end at the GUI's own position.
- `Component`: the fixes of sleitnick/component 2.4.10, one of them a memory leak (an instance that
  `ShouldConstruct` refused was never released).
- `Promise.retry` / `retryWithDelay` also retry a callback that throws.

### Added — anti-cheat tests (`node tools/run-game.mjs --self-test`)

- `zd-net-fuzz`: 10,000 seeded malformed, replayed or schema-invalid requests; none reaches a handler.
- `ze-net-load`: spamming one RPC, rotating RPCs, filling a slow RPC and leaving mid-request.
- `zf-anticheat-evidence`: with enforcement on, forged client reports, rapid clicks, an authorised teleport
  and a respawn punish nobody.
- `zc-client-modules-load`: every client module loads through the Gaxia loader without waiting.

### Changed — the package roots are `__GaxPkgs` and `__GaxPkgs_Server`

- `ReplicatedStorage.Gaxia_Packages` is now `ReplicatedStorage.__GaxPkgs`, and
  `ServerStorage.Gaxia_Packages_Server` is now `ServerStorage.__GaxPkgs_Server` (the source folders
  and the CollectionService tag too). Require them as `require(ReplicatedStorage.__GaxPkgs)` and
  `require(ServerStorage.__GaxPkgs_Server)`. The bootstraps keep their names.
- Migrating a place: install the new roots, delete the old `Gaxia_Packages` / `Gaxia_Packages_Server`,
  and change the game's require lines (search its scripts for `Gaxia_Packages`).

### Added — headless harness (`tools/run-game.mjs`)

Boots the framework and a game's scripts in Lune, with no Studio, and reports every
error, hang and `warn` with the file to edit. Docs: `tools/harness/README.md`.

- `node tools/run-game.mjs` boots the full framework. `--game <dir>` adds game scripts
  laid out like the Explorer (Rojo file names); `--packages Data,Economy` boots only those
  packages (+ their dependencies); `--build <dir>` boots a `packages.mjs build --out` tree.
- Options: `--players N`, `--seconds S`, `--scenario steps.lua`, `--quiet`, `--json`,
  `--no-studio`, `--datastore ok|fail|studio-off`, `--memorystore ok|fail` (every
  MemoryStore call errors), `--http`, `--signals deferred|immediate`, `--bare`.
- Exit code: `0` clean, `1` game errors / hangs / `GAME LAYOUT` (some `--game` code did not
  run), `2` harness or scenario error.
- `node tools/run-game.mjs --self-test` proves the harness catches the bugs it should
  (for example `w-chat-command-once`). `node tools/check-playbooks.mjs --run` runs every
  playbook's scripts in it and clicks their buttons.
- Scenario helpers: `harness.join(name, userId?)` (a given UserId, for a rejoin),
  `leave`, `advance`, `runServer` / `runClient`, `buttons` / `clickAll` / `clickButton`,
  `chat`, `fireServer` / `invokeServer`, `autoBuy` / `purchase`,
  `touch(part, hitPart, endAfter?)`, `touchEnded`, `touchWith(player, part, endAfter?, limb?)`
  (no physics: parts touch only when a scenario says so; nothing fires outside the
  Workspace, with `CanTouch = false`, or between two `Anchored` parts, since Roblox needs
  one of them to be simulated), `activateTool(player, toolName)` and `prompt(player, prompt)`
  (fires `ProximityPrompt.Triggered(player)` on the server and the player's client, and
  `ProximityPromptService.PromptTriggered`, after `HoldDuration`; nothing for a prompt with
  `Enabled = false`, outside the Workspace, or not in a BasePart, Attachment or Model).
  `Tool:Activate()` / `Deactivate()` fire `Activated` / `Deactivated` while the tool is
  equipped, like Roblox.
- `Humanoid:TakeDamage` is skipped while the character has a ForceField of any name (Roblox
  checks the class), not when it has some other child named `ForceField`.
- **Behaviour change:** notes at the top of a `--game` folder (`PACKAGES.txt`,
  `README.md`, `*.json`, `*.txt`) are ignored. Only a `.lua` / `.luau` file there is a
  `GAME LAYOUT` failure.

### Added — playbooks

- Seven game playbooks, each with an `AGENTS.md` router row:
  [combat-and-npcs](playbooks/game/combat-and-npcs.md),
  [npc-dialog-and-cutscenes](playbooks/game/npc-dialog-and-cutscenes.md),
  [obby-checkpoints](playbooks/game/obby-checkpoints.md),
  [rounds-and-teams](playbooks/game/rounds-and-teams.md),
  [simulator-extras](playbooks/game/simulator-extras.md),
  [translation](playbooks/game/translation.md) and [tycoon](playbooks/game/tycoon.md).
- The Obby and Fighting rows of `start/01-install-packages` now list what
  obby-checkpoints and combat-and-npcs need (`Monetization`; `Economy`, `Tool`, `Cooldown`).

### Fixed — playbooks

- simulator-extras, Robux boost: the grant cut paid time at `BoostMaxMinutes`, so a player
  at the cap paid Robux for nothing. The Robux window now opens only when the boost fits
  under the cap (the same rule as the Coins boost), and the grant adds the full minutes.
- obby-checkpoints: the anti-exploit check was a sphere (+10 studs) that reached the next
  checkpoint from the respawn point, so a faked touch + reset finished the obby with no
  jumps. It now checks that the body is over the checkpoint's top.
- admin-and-chat-commands: unpublished, Admin keeps roles in memory (a `STAFF` role works
  until the server closes); "Permission denied." means no role, not "Admin did not start".
- translation: reuse `ReplicatedStorage.GameShared` instead of making a second one.

### Fixed — chat commands ran once per player (chat-dispatch)
- **A chat command runs once per typed message.** `ChatCommandSystem` ran the command
  from `TextChannel.ShouldDeliverCallback`, which Roblox calls once per recipient, so with
  N players in the channel a command ran N times (`/givecoins Bob 10` gave 10 × N, the
  reply showed N times). Only the first call for a `TextChatMessage.MessageId` runs the
  command now; every call still hides the command line from all players. Legacy chat and
  the F2 panel were not affected. The admin-and-chat-commands playbook no longer needs its
  `isRepeat` guard, and the troubleshooting row for this bug is gone. The harness
  self-test (`w-chat-command-once`) catches it: 3 players, 2 messages, 2 runs.

### Fixed — hardening (ui-root)
- **`PlayerGui.Gaxia_UI` is created on demand.** `UIController.GetActiveScreen` / `HUD` /
  `Overlays` now find or create the ScreenGui (ResetOnSpawn off, with the `HUD` and
  `Overlays` folders) in one place, so `NotificationService`, `MenuController`,
  `HUDController`, `HealthBarController`, `InventoryController` and the pet panel draw
  without the game making it first. Before, they waited 5 s and showed nothing. A
  `Gaxia_UI` made in StarterGui is still reused (it waits up to 5 s for Roblox's copy) and
  gets any missing folder. With no character yet (CharacterAutoLoads off, slow spawn) Gaxia
  draws into a stand-in `Gaxia_UI` and, when Roblox's copy arrives, moves its content into
  that copy and removes the stand-in, so PlayerGui never holds two. The pets, ui, show-values-on-screen and troubleshooting
  playbooks no longer create `Gaxia_UI` themselves.
- **`Toast.ShowAction`** (new): a toast with Accept / Decline buttons (`AcceptText`,
  `DeclineText`, `OnAccept`, `OnDecline`, `Duration` default 15 s). At most one callback
  runs; a timeout or `Toast.Clear` declines, unless `DeclineOnTimeout = false` (then the
  toast just goes away and neither callback runs).
- **`UI.InviteToast` works:** friend requests, guild and party invites show an action toast
  whose buttons answer the service. Only a Decline click declines: an ignored toast goes
  away after 30 s without answering, so the invite stays open on the server and
  `/accept`, `/partyjoin`, `/guildjoin` keep working until it expires there. Behaviour change: requiring it no longer blocks up to
  ~60 s waiting for the remotes (each service is wired on its own thread), so
  `Gaxia.UI.InviteToast` now loads through the loader too, also when Friend / Guild /
  Party are not installed.
- **`Components.Slider`** keeps its UserInputService connections in a Trove that is cleaned
  when the slider (or a parent) is destroyed; the handle has a new `Destroy()`.
- **`Responsive`:** `Apply` disconnects its viewport / camera listeners when the gui or its
  UIScale is destroyed, follows a new `CurrentCamera`, and no longer stacks listeners when
  called twice. Behaviour change: on touch screens the scale from `Apply` is at least
  0.75 (was 0.5) so buttons stay tappable; `ComputeScale(viewport, ref?, touch?)` takes
  the new optional `touch` flag and `GetScale()` (new) applies it for this device.
- **`MenuTemplate`** is centred (AnchorPoint 0.5, 0.5 at Position 0.5, 0.5), so
  `MenuController` menus and the pet panel open in the middle instead of the top-left.

### Fixed — hardening (economy-econfig)
- **Behaviour change — Economy rejects instead of clamping.** `Economy.Add`, `Spend` and
  `Transfer` accept only a whole number from 1 to `Economy.MaxTransaction`. A fraction,
  NaN, `math.huge`, 0, a negative amount or an amount above the limit now returns `false`
  and changes nothing (before: fractions were rounded down and big amounts were cut to the
  limit, so `Spend(player, "Coins", 2000000)` took only 1,000,000 and returned `true`).
  `Economy.Set` accepts a whole number from 0 to `Economy.MaxBalance` (before: clamped).
  The balance itself still stops at `MaxBalance` on `Add`.
- Economy no longer fails silently: every refused call warns once per call site and
  reason, with the reason, the expected signature and the calling script line, e.g.
  `Economy.Add(player, 100, "Coins")` → `[Economy] Add refused: currency must be a
  non-empty string, got number 100 (are currency and amount swapped?). Expected
  Economy.Add(player: Player, currency: string, amount: number): boolean`. A
  non-Player `player` is refused the same way.
- Economy refuses (with a warning) a currency whose saved value is not a number
  (`Inventory`, `Pets`, …) instead of overwriting that data with a number; `Get` returns 0.
- A saved balance that is NaN or ±inf (corrupt, e.g. from bad game math through
  `Data.Set`) is not treated as "not a currency": `Economy.Set` overwrites it (the
  `OnTransaction` delta counts it as 0) and warns that it repaired it, so the profile can
  save again. `Get` returns 0 and `Add` / `Spend` refuse it, each with a warning that says
  to repair it with `Economy.Set`.
- Added `Economy.GetMaxTransaction()` and `Economy.GetMaxBalance()`. Idle offline
  earnings and Raid loot are capped at `GetMaxTransaction()` before they are paid, so
  they keep paying the limit (as the old clamp did) instead of being refused.
- Quest and Achievement currency rewards (every currency, with or without the Pet
  package) are rounded down and capped at `GetMaxTransaction()` before they are paid, as
  the old clamp did: a 10.5 reward pays 10 and a 2,000,000 reward pays 1,000,000 instead
  of nothing. `Quest.Register` / `Achievement.Register` warn once when a reward amount is
  not a whole number from 1 to the limit, so the problem shows at boot. A Trade offering more than the limit of one
  currency now fails and rolls back (before: only the limit moved).
- An invalid `Economy.MaxTransaction` / `MaxBalance` (not a finite number above 0) falls
  back to the default instead of making every call error.
- **Behaviour change — `EConfig.Get` type-checks overrides.** An override whose type
  differs from the default's (`"5000000"` or `true` for a number setting) is ignored with a
  warning (once per key and value) and the default is returned. Before, it was returned
  as is (`/flag set Economy.MaxTransaction` with no value made every `Add` / `Spend`
  error). `EConfig.Enabled` therefore uses its default for a non-boolean override. A nil
  default still returns any override.

### Fixed — hardening (net-guard)
- **`Net.OnInvoke` handler errors no longer reach the client.** The handler runs in
  `xpcall`; an error is printed red in the server's Output (the error and its line
  first, then the handler's stack, then `(error in the Net.OnInvoke('X') handler; the
  client got nil)`) and the client's `Net.InvokeServer` returns `nil` instead of raising
  the server's error. Clients already treat `nil` as "rejected".
- **Validators that error reject the request.** A `validators` function that errors on
  what a client sent (for example indexing a number) drops the request and warns
  `[NetService] validator N of remote 'X' errored (request rejected)` (at most once per
  10 s per remote), instead of erroring inside the remote handler. No AntiCheat flag.
- **Added `Net.DeclareEvent(name, opts?)`** (server): creates a RemoteEvent that only the
  server fires, so clients can `Net.OnClient` it at once. Client `FireServer` calls on it
  are drained (rate-limited by `opts`), so they never queue up. A later `Net.OnServer` on
  the same name takes over. Replace `Net.OnServer("X", function() end)` stubs with
  `Net.DeclareEvent("X")` (the playbooks now do).
- **`Net.OnClient` waits for a remote the server has not created yet** instead of
  erroring after 10 s: after 5 s it warns once, `[NetService] Net.OnClient('X') is still
  waiting: … The server must declare it …`, and connects as soon as the server creates
  the remote. (It still yields the calling script until then, as before.)
  `FireServer` / `InvokeServer` keep their 10 s limit.
- **Duplicate registrations warn:** a second `Net.OnServer` (both handlers run) or
  `Net.OnInvoke` (the new one replaces the old) for the same name prints
  `[NetService] Net.OnServer('X') registered twice …`.
- **Behaviour change — `RemoteOpts.validationSeverity`** (`"soft"` | `"hard"`, default
  `"soft"`): the severity of the `RemoteValidation:X` AntiCheat flag when a validator
  rejects. Before, a failed validator was always a **hard** flag (escalation at once);
  now it is soft by default (counted toward the threshold ladder). This also applies to
  the framework's own validated remotes (Pets). Pass `validationSeverity = "hard"` to keep
  the old behaviour.
- **Behaviour change — Guard numeric checks reject NaN and ±inf.** `Guard.number` and
  `Guard.numberRange` (even with `math.huge` bounds) now reject NaN and ±inf, like
  `Guard.integer` already did. Before, `Guard.number` accepted both and `numberRange`
  accepted NaN.

### Fixed — hardening (liveops-quest-inventory)
- **DailyReward:** `Claim` returns `nil, "data not loaded"` while the player's data is not
  loaded (it used to hand out the reward without saving it, so it could be claimed again).
  `CanClaim` is `false` until the data loads.
- **Mail:** `Send` now returns `(string?, string?)`: `nil, "data not loaded"` when the
  recipient's data is not loaded (the mail used to be dropped while `Send` still returned an
  id), and nothing is stored or fired. **Behaviour change:** check the result before
  remembering a gift as sent. When the inbox is over `Mail.MaxMail`, finished mail (claimed,
  expired, or read with no attachments) is trimmed first, then the oldest, so an unclaimed
  gift outlives newer read text-only mail; the new mail is never trimmed (it could be when several
  mails were sent in the same second), so `OnReceive`'s mail is never nil.
- **Inventory:** every per-player call checks the player's data is loaded. `Add` now returns
  `(string?, string?)`: `nil, "data not loaded"` before the data loads (it used to return an
  id, fire `OnAdd` and lose the item). `Equip` returns `false, "data not loaded"`;
  `Remove`/`Unequip` return `false`; reads return nil / empty.
- **Quest:** `Track` iterates a snapshot of the active quests, so an `OnQuestComplete`
  handler that starts, restarts or abandons a quest no longer errors (`invalid key to
  'next'`) or skips/repeats quests; a quest started during a `Track` gets no progress from
  that event. Finished quests are saved in the player's data (`QuestsCompleted`, times
  completed per quest id); new `Quest.GetCompletedCount(player, questId)`.
  **Migration:** `QuestsCompleted` starts empty for every existing save: quests finished
  before this version are not in it, so `IsComplete` is `false` and `GetCompletedCount` is
  `0` for them. A game that kept its own record (the old progression playbook's
  `QuestsDone = { [questId] = true }`) must keep reading it, e.g.
  `Quest.IsComplete(player, id) or QuestsDone[id] == true` (the progression playbook does),
  or a live game restarts finished quests and pays their reward again.
  **Behaviour change:** `Quest.IsComplete` is `true` only for a quest the player finished
  (and that is not active again); it used to be `true` for every inactive quest, also one
  never started. `OnQuestComplete` gets a 4th argument `paid: number`, the currency amount
  actually added (pet bonus and balance cap included; 0 when none); its type is now
  `Signal<Player, string, QuestReward, number>` (3-parameter handlers keep working).
- **Leaderboard:** `Update` stores whole numbers (rounds down; it used to fail on a
  fraction) and returns `false` with a warning for NaN / infinity; `OnUpdate` carries the
  stored value. `GetTop`'s count (and `Leaderboard.DefaultTopN`) is clamped to 1..100 (more
  than 100 used to fail and return an empty list).
- Playbooks `live-ops`, `progression` and `items-and-inventory` updated (the progression
  example uses `Quest.IsComplete` instead of its own `QuestsDone` field).

### Fixed — hardening (data)
- **`Data.SetDefaults(defaults)` (new):** game code lists default values for its own saved
  fields once, at the top of a Script. They are deep-merged into the template and reconciled
  into every profile on load (after `DEFAULT_PROFILE`, before migrations), so `Data.WaitFor`
  and `Data.OnLoaded` already see them; each player gets their own copy of the tables. Values
  must be saveable (string keys only, or a list 1..n; mixed tables are refused); a list
  default is copied only when the field is missing and never merged into a saved list;
  built-in fields (`Coins`, `Level`, `Settings.Music`, …) and `__` names are refused with a
  warning. A call after a profile loaded warns and fills the players already loaded.
  `playbooks/game/player-data.md` uses it instead of the per-player `addMissingFields` helper.
- **`Data.WaitFor(player)` default timeout is now 120 s** (was 30 s;
  `Config.Data.WaitForDefaultTimeout`). Slow DataStore loads no longer return `nil` to game
  code that did not pass a timeout. Pass a timeout to wait less.
- **Neutral kick messages.** A failed data load kicks with `Could not load your data. Please
  rejoin.` (was `[DataManager] Could not load profile (another session active).`) and a
  session taken by another server with `Your data was opened on another server. Please
  rejoin.` (was `[DataManager] Profile released.`). The details go to a server warning. An
  error thrown by `LoadProfileAsync` is now caught and kicks the same way (before, the
  player stayed in the game without data).
- **Migrations are atomic.** `Migration.Migrate` runs the steps on a deep copy and commits
  only when every step succeeds; a step that errors (or a missing step) leaves the data
  exactly as it was and the warning names the failing step (`… failed: <error> (data left at
  v1)`). Behaviour change: before, the steps before the failing one were kept (the save moved
  to an in-between version, and a step that errored halfway left half its changes);
  `Migrate` now returns `false` and `OnMigrated` does not fire in that case. Steps still run
  in version order whatever order they were registered in.

### Fixed — hardening (social)
- **Guilds and friend lists now save with real UserIds.** `GuildData.Members` and
  `profile.Social.Friends` / `Blocks` / `PendingOut` were keyed by number UserId; a
  DataStore rejects such sparse number keys, so with real (large) UserIds
  `Guild.Create` failed with `save failed` and an accepted friend made the whole player
  profile fail to save (ProfileService "critical state"). Guild records are now saved
  with string member keys (in memory and in `Guild.GetGuild` / `GetById`, `Members` is
  still keyed by number UserId). **Changed:** `profile.Social` maps are keyed by
  `tostring(userId)` (`FriendService.SocialProfile` type); number keys from older data
  are converted when the profile is read. `Friend.GetList` / `GetBlocks` still return
  number `userId`s.
- **Party: a player who leaves the game leaves their party** (`PlayerRemoving` →
  `Party.Leave`): the next member becomes leader and an empty party is removed (it now
  also fires `OnPartyChanged`). Games that call `Party.Leave` themselves on
  `PlayerRemoving` keep working (the second call does nothing).
- **Party: `GetMembers` returns `{ Player }`** (was `{ any }`) and `GetLeader` returns
  `Player?`. **Changed:** `GetMembers` returns a new list each call, so changing it no
  longer changes the party.
- **Friend: accepting or declining a request removes it from the queued
  (cross-server) requests**, so it no longer comes back at the player's next join
  (where it could be accepted again after an unfriend). Blocking a user also removes
  their queued request. New `InviteQueue.Remove(kind, toUserId, match, ttlSec?)`.
- **Guild: every change waits for the player's data.** `Create`, `Invite`,
  `AcceptInvite`, `Kick`, `Promote`, `Demote`, `Transfer`, `Leave`, `Disband`,
  `SetDescription`, `VaultDeposit` and `VaultWithdraw` return `false, "data not loaded"`
  until `Data.IsLoaded(player)`. Before, an early `Create` skipped the "already in a
  guild" check and could leave a guild the player's profile did not point to. Friend
  changes (`SendRequest`, `AcceptRequest`, `DeclineRequest`, `Remove`, `Block`,
  `Unblock`, `SetFavorite`) do the same; `GetList` / `GetBlocks` are empty until then.
- **Guild: a stale guild is cleared at join.** The join-time check that clears
  `profile.Social.GuildId` when the guild no longer exists (disbanded or deleted on
  another server) ran before the player's data loaded, so it never did anything and
  the player was stuck (`Create` / `AcceptInvite`: "already in a guild", `Leave`: "not
  in a guild"). It now waits for the data first.
- **Guild: failure reasons no longer carry a script position** (`"guild full"`, not
  `"…GuildService:510: guild full"`).
- **GuildLock: Studio fallback.** When MemoryStore is unavailable in Studio (place not
  published, or Studio API access off) the lock warns once and uses a single-server
  in-memory lock for the session, instead of every guild change failing with
  `lock busy`. Live servers keep failing closed (`lock busy`).
- **Friend / Guild / Party remotes check their arguments and are rate-limited**
  (`Events/Friend/Action`, `Events/Guild/Action`, `Events/Party/InviteAction`), with the
  rules `Net` applies to its own remotes (RemoteOpts `rate` / `burst` / `validators`): a
  per-player token bucket (`Config.Social.<Friend|Guild|Party>.RemoteRate` = 4 per
  second, `RemoteBurst` = 10) and a check of every envelope field. A refused request
  returns `false, "rate limited"` / `false, "bad request"` / `false, "unknown action"`.
  Before, a string userId errored inside the Friend and Party handlers, and NaN or
  fractional vault counts reached `Guild.VaultDeposit` / `VaultWithdraw`. The public
  functions check their arguments too: a userId must be a whole number (`"invalid
  target"`), vault counts a whole number of 1 or more (`"bad count"`).

### Fixed — hardening (monetization-shop)
- **`Monetization.OwnsGamePass`** no longer caches a failed Roblox check: when
  `UserOwnsGamePassAsync` errors it returns `false` and asks Roblox again on the next
  call (it used to answer `false` until the player rejoined). A real "not owned" is still
  cached for the session. The doc comment now says so.
- **Game passes bought in this server count at once.** Monetization listens to
  `MarketplaceService.PromptGamePassPurchaseFinished`; when `wasPurchased` is true it marks
  the pass as owned (`OwnsGamePass` returns `true`) and fires the new signal
  **`Monetization.OnGamePassPurchased(player, gamePassId)`**. A `Shop` item with
  `gamePassReq` can be bought right after the pass. playbooks/game/robux-purchases.md uses
  the signal instead of connecting `PromptGamePassPurchaseFinished` itself.
- **`ProcessedReceipts` is bounded.** Each player keeps the last 100 granted PurchaseIds
  (oldest dropped first) instead of every purchase forever. Behaviour change: the values are
  now an order number (`1, 2, 3 …`) instead of `true`; old `true` records still block a
  re-grant and are the first to be dropped. A receipt older than the last 100 grants is
  no longer recognised (Roblox only re-sends receipts that were never acknowledged).
- **`Shop.RegisterItem(id, def)`** takes a `Shop.ShopItemDef`: `def.id` is optional (the
  `id` argument is always used), and `def.grant` is optional for a `devProductId` item
  (Monetization's `RegisterProduct` grants it). A coin item without `grant` still errors.
  `Shop.Get` / `GetCatalog` still return a `ShopItem` with `id` and `grant` set.
- **`Shop.Purchase`** returns `false, "not_loaded"` (new `PurchaseFailure` value) while the
  buyer's data is not loaded, and checks or spends nothing. Behaviour change: it used to
  answer `insufficient_funds` (or `level_too_low`) for a player whose data was loading;
  a Robux item (`devProductId`) also no longer opens the purchase prompt, and a free item
  (cost 0 / nil) no longer runs its `grant`, until the buyer's data is loaded.
  playbooks/game/shop.md maps the new reason to a message.
### Fixed — hardening (infra-misc)
- **Teleport:** a teleport that `TeleportAsync` accepted but that then fails
  (`TeleportInitFailed`) is retried with the same backoff when the result is `Flooded` or
  `Failure` (up to `MaxAttempts` in all) when it was for one player or a reserved server
  (`ToPrivate` / `ReservedAccessCode`). A group teleport to a public server is not retried
  for one player alone (that player would land in a different server than the group). Any
  other result, a failed public group teleport, or the last retry, fires
  `OnTeleportFailed({ player }, placeId, "<TeleportResult>: <message>")`. New pure helper
  `Teleport.IsRetryable(result)`.
- **Teleport.GetPlaceInstance (behaviour change):** returns `(placeId, jobId, err)` of the
  server the user is in (it returned the raw, mislabelled `(isThisServer, errorMessage)` and
  ignored `placeId`). Pass the expected place or `0` for any place; not online / another
  place / an error return `(nil, nil, reason)`.
- **Trade:** a player who leaves cancels their open trade (`OnComplete(tradeId, false)`), so
  the partner can trade again; before, both stayed "already trading" until the server
  restarted. **Behaviour change:** `Trade.Cancel(player, tradeId)` returns `false` unless
  `player` is one of the two players in the trade (anyone could cancel any trade).
  `OnComplete` was already fired after the items and currency moved; its doc now says so.
- **Memory:** after the real MemoryStore fails (Studio without API access, an outage, one
  failed call), calls use the local fallback for 60 s and then try the real store again;
  before, one failure kept the server on the single-server fallback until it restarted.
  A queue `readId` from a fallback read is still removed locally. Entries written to the
  fallback are never copied to the real store (other servers never see them), but this
  server keeps reading them until their TTL ends: `MapGet` returns the local value when the
  real store has none, `MapRange` merges local entries with the real range, and
  `QueueRead` returns local items before reading the real queue. `MapSet` / `MapRemove` on
  a key after recovery replace or delete its local copy.
- **Messages.Subscribe (behaviour change):** returns `(nil, reason)` (and fires `OnError`)
  when `SubscribeAsync` fails, instead of erroring. Its type is now
  `(RBXScriptConnection?, string?)`; code that wrapped it in `pcall` must check the first
  result (playbook multi-server updated).
- **Interaction:** a prompt with a `Cooldown` forgets a player's last use when they leave
  (the table kept every player who ever used it); `Destroy()` releases it too.
- **SFX:** a sound is cleaned up after its own length (`TimeLength / PlaybackSpeed`, read once
  it has loaded: `TimeLength` is 0 before) when `Ended` does not fire, or after 10 s when it
  never loads. Before, every sound was destroyed after 10 s, cutting off longer sounds.
- **Motion3D (behaviour change):** `Spin` and `Float` on the same part compose (Float moved
  the part to an absolute CFrame every frame, undoing Spin and any other move). Float's
  `stop()` now removes only its own offset instead of snapping the part back to the CFrame
  it had when Float started. Float still assumes it is the only code moving the part: stop
  it before moving the part with `To` or a script (a move while it floats can shift the
  rest height by up to the amplitude).
- **VFX.PlayAt:** the `EmitCount` burst is emitted on the next frame, after the holder is
  parented and replicated (an `Emit` in the same frame as the parenting can be lost on
  clients), and is skipped when the effect already ended.
- **Player.SetLeaderstat (behaviour change):** creates a missing `leaderstats` folder or stat
  (like `SetupLeaderstats`) instead of doing nothing; a `nil` value or a value the stat's class
  cannot hold warns `[PlayerService] SetLeaderstat(...)` instead of erroring or doing nothing.
- **Cooldown:** doc comments for every function, including that per-player cooldowns are
  in memory and cleared when the player leaves (the header example no longer suggests
  `ConsumePlayer` for a daily reward).
- **State (ReplicatedState):** `Destroy()` drops the object from the cache, so `State.Get`
  returns `nil` and `State.Create` makes a fresh state after it (both returned the destroyed
  object). A cached object whose folder is gone (destroyed by the server) is dropped on
  the client too.
- **Flags (client):** when the server has no flag state yet, only the first `Get` /
  `IsEnabled` / `OnChanged` waits (up to ~10 s); later calls return the default at once
  until the server creates it (each call waited again).
- **Sound (client):** `PlayOnce` releases a sound that never loads, or whose `Ended` never
  fires, after its own length (or 10 s when not loaded); before, it stayed active in the
  pool forever. Releasing an already released sound does nothing (StopAll then a music
  fade-out pooled it twice).
- **Effects (client):** `EmitParticle` turns the clone's `Enabled` off, so it is one burst
  even when the template is Enabled. New `Effects.EmitBurst(template, cframe, count?)` bursts
  every ParticleEmitter of a template (Attachment / Part / Model / Folder), honouring
  `EmitCount` / `EmitDelay` attributes. Expired effects are removed from the cleanup Trove
  (it kept every effect until `ClearAll`).
- **Camera:** `Shake`'s `intensity` is documented as degrees of camera turn (it said studs).

### Fixed — hardening (webhook-pets)
- **Webhook:** new `Webhook.SetChannel(name, url)` sets (or, with `nil` / `""`, removes) a
  channel's URL from a server Script; it wins over `Config.Webhook.Channels` and is never
  replicated. Writing `GaxiaServer.Config.Webhook.Channels.X` still works.
- **Webhook:** the built-in auto-reports (Bans, AntiCheat, Guild) now look their channel
  up when the event fires. Before, they were wired only if the channel had a URL at boot,
  so a URL set by a game Script never got reports. A game that already posts bans itself
  to a channel named `BanReports` now gets each ban twice: drop one of the two.
- **Webhook:** messages still queued when the server shuts down are delivered from
  `game:BindToClose` (faster than `MinInterval`, for up to 25 s). Before, they were lost.
- **Webhook:** with HTTP requests disabled, a queued message no longer holds
  `game:BindToClose` (Studio Stop) for up to 25 s: the HTTP-off wait ends at shutdown.
- **Webhook (behaviour change):** with HTTP requests disabled, messages are no longer
  dropped and later sends no longer refused: they stay queued (up to `MaxQueue`) and are
  retried every `Config.Webhook.RateLimit.HttpOffRetry` seconds (new, default 30; flag
  `Webhook.RateLimit.HttpOffRetry`), with one warning. `OnError` no longer fires for
  "not enabled"; it now also fires `"queue_full"` when `MaxQueue` drops the oldest message.
- **Pet:** new `Pet.RegisterPet(def)` and `Pet.RegisterEgg(def)` add pets and eggs from a
  server Script (no more editing `PetService`); eggs can cost another currency. A
  registered egg is sold only by server code (`Pet.BuyEgg`) unless it says `panel = true`:
  only then may the client's panel remote (`PetBuyEgg`) buy it (security: a client can
  fire that remote for any egg id, so the default is closed; `BasicEgg` stays `true`).
  New `Pet.RemovePet(player, uidOrPetId)` and signal `Pet.OnPetRemoved(player, petId, uid)`. `Snapshot` gains `eggs`.
- **Pet (behaviour change):** `GrantPet`, `BuyEgg`, `Equip`, `Unequip` and `RemovePet`
  called from server code now push `PetSync` to the player, and `BuyEgg` also sends
  `PetHatch` (with `displayName`, `egg` and the new `snapshot`). Before, only the panel's
  own remotes refreshed the panel. Remove any `Net.FireClient(player, "PetHatch"/"PetSync", …)`
  lines after `Pet.BuyEgg` (the old pets playbook had them); the panel skips such a manual
  copy (no snapshot) of the hatch `BuyEgg` just sent, so no toast shows twice meanwhile;
  every `BuyEgg` hatch still gets its own toast. `BuyEgg`'s failure reason is now
  `"not enough <Currency>"` (still `"not enough Coins"` for Coins eggs).
- **PetController:** applies the snapshot inside `PetHatch` before its toast (names of
  newly registered pets), shows the last pushed state at once on Open, and the Buy
  button shows the egg's real price and currency from the server.

### Fixed — hardening (anticheat-admin)
- **A disabled detector no longer flags.** The `host` a detector's `Init` receives now has
  its own `Flag`, which does nothing while that detector is off
  (`AntiCheat.SetDetectorEnabled`, `/ac off <Detector>`, `Config.AntiCheat.<Name>.Enabled`).
  Before, only `Sample` was skipped, so the event-driven detectors (`Stat`, `Backpack`,
  `ToolDupe`, `Combat`, `Animation`, `RemoteRate`, `ExploitSig`) could not be turned off.
  **Behaviour change:** `/ac off Stat` now really stops `StatTamper` flags. `AntiCheat.Flag`
  from game code is unchanged (never tied to a detector).
- **Teleport and Speed allow for seats and falls.** Seated means `Humanoid.SeatPart` is
  set: the server makes the seat weld, so a client cannot fake that the player sits, but
  that does not prove the seat moved the player. So only a seat the SERVER simulates
  (unanchored, `GetNetworkOwner()` is nil) is skipped. An anchored seat is checked like
  walking. A client-owned seat (an unanchored `Seat` / `VehicleSeat` gives its occupant
  network ownership, so that client can move it) is checked with the limit raised by the
  seat's own speed (`Teleport`: `MaxDelta` + speed x time x 2; `Speed`: the seat's speed x
  `ToleranceMultiplier`). The sample after leaving a seat is compared with the last
  seated position, so sit / jump off / teleport is a hard flag. Limit: a client that owns
  its seat also sets that seat's velocity. The `Seated` state and `Humanoid.Sit` are NOT
  trusted (the owning client sets them; an exploiter could switch to `Seated` and teleport).
  While falling (`Freefall`), `Teleport` ignores only the downward part of the move (a long
  drop is fine; a 50+ stud sideways or upward jump is still a hard flag), and `Speed`
  keeps checking with its limit multiplied by the new optional
  `Config.AntiCheat.Speed.FreefallMultiplier` (default 2): the client also sets
  `Freefall`, so skipping it would let an airborne speed hacker go any speed. Trade-off: a
  sideways launch faster than 2x the limit for 2+ samples is a soft `Speed` flag; raise
  `FreefallMultiplier` for games with big launchers. Server-simulated vehicles and seats,
  client-owned seats moving at their own speed, and long drops no longer need `Whitelist`
  calls.
- **Admin no longer fails to start when `GetDataStore` errors** (Studio in an unpublished
  place). The roles store is opened in a `pcall`; without it roles live in memory for the
  session (one warning), and `SetRole` / the join-time role load skip the store.
- **`/acban` takes a multi-word reason:** `/acban Bob speed hacking 3600` bans for
  "speed hacking", 3600 s. With 3+ arguments a number at the end is the seconds; the words
  between the player and it are the reason (quotes still work). **Parsing change:** a last
  argument with a unit is now a duration: `30m`, `1h`, `2d`, `90s`, `1w`
  (`/acban Bob cheating 1h` = 1 hour), also right after the player: `/acban Bob 1h` is a
  1-hour ban with reason "AntiCheat" (it was a PERMANENT ban with reason "1h"). Before,
  `1h` was refused ("seconds must be a positive number"). An unknown unit (`5x`) is
  refused; a duration-shaped word is never folded into the reason (that made a permanent
  ban). A bare number right after the player is still the reason (`/acban Bob 3600` =
  permanent, reason "3600"): write `/acban Bob <reason> 3600`.
- **Ban strikes last for the server's lifetime.** They were reset on leave, so with the
  default `BanPolicy` (KickAt 1, TempBanAt 2, PermBanAt 3) a cheater was kicked, rejoined
  and was kicked again, forever. **Behaviour change:** a second hard action after a rejoin
  to the same server is now a 1-hour ban, a third a permanent ban. A moderator resets them:
  `Ban.Unban` / `/acunban` and `/acclear` forget the player's strikes (new additive
  `Ban.ResetStrikes(userId)`), so an unbanned false positive starts again at a kick. A temp
  ban that simply expires keeps the strikes.
- **Journal is quiet by default.** The default sink no longer `warn`s every flag (Output
  spam). `Journal.WarnSink` (new) restores it: `Journal.SetSink(Journal.WarnSink)`. The
  per-player history keeps each player's last 100 entries and is freed 30 s after they
  leave (it grew without limit).
- **`Journal` and `AntiCheatAdmin` boot by default** (`Config/Features` and the `Default`
  preset), so flags are journaled from boot and `/acflags` `/acban` `/ac` … work without
  game code touching them.

### Fixed — hardening (settings)

- The settings remote (`ReplicatedStorage.Events.Gaxia_Settings`) had no rate limit and
  warned on every rejected key or value, so one client could flood Output. It is now
  rate-limited per player (token bucket: 10 calls in a burst, 5 per second; extra calls
  return nil) and its rejection warnings are shown at most once per 10 s per kind (a
  rejected key is cut to 40 characters). The client API is unchanged.

### Added — pick the packages a game installs
The framework is split into ~100 packages (`Gaxia_Packages_Server/Packages.lua`). Pick
the ones a game uses and only those, the packages they need, and Core are installed;
nothing else is in the place or replicated to clients. A Data-only install loads 37
server modules at boot instead of 80.
- **Companion → Install** lists the packages by category, with presets (`Default` = what
  the framework booted before, `All`, `None`). Packages added because a picked one needs
  them are marked `[+]`. The picker starts from the place's current pick.
- **Rojo:** `node tools/packages.mjs build --select Data,Pet --out <dir>` writes the
  picked tree and a `default.project.json` for `rojo serve` / `rojo build`. Also `list`,
  `resolve`, `check`, `fix`.
- **Installed = enabled.** The pick is recorded on both package roots (attribute
  `GaxiaPackages`). At boot the server starts every picked service, plus every installed
  package with `Boot = true` (player hooks, remotes, loops, ProcessReceipt), including
  ones installed only because a picked package Requires them (picking Idle boots Data).
  Other services installed as dependencies start on first use. The `Default` preset
  boots the same services as before, plus Cooldown (Friend and Guild need it).
- Companion: a place installed before this release opens with everything ticked, and
  an install that would remove packages the place has asks for a second click (the
  status line lists them). Ticking everything is a full install with no pick recorded. `ServerStorage.GaxiaFeatures` still overrides. A
  full install without a pick keeps using `Config/Features`.
- The loaders' types list only installed modules, so autocomplete shows what is there.
  The Companion needs script-edit permission to trim them.
- `GaxiaServer.IsInstalled(name)` / `Gaxia.IsInstalled(key)`. The client bootstrap skips
  pre-warm entries whose package is not installed.
- `Lifecycle.Find(name)` (soft dependency): the service if its package is installed, else
  nil. Quest/Idle (Pet coin multiplier), Player/Admin (AntiCheat whitelist), Admin
  `/give` (Item, ItemDef), Ban (AntiCheat escalation), Webhook (Ban/AntiCheat/Guild
  reports), Analytics (Economy/Level/Quest funnel) and AntiCheatAdmin (Analytics audit)
  now use it, so picking Quest no longer installs Pet and its UI. Behaviour is the same
  when those packages are installed.
- Every package's `Requires` is generated from the source (`packages.mjs fix`);
  `packages.mjs check` and `check-architecture` (R12) fail when the catalogue is stale or a
  module belongs to no package.

### Changed — services start only when the game uses them (Features + typed lifecycle)
The server no longer loads everything at boot. Each service registers its setup with
`ServiceLifecycle.Define(module, { Name, Needs, Init, Start })`, and its module body does
nothing when required. A service starts when the first of these happens: it is listed in
`Config/Features` (started at Boot, dependencies first), game code first touches
`GaxiaServer.<Name>`, or one of its functions is first called. Services nobody uses are
never loaded.
- `Config/Features.lua`: the boot list, typed as `Types.ServiceName` so names autocomplete
  and typos are flagged. Default = exactly what the bootstrap force-loaded before. To
  customise it, games create `ServerStorage.GaxiaFeatures` (and optionally
  `ReplicatedStorage.GaxiaClientFeatures`). Companion's Install/Update replaces the whole
  package, Config included, and these files live outside it.
- `Gaxia_ServerBootstrap` just calls `GaxiaServer.Boot()`. The hand-kept 19-service list
  and its ordering comments are gone; order comes from `Needs`. This also fixes the
  violated "Ban before Admin" rule.
- Boot also runs on the first service access, and `ReplicatedStorage.Events/Net` exist as
  soon as the loader is required. Game Scripts no longer depend on Roblox's Script run order.
- A module whose body errors, or whose Init fails, affects only that service (warned once;
  `GaxiaServer.<Name>` returns nil).
- `GaxiaServer.IsEnabled(name)`. The server publishes its started services to clients,
  and the client bootstrap skips client modules whose server side is not running.
- Cycle-free typed dependencies: modules require each other directly (no `server()` /
  `SharedPkg :: any`). The two-way couplings became hooks: `Net.SetViolationHandler`,
  `Ban.SetRoleResolver`, `Chat.SetRoleResolver`.
- `GaxiaServer.Lifecycle`'s documented `Register/Start/OnStarted` API keeps its old
  synchronous semantics for game code.
- `tools/check-architecture.mjs` enforces the module rules (needs `luau-ast`).

### Improved — types / autocomplete
Signals declare their payloads, so `:Connect(function(player, ...)` callbacks are typed
(e.g. `Economy.OnTransaction` → `kind: "add" | "spend" | "set" | "transfer"`). Public
functions are annotated, and the stub-returning UI modules are typed.
- Config sections carry types (`AdminConfig`, `AntiCheatConfig`, `WebhookConfig`,
  `PlayerConfig`), so `Config.AntiCheat.BanPolicy.` autocompletes and a mistyped
  `Severity` is flagged.
- The AntiCheat detector contract (`AntiCheatSnapshot`, `AntiCheatFlag`, `DetectorHost`)
  is defined once in `Types.lua` instead of copied into each detector.
- New `Config/Player.lua` (`MaxWalkSpeed`, default 500 as before): the clamp in
  `Player.SetWalkSpeed` can now be configured.
- Stricter on purpose (no runtime change): `Random.Choice/Weighted/Shuffle` are generic,
  so `Random.Choice(spawnPoints)` returns a `BasePart?`; a literal mixing types
  (`Random.Choice({ "Sword", 100 })`) is now a type error — annotate it
  (`local pool: { any } = { "Sword", 100 }`). `Scheduler.Debounce/Throttle` return a
  function with `fn`'s parameters, so calling it with extra arguments is flagged.

### Fixed — AntiCheat detectors never loaded (now in observe mode)
Since e3b2e06 (2026-07-17) the orchestrator scanned the wrong parent, so none of the 15
detectors registered. They load again, but in OBSERVE mode by default
(`Config.AntiCheat.Enforce = false`): flags are recorded and warned, and would-be hard
actions are published as `OnAction(..., "observe")`, so nobody is kicked or banned. Three
false-positive causes found in simulation are fixed too:
- StarterPack/StarterGear tools are now legitimate for BackpackGuard.
- PlayerService's leaderstat writes announce the expected value to StatGuard.
- BanService escalates at most once per player per session. Before, simultaneous flags
  walked kick → temp ban → perm ban inside one frame.

Play-test with a non-creator account before setting `Enforce = true` (MANUAL §9.0).

### Changed — AntiCheat sampling is spread over frames
Each 0.5 s pass used to sample every player in one frame. It now spreads the players
over the pass (within 80% of the interval); each player is still sampled every 0.5 s,
and a player who left mid-pass is skipped. MicroProfiler labels `AntiCheat.Sampler`
and `AntiCheat.<Detector>` show the cost in a live server.

### Fixed
- Runtime flags with dotted names (all of them: `AntiCheat.Enforce`,
  `AntiCheat.Detector.Speed.Enabled`, …) threw "Attribute name is not valid", so
  `EConfig.Set`, `/flag`, `/ac` and `AntiCheat.SetEnabled/SetDetectorEnabled` failed.
  Flags now stores each name under a valid attribute name; callers keep the dotted names.
- `Gaxia.State` (ReplicatedState) waited for `GaxiaState` while being required, which
  fails inside the client loader when the folder has not replicated yet. The client now
  waits in `State.Get` (documented to yield) instead.
- DataManager kicked every player on a normal leave ("Profile released.").
- Chat command replies were dropped when no command had run in the server's first 30 s:
  the reply remote was created lazily and the client stopped waiting for it.
- The loaders' auto-tagger tagged all of ReplicatedStorage/ServerStorage instead of just
  the package.
- MANUAL told games to `require(... .init)`, which errors under Rojo. Require the package
  ModuleScript itself.

### Removed / deprecated
- `Shared/Comm` removed. It required a non-existent `Option` module and nothing used it.
- `Janitor` and `ComponentLegacy` are deprecated (they warn on first use) in favour of
  `Trove` / `Component`.
- Test and config files (`*.test.luau`, `jest.config.luau`, `wally.toml`) no longer end up
  in the built place.

### Changed — framework cleanup uses Trove; Maid is deprecated
One cleanup library instead of three. Every framework module that used `Maid`
now uses `Trove` (the one `Component` already depends on): the five AntiCheat
guards (Animation / Backpack / Combat / HumanoidState / Stat), `ZoneService`,
`TooltipSystem`, `DialogSystem`, `CutsceneSystem` and `EffectsController`.
- Mapping: `Maid.new` → `Trove.new`, `:GiveTask` → `:Add`, `:DoCleaning` → `:Clean`,
  `:Destroy` → `:Destroy`.
- **Fixed as a side effect** — `CutsceneSystem.Stop()` (and cancelling the
  `Play` promise) destroyed the cutscene's Maid, then the play thread destroyed
  it a second time. `Maid:Destroy()` clears the metatable, so that second call
  errored in the play thread; after `Stop()` this meant the `Play` promise
  never settled. `Trove:Destroy()` is safe to call twice.
- `Maid` stays in `Shared/` for existing game code but warns on first require;
  MANUAL §5.2 has the Maid → Trove mapping. It will be removed in a later version.
- Behaviour differences to know when migrating your own code: `Trove:Clean()`
  order is not guaranteed (Maid was LIFO), `:Add()` during `:Clean()` errors,
  and function tasks run via `task.spawn`. None of the migrated call sites
  depend on these.

### Merged — networking and anti-cheat hardening, ProfileStore, Wally (from `codex/oss-library-migration`)
The Sep 2–6 line was merged into this one. Its new modules and hardening were ported into the typed
lifecycle-service shape; where both lines hardened the same check, both checks were kept.

**Added**
- `Gaxia.Central` (`Shared/CentralManager`): a named priority scheduler with deterministic task lifecycle
  and cleanup. The interval option is `intervalSec` (as Cooking Battle uses it; `duration` is still read
  when `intervalSec` is absent), and a task's elapsed time no longer carries a remainder into the next
  call, which made short intervals run about 1.4x fast.
- `Gaxia.Prompt` (`Client/PromptManager`, client only): tracks, highlights and manually holds the current
  `ProximityPrompt` without leaking prompt connections.
- `Gaxia.Observers`: the MIT-licensed `sleitnick/observers@1.0.0` Wally package, exposed as is.
- `Shared/Settings` (client only): `Settings.Get` / `GetAll` / `Set` over the `Settings.Read` /
  `Settings.Set` Net RPCs, replacing the raw `Gaxia_Settings` RemoteFunction bridge.
- `NetProtocol`: bounded RPC definitions with payload validation, replay windows, request-id caching,
  per-RPC concurrency limits, rejection codes and server-only RPC metrics. Settings, Command, Pet, Friend,
  Party, Guild, Admin, client anti-cheat reports and heartbeats use definition-based Net RPCs.
- `RemoteObfuscator`: `NetService` wraps event and function arguments in a per-player, per-message
  XOR-obfuscated envelope in both directions, with depth, node and argument-count limits; logical remote
  names travel as hashed ids. Malformed envelopes are dropped and reported to AntiCheat. This deters basic
  RemoteSpy use; it is not authentication, and server validation and rate limits stay authoritative.
- `RemoteTrap` (AntiCheat): honeypot and wrong-direction remote observation.
- `AntiCheatEnforcement`: the only owner of automatic actions. Observe mode by default; client reports and
  client-liveness signals are telemetry only. Only reviewed server or trap evidence (or a transport source
  you add explicitly) can act, and only after switching to enforce mode.
- Hardening in AntiCheat and its guards, AdminCommands, BanService, AntiCheatJournal, FriendService,
  GuildService (fresh membership and vault reads), PartyService, PetService, SettingsService and
  WebhookService.
- `ANTICHEAT_HARDENING_PLAN.md`, and offline hardening checks (`tests/hardening.README.md`,
  `python scripts/test-hardening-local.py`).

**Changed**
- `DataManager` stores profiles with the server-only ProfileStore 1.0.3 Wally package instead of the
  bundled ProfileService copy. Store names, keys, schema reconciliation, manual saves and every API from
  this line (`SetDefaults`, `WaitFor` with its 120 s default, atomic migration, neutral kick messages, no
  kick on a normal leave) are unchanged.
- Builds need `wally install` once: it creates `Packages/` (mapped to `Gaxia_Packages.Packages`) and
  `ServerPackages/` (mapped to `Gaxia_Packages_Server.ServerPackages`), pinned by `wally.lock` and ignored by
  Git. `default.project.json`, `plugin.project.json` and the new `export.project.json` (distributable model)
  map them. `wally` was added to `rokit.toml` and `aftman.toml`.

**Behaviour changes for games**
- `AntiCheat.Flag(player, reason, severity, source)`: only the sources `"server"`, `"transport"` and `"trap"`
  can lead to an action. A flag without a source (or a custom detector that returns none) is journal-only.
- Automatic temp and perm bans are off by default (`Config.AntiCheat.Enforcement.Actions`); with
  `Enforce = true` only kicks happen until you switch them on. `Config.AntiCheat.Enforce` is the one switch.
- The raw `Events/Gaxia_Settings`, `Events/Friend/Action`, `Events/Guild/Action`, `Events/Party/InviteAction`
  and `Events/Admin/Action` remotes are gone; their clients use the named Net RPCs.
- `Net.FireServer` / `InvokeServer` drop Instances and other Roblox datatypes sent by a client (soft flag),
  every player has a global limit of 60 remote calls/s (burst 100), and remote names in the Explorer are
  hashed.

**Not taken from that line**
- `Signal`, `Maid`, `Guard`, `Util.Table`, `ZoneService`, `Symbol` and `ComponentLegacy` keep this line's
  first-party implementations and APIs (typed, NaN-safe, covered by the headless harness). The other line
  had replaced them with direct aliases of Wally packages (sleitnick/signal, Janitor, t, TableUtil,
  ZonePlus, sleitnick/symbol, Component) and dropped their Gaxia-specific methods.
- `Shared/Comm` stays removed.

### Added — Pet Coins multiplier wired into the Idle & Quest faucets
`PetService.GetCoinMultiplier` (built in the Pet MVP) was previously **dead** — no
faucet consumed it, so equipped pets had no in-game effect. The two **generated**
coin faucets now apply it:
- **`IdleService.Collect`** — coin idle income × multiplier, re-clamped to the
  configured `cap` (**ceiling** policy; `cap` is `math.huge` when unset → plain
  multiply). Pets reach the offline cap faster but don't exceed it.
- **`QuestSystem.grantReward`** — coin reward × multiplier (floored).
- Both gate on the coin currency (`"Coins"`), so Gems / other rewards aren't touched.
- **`RaidService` is intentionally excluded** — raid loot is a zero-sum transfer;
  multiplying it would mint currency.
- Lookup is best-effort (`pcall` + NaN guard → `1.0`), so a missing Pet service
  never breaks a grant.

> **Historical note:** Entries below describe older release topology. References
> to direct `Events/*/Action` C2S remotes or multiple automatic `OnAction`
> consumers were superseded by the gateway/enforcement migration above.

### Fixed — high roles can no longer be auto-banned or auto-kicked (escalation banned the owner)
The AntiCheat auto-escalation had no role awareness: dev-tool teleports
hard-flagged the **place creator**, who got temp-banned ("Auto: Teleport x2")
and then kicked at join by the ban gate — locked out of their own game.
- **Escalation exemption** — `escalate()` skips the place creator (sync
  `CreatorId` check, no role-load race) and anyone at/above
  `Config.AntiCheat.BanPolicy.ExemptRole` (default `"admin"` — deliberately
  NOT `"moderator"`, so the lowest staff tier keeps the automated cheating
  deterrent; `false` narrows to creator-only). Exempt detections warn instead
  of kick/ban. Role lookup via new userId-keyed
  `AdminCommands.GetRoleForUserId` / `IsUserIdAtLeast` (in-memory registry
  only; lazy pcall require — BanService still works without AdminCommands,
  falling back to creator-only). Known limit: DataStore-granted roles load
  async at join, so a hard-flag burst in the first seconds can still strike a
  non-Bootstrap admin.
- **Bootstrap kick exemption (historical topology)** — at that point
  `AntiCheat.OnAction` had two enforcing consumers; the default hard-action
  handler in `Gaxia_ServerBootstrap` could kick unconditionally, so the creator
  was still kicked even with the ban exemption. The current architecture has
  only `AntiCheatEnforcement` as the automatic-action owner.
- **Join-gate self-heal** — a stale ban record on the place creator is
  dropped with a warn instead of kicking (creator only: lower staff can be
  legitimately banned, so their records must still enforce).
- **/acban guard hole** — AntiCheatAdmin's `/acban` called `Ban.Ban` directly,
  bypassing the self/creator/rank guard `/ban` has — a delegated admin could
  ban the owner. Now applies the same guard via the new public
  `AdminCommands.ProtectTarget` and REFUSES if the guard is missing
  (fail closed, mixed-version Lib folders).
- **AntiCheatAdmin hardening (same review)** — its private player resolver
  had the audit-outlawed footguns: blank query matched the FIRST player in
  the server (`/acban "" reason` banned someone arbitrary), ambiguity
  resolved by join order, and an earlier-joined prefix match shadowed an
  exact name ("/acban Bob" banned Bobby). Now blank/ambiguous are rejected
  with the reason and exact beats prefix. `/acban` validates `[seconds]`
  (NaN/inf/negative → rejected; NaN expiresAt made a "temp" ban permanent),
  `/acban`+`/acunban` surface the persisted-write WARNING like `/ban`, and
  all rejection paths in the pack (`/ac`, `/flag` usage errors included)
  carry the `(message, failed=true)` contract so they render as rejections.
- Clicking `/unban` in the panel now opens a list of **active bans** —
  `Name (userId) — reason · permanent/Xh left` with a per-row Unban button
  (auto-refreshes after each unban) plus a manual userId fallback box. Backed
  by the new `BanService.ListBans(maxCount?)` (session cache merged with
  DataStore `ListKeysAsync`, expired records filtered, pcall-guarded) and a
  new admin-gated `bans` envelope on `Events/Admin/Action` with cached
  username resolution. Cap via `Config.Admin.BanListLimit` (default 50).

### Fixed — Admin command audit (31 findings, 9 fix batches)
Full report: `docs/superpowers/specs/2026-06-12-admin-command-audit.md`
(multi-agent audit of every built-in command against the service APIs it
calls; 24 findings adversarially verified + 7 critic leads, 0 refuted).

- **Targeting safety** — `findPlayerByPartialName` no longer guesses: a blank
  target used to resolve to the FIRST player in the server (a bare `/kick`
  kicked someone arbitrary), ambiguous prefixes silently picked join order,
  and the DisplayName fallback matched substrings anywhere. Blank/ambiguous
  queries are now rejected with the reason ("Ambiguous target … matches N
  players"); DisplayName matching is prefix-anchored. Same guards in
  `ChatCommandSystem.parsePlayer`.
- **NaN inventory poisoning** — `/give X item nan` wrote NaN into the
  persisted profile inventory (NaN passes one-sided clamps; DataStore then
  rejects every later save of that profile). `ItemService.clampCount` and
  `VaultService.Deposit/Withdraw` now NaN-guard; `/give` validates count as a
  finite positive integer, rejects unknown itemIds when an
  ItemDefinitionService catalog is registered, and reports the DELIVERED
  amount (Give returns the delta) instead of echoing the request.
- **/role moderation guard** — `/role` now runs `protectTarget` like
  `/ban`/`/kick` (a bare "/role me" typo used to silently self-demote with a
  persisted row = permanent lockout for non-creator owners), requires an
  explicit role argument, refuses granting a role at/above the caller's own
  tier (no peer minting), and refuses demotions below a Bootstrap floor
  instead of reporting a change that reverts on next join.
- **Cross-server cache staleness** — `roleByUserId` and the BanService session
  cache are evicted on PlayerRemoving, so demotions/bans/unbans issued on
  another server now apply on rejoin (both were warm-cache-forever; the
  upgrade-only role load made demotions unapplyable). BanService no longer
  negative-caches a GetAsync ERROR as "not banned" for the server lifetime;
  `Ban`/`Unban` warn + return a `persisted` boolean and `/ban`/`/unban`
  append an explicit WARNING when the DataStore write failed. Persisted roles
  also load for players already in-game at module init (catch-up loop).
- **Anti-cheat whitelist sync** — the orchestrator's whitelist/ClearFlags are
  family-aware (entry "HumanoidState" covers "HumanoidState:Climbing" etc. —
  the entry was dead under exact matching); missing "Heuristic" and
  "WorldBounds" (hard severity!) added; "ClientReport" documented as
  deliberately excluded. A bad runtime `/flag` override of
  `Admin.ActionWhitelistSeconds` can no longer error before the handler pcall
  and lock out every admin command incl. the recovery `/flag clear` (tonumber
  coercion + fail-closed Whitelist + pcall'd pre-handler block).
- **/speed, /heal, character resolution** — `Util.Player.GetCharacter`
  honors its documented timeout (was an unbounded `CharacterAdded:Wait()`
  that hung `/speed` and the panel invoke forever on character-less targets);
  `PlayerService.SetWalkSpeed` clamps to `[0, Player.MaxWalkSpeed]` (negative
  WalkSpeed got the target anti-cheat-kicked ~30s later — detector baseline
  floors at 8) and returns the applied value; `/speed` validates input;
  `/heal` errors on no-character/dead targets ("X is dead — use /respawn")
  instead of claiming success.
- **Chat feedback actually delivered** — `ChatCommandSystem.reply` used a
  client-only API from the server (every reply silently dropped, incl.
  "Permission denied." and `/help`); replies now go through a new
  `Events/Chat/SystemMessage` RemoteEvent rendered locally by the new
  `Gaxia.ChatFeedback` client module (TCS system line, legacy SetCore
  fallback). The admin chat bridge forwards Run's real outcome message;
  `Config.Admin.Aliases` now work from chat (each alias registered with
  ChatCommandSystem); ALL TextChannels are hooked (commands in team/whisper
  chat used to leak the raw command line to teammates); `/kick`/`/ban`
  reasons greedy-join the remaining words ("/ban Bob exploiting speed hacks"
  used to persist reason "exploiting").
- **Admin Panel truthfulness + usability** — handlers mark rejections via a
  `fail()` second return, so guard-blocked/not-found commands now toast as
  "Blocked" (red) and show ✗ in the Audit feed instead of green successes;
  the audit broadcast carries the outcome message and renders it; the audit
  buffer fills via an always-on subscription (the tab used to open empty —
  it only buffered while focused); dropdown option menus raise their root
  ZIndex while open (later siblings used to paint over and click-shadow the
  menu — a misclick could fire Run at a default target); trailing blank form
  fields are stripped server-side (bans used to persist with reason "");
  `schema`/`players` envelope endpoints now require moderator+ (any client
  could enumerate the live staff roster with roles).
- **`Config.Admin.Enabled` is wired** — the kill switch existed in Config but
  was never read. `false` now disables registration, `Run`, the Events/Admin
  remote surface, role hooks, and creator auto-grant.

### Added — Phase 27 · Admin UX
- **Admin Panel** (`Gaxia.UI.AdminPanel`) — a role-gated in-game GUI over the
  existing `AdminCommands` registry (no command-surface fork). Three tabs:
  Players (per-target actions filtered to the caller's role), Commands
  (role-filtered list + auto-rendered arg form: `player`→searchable dropdown,
  `number`/`string`→text field), and Audit (live moderator+ feed of the last
  50 command results). Opens via a 🛡 toolbar button (moderator+ only) or the
  F2 hotkey; the client bootstrap pre-warms it so the toolbar + hotkey +
  role-hint subscription wire up at spawn.
- **AdminCommands** server surface — `Events/Admin/Action` RemoteFunction
  (`schema` / `players` / `run` / `role`) + `Events/Admin/Inbound` RemoteEvent
  (audit broadcast to moderator+ only, plus a role hint at join). Server-
  authoritative: every `run` delegates to `AdminCommands.Run`'s existing role
  check; `schema` is role-filtered server-side so a client never learns of
  commands it can't run. The `commands` registry, every `Register` call site,
  `Run`, `GetRole`, and `IsAtLeast` are unchanged.

### Added — Admin moderation guard
- **`/ban` and `/kick` now refuse self / owner / equal-or-higher-rank targets.**
  A single `protectTarget(caller, target)` guard (shared by chat + the Admin
  Panel, since the panel re-enters the same handlers) blocks the classic
  "I banned myself and got locked out" footgun, protects the place creator
  from a delegated admin, and stops a compromised admin from banning peers or
  superiors. The Players-tab Ban/Kick buttons therefore fail safely with a
  clear toast instead of locking you out.
- **`AdminCommands.Run` now returns `(ok, message?)`** — the handler's
  descriptive result string ("Banned X", "You can't target yourself", "You
  don't have permission to run /role", …). The Admin Panel surfaces this in
  its result toast so a guard-blocked action shows the real reason instead of
  a misleading "Done". Existing callers that read only the boolean are
  unaffected (extra return value is ignored).

### Fixed — Plugin double-boot
- **The Companion plugin's bundled bootstraps no longer boot a second framework
  during play test.** The plugin's `Payload` carries the real
  `Gaxia_ServerBootstrap` (Script) and `Gaxia_ClientBootstrap` (LocalScript) so
  the 1-click Installer can clone runnable copies into a place. The plugin
  *entry* is guarded (`if plugin == nil then return`), but those Payload
  bootstraps were not — so when the plugin tree is dev-mounted into the
  DataModel, the Payload's `Gaxia_ServerBootstrap` ran and stood up a SECOND
  AntiCheat + DataManager alongside the place's own (double event handlers,
  concurrent ProfileService loads). Both bootstraps now self-guard on their
  runtime location: the server bootstrap boots only as a **direct child of
  ServerScriptService** (`script.Parent == ServerScriptService` — strict `==`,
  because the Payload copy is a *descendant* of SSS but not a direct child), and
  the client bootstrap boots only when a **descendant of `Players`** (its
  PlayerScripts clone). The place's own bootstraps and the Installer-cloned
  copies are unaffected; the Payload copies stay inert. Verified live: cloning
  the server bootstrap under a Folder-in-ServerScriptService produced no second
  boot, while the real one (direct SSS child) still came up normally.

### Fixed — Admin
- **`/ban` / `/unban`** now delegate to `BanService` (`Gaxia.Ban`) instead of a
  parallel ban store. Previously AdminCommands wrote a raw-string ban record to
  the same DataStore key BanService read as a table, so `Gaxia.Ban.IsBanned`
  returned false for chat-banned players, `Gaxia.Ban.Unban` was a no-op against
  AdminCommands' separate in-memory set, chat bans never fired `OnBan` (Webhook
  "BanReports" missed them), and temp bans were enforced as permanent. One ban
  code path now: `BanService` owns the record shape, session cache, expiresAt-
  aware `IsBanned`, and `OnBan`/`OnUnban` signals. `Gaxia_ServerBootstrap`
  eager-loads `Ban` before `Admin` and `Webhook`.

### Added — Phase 26 · Social
- **Friend** (`Gaxia.Friend`) — game-internal buddies + blocks list persisted
  under `profile.Social`; two-tier online status (same-server free, cross-server
  cached `Player:GetPresenceAsync`); cross-server invite delivery via the new
  `InviteQueue` helper (MemoryStoreSortedMap per kind). Block is bidirectional
  + unilateral (blocked users can't send invites, can't see online status,
  can't be Party/Guild-invited).
- **Guild** (`Gaxia.Guild`) — persistent guilds (per-guild DataStore key
  `guild:<guildId>`) with three roles (Owner / Officer / Member), invite +
  accept + kick + promote + demote + transfer + disband flows, plus a shared
  per-guild vault (own DataStore key `vault:<guildId>`). Every mutation
  serialises across servers through the new `GuildLock` MemoryStore mutex.
  Officer cap configurable (default 5). Webhook auto-reports create/disband/
  transfer to the `"GuildEvents"` channel if configured.
- **Party** invite extensions — `Invite` / `AcceptInvite` / `DeclineInvite`
  / `CancelInvite` / `GetPendingInvites` on the existing PartyService;
  ephemeral RAM-only with TTL from `Config.Social.Party.InviteTTL` (default
  60s).
- **WebhookService** auto-report extended to the new `"GuildEvents"` channel
  for guild create / disband / ownership transfer (no-op if not configured).
- **Config** new top-level `Social = { Friend, Guild, Party }` block; all
  numeric caps overrideable live via `/flag set Social.<…>`.
- **DataManager**: added test-only `_SeedForTest(player, data)` helper for
  MockPlayer-based unit tests; gated so it cannot clobber a real loaded profile.
- **Client UI**: minimal `FriendListPanel`, `GuildPanel`, `InviteToast`
  modules in `Gaxia_Packages/Client/UI/` — open via `:Open()` from a
  LocalScript. Real UX is a starter skeleton; consumers will theme/extend.
- **RemoteFunction surface**: `ReplicatedStorage/Events/Friend/Action`,
  `Events/Guild/Action`, `Events/Party/InviteAction` — single envelope-shaped
  `{type=..., ...}` API per service, server-authoritative validation.

## [1.0.0] — Framework roadmap Phases 17–25 complete

The framework reached feature-complete across all nine roadmap phases. Every
increment below was verified in Studio (server fresh-VM `run_script_in_play_mode`,
client `run_luau`, or Play-mode screenshots) before commit.

### Docs
- **MANUAL.md** — full sweep to match the runtime: documented all 34 previously-missing
  Lib services (Ban, Analytics, Journal, AntiCheatAdmin, Protection, Lifecycle, Vault,
  Shop, Monetization, Trade, Inventory, Loot, ItemDef, Idle, DailyReward, Mail, Raid,
  Party, Event, Visit, Codex, Refine, Placement, Teleport, Cooldown, Interaction,
  Settings, Memory, AI, VFX, SFX, Anim, Motion3D, Ragdoll) as §8.16–§8.49 in the
  existing per-service code-first format. Added a new "Config / EConfig / Flags" sub-
  section at the top of §8 covering the two-layer config (server-private Config defaults
  ← runtime Flags overlay via EConfig.Get/Enabled/Set/Clear), the `/flag` and `/ac`
  admin commands, and the shared `Gaxia.Flags` client read path. TOC regrouped by
  category (Core / Moderation / Economy / Live-ops / Engines / Utility+Juice).

### Added — WebhookService (Discord / outbound webhooks)
- **Webhook** (`Gaxia.Webhook`) — server-side outbound webhook sender. Per-channel
  queue with HTTP 429 retry (honours `Retry-After`), a Discord embed builder
  (`Discord` / `Embed`), raw `Send` / `SendUrl`, and `IsConfigured`. Webhook URLs
  are server-private secrets in `Config.Webhook.Channels` (never replicated, never
  client-callable). Zero-wiring auto-reports for player bans (`Ban.OnBan` /
  `OnUnban`) and AntiCheat hard actions when a channel is configured; the service
  is eager-loaded at boot so those reports wire up automatically. Swappable
  transport (`SetTransport`) for tests. See MANUAL §8.15.

### Added — Phase 22 · UI breadth
- **Theme** — single design-token source (color/font/spacing/radius) + live `SetTheme`/`OnThemeChanged`.
- **Responsive** — viewport-fitted `UIScale`, device class, safe-area insets.
- **Router** — screen stack with unified DisplayOrder (no z-fighting).
- **Localization** — i18n seam: catalogs, `{token}` interpolation, locale fallback.
- **Components** — Button/Toggle/Slider/TextInput/Dropdown/Tabs/Modal + virtualized ScrollList.
- **GamepadNav** — auto `NextSelection*` wiring from on-screen geometry.
- **RebindMenu** — key-capture + action↔key UI over InputManager.
- **Accessibility** — colorblind/high-contrast (reversible) + text-scale + reduced-motion.
- **Toast** — FIFO notification queue (overflow queues, never drops).
- **Haptics** — gamepad rumble + named patterns.

### Added — Phase 23 · Genre engine pack
- **Codex** (collection/dex + sets), **Refine** (atomic craft + timed Begin/Claim),
  **Vault** (capacity storage + GetValue), **Placement** (grid build + overlap +
  rebuild), **Idle** (offline accrual + clamp/cap), **Loot** (weighted + persisted
  pity + drop transparency → Codex), **AI** (PathfindingService mover/roam/follow),
  **Protection** + **Raid** (state machine + atomic loot move).

### Added — Phase 24 · Retention / social / live-ops
- **DailyReward** (streak ladder), **Mail** (persistent inbox + claimable attachments),
  **Trade** (two-party both-confirm **atomic** swap), **Inventory** (unique instances +
  stacks + equip slots), **Event** + **Visit** (live-ops windows + read-only visiting),
  **Teleport** (retry + reserved server), **Memory** (MemoryStore sorted-map + queue +
  fallback), **Party** (grouping + matchmaking).

### Added — Phase 25 · Juice & motion
- **VFX** (pooled effect registry), **SFX** (3D bank + category volume + ducking),
  **Anim** (named clips + priority/blend + markers), **Motion** (UI tween presets +
  sequence + stagger), **Motion3D** (CFrame tween + waypoint path + spin/float),
  **Ragdoll** (Motor6D↔BallSocket toggle).

### Notes
- Phases 17–21 (hardening, foundation, net/state, monetization, anti-cheat durability)
  predate this changelog; see the git history.
- All hardcoded operational values moved to `Gaxia.Config` (server-side config surface).
- Tooling track (Rojo migration, CI, scaffolding CLI, Companion Plugin) is tracked
  separately in `ROADMAP.md` as the MCP/tooling/DX layer.
