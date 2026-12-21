# Camera rig, Pointer and Placement upgrade (feature set C) — design

Status: draft for the owner's approval (2026-12-21).

## Why

Three of the owner's games wrote their own Scriptable camera and their own mouse/touch handling:

- **dragon-city** (`src/StarterPlayerScripts/Blockout/Controls.client.luau`): a top-down camera with free pan and zoom, tap
  to select, and drag that moves a building instead of the camera.
- **mad-arrow / Stairhold**: a side view that pans on one axis.
- **soul-knight**: a camera that follows the player and shakes.

dragon-city and mad-arrow each wrote the same "press, move more than 10 px = drag, else tap" code.
Gaxia's `Camera` only has `Shake` and FOV tweens, and `Input` only binds keys. Nothing in Gaxia handles
taps, drags, pinch or the mouse wheel.

Two games also need more from `Placement`: **dragon-city** and **base-battle**, the base defence game the
owner named. Both move a building and keep its id. dragon-city has up to 4 islands per player, and
base-battle has one 40×40 plot. Both have rules per object type: in dragon-city, decorations may go
around the island edge but buildings only inside (decision #23); in base-battle, landing craft go only on
the beach rows. Both preview with a green/red ghost that uses the same rule the server checks.

Today `Placement` has one plot per player, an axis-aligned grid with no rotation of the plot, no move
(`Place` + `Remove` gives a new id), no way to ignore the moved object's own cells, and no client side.

## Goals

- A **camera rig**: fixed pitch and yaw, free pan or follow a target, pan bounds, zoom limits, optional
  smoothing. It frames by a wanted world width, so phones and tablets see the same area. It works with
  the existing `Shake`.
- A **pointer helper** that reports Tap, DragStart, Drag, DragEnd and Zoom the same way for mouse and
  touch, ignores presses the UI already took, and lets game code take a drag (a building) so the camera
  does not pan.
- **Placement**:
  - **Areas:** several named areas per player, each with its own position, yaw, size and cell size.
  - **Zones:** each object type says which areas and zones it may use.
  - **Move:** keeps the id and ignores the object's own cells.
  - **Shared rules:** one rule set that client and server both run.
  - **Client:** a client view of the player's areas and placements, and a ghost controller that moves
    by tap and by drag.
- Existing games that use `Placement.AssignPlot`/`Place`/`Remove`/`Rebuild` keep working, and so do
  their saved data.

## Non-goals

- Moving dragon-city or base-battle onto Gaxia, and importing their saves. The owner decided this round
  is Gaxia only (2026-12-21): the two games are the source of the requirements, and the work is proved in
  a test scene in the DEV place.
- The game's UI: build menus, the PLACE/CANCEL bar, prices, the confirm button. Gaxia gives values and
  events, and the playbook shows one UI.
- Costs, build counts per HQ level, build timers, and who owns which island. These stay game rules, and
  the game checks them before `Place`/`Move`.
- Free-angle rotation, objects off the grid, areas that several players share.
- Gamepad panning, cutscene camera paths, first-person.
- Moving `Gaxia.Input` (Input Action System, merged in #15) or putting pointer gestures into it.

## Anti-goals

- A ghost that shows green where the server then refuses, or red where it would accept.
- The camera panning while the player drags a building, or panning when the press began on a UI button.
- A move that loses the building (removed, then the place fails) or gives it a new id.
- Breaking saved placements of a game already using `Placement`.
- A camera that fights Roblox's default camera after the rig stops.

## Constraints

- **Framework rules:** `playbooks/framework/change-the-framework.md`, `add-a-service.md` and
  `check-architecture`. Run `packages.mjs check`, `gen-api --check`, `check-playbooks --v2 --run` and the
  headless self-test.
- **Code style:** `--!strict`, typed, documented. Client-only modules return a typed empty shell on the
  server.
- **Replication:** uses `Gaxia.State`. Its containers are visible to every client, which is fine:
  placements are visible as models anyway.
- **Coordination:** another session (feat/jecs) currently claims `src/ReplicatedStorage/__GaxPkgs/init.lua`
  and `Packages.lua`. Merge master before those edits and keep them small.
- **Headless harness:** it cannot simulate touch or pinch. Keep the pointer's tap/drag/pinch logic and the
  rig's maths in pure functions the harness can test. Check real input in Studio with VirtualInput.

## Approaches considered

| | What | Trade-off |
|---|---|---|
| **A. Extend the existing packages (chosen)** | Rig in `Gaxia.Camera`, new `Pointer` package, `Placement` gains areas, move, shared rules and a client side | Each game takes only what it uses; old Placement users keep working; three pieces to keep in step |
| B. One "BuildMode" package | Camera, pointer and placement in one | Simplest for base builders; games that need only the camera or the pointer pull in the rest, and a second placement system appears |
| C. Server pieces + playbook only | Placement server changes, camera and pointer as paste-in recipes | Least framework code; leaves the duplicated camera/pointer code, the main reason for set C |

## The design

### `Gaxia.Pointer` (new package `Pointer`, client)

One state machine over `UserInputService` (touch and mouse). It does not use `ContextActionService` or
IAS: those deliver actions, not screen positions over time.

- **Tap:** a press that moves at most `DragPixels` (default 10) and is released within `TapSeconds`
  (default 0.3). These are the numbers dragon-city uses.
- **Drag:** once a press moves more than `DragPixels`, `DragStart(pos)` fires, then `Drag(pos, delta)`
  each move and `DragEnd(pos)` on release. A press held past `TapSeconds` without moving is neither: it
  ends silently.
- **Zoom:** `Zoom(factor, screenPos)` for the mouse wheel (one notch = `WheelStep`) and for a two-finger
  pinch. A pinch cancels the press in progress, and no new press starts until every finger has lifted.
- **Hover:** `Hover(pos)` for mouse movement with no button down, so the ghost can follow the mouse on PC.
- **UI:** a press that `gameProcessed` reports as taken by the UI starts nothing.
- **Grabbers:** `Pointer.AddGrabber(name, fn(screenPos): boolean, priority?)` returns a disconnect handle.
  At press start the grabbers are asked in priority order; the first that returns true owns the press.
  `DragStart`, `Drag`, `DragEnd` and `Tap` carry `owner` (the grabber's name, or nil). The camera rig pans
  only drags with no owner.
- **Helpers:** `Pointer.ToWorldPlane(screenPos, y)`, a ray onto a horizontal plane at height y. dragon-city
  and mad-arrow both hit-test this way. `Pointer.Raycast(screenPos, params?)` hits parts.
- **Settings:** `Pointer.Configure({ DragPixels, TapSeconds, WheelStep })`. `Pointer.SetEnabled(on)` turns
  all events off, for walk mode or menus.
- **Taking a press over:** `Pointer.Claim(name)` makes `name` the owner of the press in progress (no-op
  when there is none). The previous owner gets `DragEnd(pos, oldOwner)` if it had a drag going.
- **Signals:** `Tap(pos, owner)`, `DragStart(pos, owner)`, `Drag(pos, delta, owner)`,
  `DragEnd(pos, owner)`, `Zoom(factor, pos)`, `Hover(pos)`. Every position is a screen position
  (Vector2, the same as `InputObject.Position`).

### `Gaxia.Camera` rig (Camera package, client)

New functions next to `Shake`/`SetFOV`:

- `Camera.StartRig(config)` saves the current `CameraType`, sets Scriptable, and drives the camera in
  `BindToRenderStep` at `Enum.RenderPriority.Camera.Value + 1`. `Camera.StopRig()` restores the saved
  type and FOV.
- **Config:**
  - `Pitch` (degrees down from horizontal; 0 is a side view) and `Yaw` (degrees).
  - `Fov` (default 40).
  - `Focus` (Vector3 start point) or `Follow` (BasePart, or `() -> Vector3`).
  - `Bounds` (`{ Min: Vector3, Max: Vector3 }` in world XZ, or a function that clamps the focus). Equal
    min and max on one axis gives a one-axis pan, like mad-arrow.
  - `Zoom = { Min, Max, Start }`: camera distance in studs.
  - `ViewWidth` (optional): the world width, in studs, that fits across the screen at zoom 1. The rig
    derives that base distance from `ViewWidth`, the FOV and the screen's aspect, so a 4:3 tablet sees
    the same width as a 19.5:9 phone, and recomputes it when the viewport changes (rotation, resize),
    keeping the zoom factor. With `ViewWidth`, `Zoom = { Min, Max, Start }` are **factors** of the base
    distance (for example 0.5, 1.5, 1), and `GetZoom`/`SetZoom` use factors. Without it they are studs.
    `RigChanged` always gives the distance in studs.
  - `Smoothing` (0 = none; otherwise the rate of `1 - exp(-rate·dt)`, the curve soul-knight uses).
  - `UsePointer` (default true when `Pointer` is installed): pan on drags with no owner, zoom on `Zoom`.
- **Control:** `Camera.Pan(screenDelta)`. It turns pixels into studs with dragon-city's formula
  (`2·distance·tan(fov/2)/viewportHeight`, the vertical part divided by sin(pitch)), so the ground
  follows the finger. Also `Camera.SetFocus(v3)`, `Camera.GetFocus()`, `Camera.SetZoom(d)`,
  `Camera.GetZoom()`, `Camera.IsRigRunning()`.
- **Signals:** `RigChanged(focus, zoom)`, at most once per frame, only when something moved.
- **Shake:** while the rig runs, the rig adds the shake offset itself after setting the camera. The
  current RenderStepped shake skips that frame, so the two never run in either order. Without the rig,
  Shake works as today.

### `Placement` (server `GaxiaServer.Placement`, shared rules, client `Gaxia.Placement`)

**Areas.** An area is
`{ CFrame: CFrame, Cells: Vector2, CellSize: number, Zones: { [string]: { Rect } }? }`.

- `CFrame` is the corner of cell (0,0): its position plus a yaw. That covers base-battle's row of plots
  turned 180° and dragon-city's islands in a ring.
- A `Rect` is `{ X: number, Z: number, W: number, D: number }` in cells.

The functions:

- `Placement.AssignArea(player, name, area)`
- `Placement.RemoveArea(player, name)`. Saved placements in that area stay saved, so a re-bought island
  keeps its buildings. While an area is not assigned, its placements are **hidden**:
  - `RemoveArea` fires `OnRemove(player, placement, "area")` for each of them, so the game despawns the
    models. A real `Remove` fires `OnRemove(player, placement, "removed")`. The third argument is new;
    old handlers that ignore it keep working.
  - `AssignArea` of a name that has saved placements fires `OnPlace` for each, as `Rebuild` does.
  - `Rebuild` and `GetPlacements` (server and client) include only placements whose area is assigned.
  - Hidden placements are not checked or counted. If an area comes back with fewer cells, placements now
    outside it are still fired and kept; the game may `Remove` them.
- `Placement.GetAreas(player)`
- `AssignPlot(player, plot)` stays and means `AssignArea(player, "Main", { CFrame = CFrame.new(plot.Origin), Cells = plot.Cells, CellSize = plot.CellSize })`.
  `GetPlot` returns the Main area as a `Plot`.

**Objects.** `DefineObject(id, { Footprint, Areas: { string }?, Zones: { string }? })`.

- `Areas`: the area names the object may use. nil means any.
- `Zones`: every footprint cell must lie in some rect of one of the listed zones of that area. nil means
  anywhere in the area.
- Examples: base-battle `LandingCraft = { Zones = { "Beach" } }`. In dragon-city each island is one area
  whose grid includes the edge, with zones `Inner` (the island) and `Ring` (around it). Buildings use
  `Zones = { "Inner" }`; decorations leave `Zones` nil, so they may go in both, and one overlap check
  covers buildings and decorations together. Overlap is never checked across areas, so areas must not
  overlap in the world.

**Rules** (`Shared/PlacementRules`, pure, used by server and client):

- `Footprint(def, rot)` (90/270 swap).
- `Check(state, objectId, area, gx, gz, rot, ignoreId?) -> (boolean, reason)`. The reasons are:
  `"no area"`, `"unknown object"`, `"area not allowed"`, `"out of bounds"`, `"outside zone"`,
  `"overlap"`, `"bad rotation"`.
- `CellToWorld(area, gx, gz, footprint, rot) -> CFrame` (centre of the footprint, yaw applied).
- `WorldToCell(area, worldPos) -> (gx, gz)`.

Overlap is counted per area. `rot` is 0, 90, 180 or 270, and anything else is refused.

**Placing and moving** (server):

- `CanPlace(player, objectId, gx, gz, rot?, area?, ignoreId?)` and
  `Place(player, objectId, gx, gz, rot?, area?)`. The new arguments are trailing, and area defaults to
  `"Main"`.
- `Move(player, id, gx, gz, rot?, area?) -> (boolean, string?)` keeps the id. It checks with
  `ignoreId = id`, saves once, and fires `OnMove(player, placement, previous)`. A failed check changes
  nothing.
- `Placement` records gain `area` (default `"Main"`). Saved data without it reads as Main, so old saves
  load unchanged.

**Replication.** The service keeps one state container per player, `Placement_<UserId>`. It holds the
player's areas (CFrame as 12 numbers) and placements, written on each assign, place, move and remove.
The container is removed when the player leaves.

**Client `Gaxia.Placement`:**

- `GetAreas()`, `GetPlacements()` and `Changed` (the local player's), read from the container.
- `CanPlace(objectId, gx, gz, rot?, area?, ignoreId?)` runs the same shared rules on that data. Object
  defs reach the client through the container (Footprint, Areas, Zones only).
- `Placement.Ghost.new({ ObjectId, Area?, Rot?, MoveId?, Size?, Model? })` starts a ghost: a
  semi-transparent box of the footprint, or a clone of `Model`, coloured green or red.
  - **Moves:** follows `Hover` on PC; a tap on a cell moves it there (click-move); a drag that starts on
    the ghost moves it with the finger (drag-move, through a Pointer grabber). It snaps to cells of the
    area under the pointer, among the areas the object may use.
  - **A drag already in progress:** `Ghost.new({ ..., FromPress = true })` takes the current press. It
    uses `Pointer.Claim(name)`, which hands an active press to a new owner; the old owner gets
    `DragEnd`. This lets a game start a move when the player drags a selected building, as dragon-city
    does.
  - **Methods:** `:Rotate()` (+90°), `:SetCell(area, gx, gz)`, `:Get() -> (area, gx, gz, rot, valid, reason)`,
    `:Destroy()`.
  - **Signals:** `Changed(area, gx, gz, rot, valid, reason)`.
  - **Extra check:** `ExtraCheck: (area, gx, gz, rot) -> (boolean, string?)`, so the game can add its
    own reason, such as cost or a building limit.
  - **What it doesn't do:** sending. Confirm and Cancel are the game's buttons, and the game sends
    `(area, gx, gz, rot)` to the server with its own `Net` remote. The playbook shows this.

### Packages (`Packages.lua`)

- New **Pointer** (Client systems): `Replicated = { "Client/Pointer" }`, no requirements.
- **Camera:** the description adds the camera rig. It gains no requirement: it uses `Pointer` only when
  `Pointer` is installed.
- **Placement:** `Replicated = { "Shared/PlacementRules", "Client/PlacementClient" }` is added. Requires
  `Data` and `Pointer`, because the ghost uses the pointer.
- **Loader keys:** `Gaxia.Pointer`, `Gaxia.Placement` (client). The keys follow the existing
  `Gaxia.Camera` / server `Placement`.

### Config

- Pointer settings are set with `Pointer.Configure`; there is no server Config for them, because clients cannot read
  `ServerStorage`. The defaults are `DragPixels = 10`, `TapSeconds = 0.3`, `WheelStep = 0.1`.
- No config for the rig. Its values come from `StartRig`.

### Tests (headless harness)

- **Pointer:** the press/move/release state machine, fed synthetic inputs. Cover tap vs drag, a hold
  that is neither, a press the UI took, grabber order and owner, a pinch cancelling a press, and no new
  press until all fingers lift.
- **Rig maths:** `ViewWidth` → distance for several aspects, pan pixels → studs, bounds clamping, one-axis
  bounds, and zoom limits.
- **Placement rules:** zones (rects, a ring), the 90/270 footprint swap, an area with yaw, overlap per
  area, `ignoreId`, and bad rotation.
- **Placement server:** move keeps the id and saves once; a failed move changes nothing; old saves
  without `area` load as Main; `RemoveArea` hides placements and keeps them; `AssignPlot` still works.
- **Replication:** the container matches after assign/place/move/remove; the client `CanPlace` matches
  the server's on the same data.

### Studio checks (VirtualInput, with the owner's mouse never used)

In the DEV place, a temporary test scene (a plot with a beach zone, an island with `Inner`/`Ring`, two
object types) that is removed after the checks:

- **Tap and drag:** they don't mix up, and a drag on a button doesn't pan.
- **Zoom:** a pinch on a touch device emulator zooms, and so does the wheel on PC.
- **Building drag:** the camera stays still while a building is dragged.
- **Same width:** a phone-size and a tablet-size viewport see the same `ViewWidth`.
- **Shake:** works on top of the rig.
- **Ghost:** goes red on overlap and outside a zone, and a confirmed move keeps the id after a rejoin.

### Playbooks and docs

- **New playbook** `game/top-down-camera-and-building`: rig + Pointer + a plot with zones + ghost + a
  PLACE/CANCEL bar + a `Net` remote that calls `Placement.Move`/`Place` after the game's own checks.
- **Also:** an AGENTS.md row, MANUAL §8.38 Placement update plus a new section for Camera rig and
  Pointer, and a CHANGELOG entry.

## Calls made without asking the owner (check these)

- The tap/drag thresholds default to dragon-city's numbers (10 px, 0.3 s).
- The ghost does not send anything to the server: the game owns the confirm button and the remote.
- Costs, limits and island ownership stay game code. `ExtraCheck` lets the ghost show them.
- Areas carry a yaw, and rotation stays in 90° steps.
- `RemoveArea` keeps the saved placements, so they come back with the area.
- The camera zooms by distance, not FOV, as dragon-city does.
- Placement now requires the Pointer package.
- One area per island with `Inner`/`Ring` zones, and no overlap check across areas.
- Hidden placements: removed area → `OnRemove(..., "area")`; area back → `OnPlace`; hidden ones are not
  listed or counted.
- `Pointer.Claim` and the ghost's `FromPress` let a move start from a drag on a placed building.
- With `ViewWidth`, zoom is a factor and survives a viewport change.
- The game is assumed to be base-battle. Its documents (`docs/GDD.md`, `docs/SYSTEMS.md`) set the
  placement needs.

## Left to the builder

- Private function names, the internal shape of the state container, and how the client finds it.
- Exact error and warning text, as long as it names the area and the object.
- Ghost material and colours, which must be clearly green and red.
- Whether `Hover` is throttled.
