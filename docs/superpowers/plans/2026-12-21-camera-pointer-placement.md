# Camera rig, Pointer and Placement upgrade (set C) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Give Gaxia a fixed-angle camera rig, a mouse/touch pointer helper (tap, drag, pinch/wheel zoom,
grabbers), and a Placement upgrade (areas with yaw, zones per object type, Move keeping the id, rules
shared by client and server, a client view and a ghost).

**Architecture:** Each piece keeps its logic in a pure module under `Shared/` so the headless harness can
test it: `Shared/PlacementRules`, `Shared/PointerGestures`, `Shared/CameraRigMath`. The live modules
(`Lib/PlacementService`, `Client/Pointer`, `Client/CameraController`, `Client/PlacementClient`) wire those
to data, `UserInputService` and the camera. Placement replicates to clients through `Gaxia.State`.

**Tech Stack:** Luau (`--!strict`), Roblox, the Gaxia repo tools (`tools/run-game.mjs` on Lune, `tools/packages.mjs`,
`tools/check-architecture.mjs`, `tools/gen-api.mjs`, `tools/check-playbooks.mjs`), gaxia-rbx-tools for Studio.

**Spec:** `docs/superpowers/specs/2026-12-21-camera-pointer-placement-design.md` (approved 2026-12-21).

## Global Constraints

- Framework rules: `playbooks/framework/change-the-framework.md` and `add-a-service.md`. A module body only
  defines things; Init is synchronous; requires are static at the top (R6), and `ReplicatedState` stays out
  of a Lib module's top (R7): require it inside a function and add a `LAZY_ALLOW` entry for
  `Lib/PlacementService.lua` in `tools/check-architecture.mjs`, as RoundService has.
- `--!strict`, typed, and a comment above each public function. The comment becomes its API text.
- Client-only modules return a typed empty shell on the server (`({} :: any) :: T`), like
  `CameraController`.
- Existing Placement API and saves keep working: `AssignPlot`, `GetPlot`, `DefineObject` with only
  `Footprint`, `CanPlace`/`Place` with the old arguments, `Remove`, `GetPlacements`, `Rebuild`, `OnPlace`,
  `OnRemove`, `SnapToGrid`, `WorldToCell(plot, …)`, `CellToWorld(plot, …)`. Saved records without `area`
  read as area `"Main"`.
- Defaults from the spec: `DragPixels = 10`, `TapSeconds = 0.3`, `WheelStep = 0.1`, rig `Fov = 40`, rig
  render step at `Enum.RenderPriority.Camera.Value + 1`, rotations only 0/90/180/270.
- Pointer settings live in the Pointer module (`Pointer.Configure`), not in server `Config`, because
  clients cannot read `ServerStorage`. Task 7 updates the spec's Config line to match.
- Work in the LF worktree `C:\dev\gax-pkg\setc-wt` (`core.autocrlf=false`). Before editing
  `src/ReplicatedStorage/__GaxPkgs/init.lua` or `Packages.lua`, read the agent board, merge `upstream/master`
  and claim them.
- Windows check env: `LUAU_AST=C:/Users/chaho/AppData/Local/Temp/claude/s/152775433196/scratchpad/luau744/luau-ast.exe`.
  For type checks: `LUAU_LSP=C:/dev/machine/tools/luau-lsp-1.70.0/luau-lsp.exe`,
  `ROBLOX_DEFS=C:/Users/chaho/AppData/Local/Temp/claude/s/152775433196/scratchpad/globalTypes.d.luau` and
  `ROJO=C:/Users/chaho/.rokit/tool-storage/rojo-rbx/rojo/7.8.1/rojo.exe`.
- Framework checks after each task that changes `src/`: `node tools/packages.mjs fix && node tools/packages.mjs check && node tools/check-architecture.mjs && node tools/gen-api.mjs && node tools/gen-api.mjs --check`.
  Each must print its ✓ or `0 violation(s)` line.

## Review Focus

1. Ghost green where the server refuses: client `CanPlace` and server `CanPlace` must agree on the same
   data, including a yawed area and zones (Task 5, `[Agree] ok`).
2. A game already using `AssignPlot` + old saves: after the upgrade, its placements load as `"Main"` and
   `Rebuild` fires them (Task 2).
3. A move to a bad cell must change nothing: same id, same cell, no save, no `OnMove` (Task 2).
4. A press that the UI took, then a drag, must produce no pointer events and no camera pan (Task 3).
5. Base-battle's row B plot is turned 180°. `CellToWorld` with a 180° area and a rotated 2×3 footprint
   must land on the right world cells, and `WorldToCell` must invert it (Task 1).

---

### Task 1: Shared placement rules

**Files:**
- Create: `src/ReplicatedStorage/__GaxPkgs/Shared/PlacementRules.lua`
- Test: `tools/harness/tests/placement-rules/` (`expect.json`, `game/ServerScriptService/Rules.server.lua`)

**Interfaces:**
- Produces:
  ```lua
  export type Rect = { X: number, Z: number, W: number, D: number }
  export type Area = { CFrame: CFrame, Cells: Vector2, CellSize: number, Zones: { [string]: { Rect } }? }
  export type ObjectDef = { Footprint: Vector2, Areas: { string }?, Zones: { string }? }
  export type Placement = { id: string, objectId: string, gx: number, gz: number, rot: number, area: string }
  export type RulesState = { areas: { [string]: Area }, objects: { [string]: ObjectDef }, placements: { Placement } }
  PlacementRules.MAIN = "Main"
  PlacementRules.Footprint(def: ObjectDef?, rot: number): (number, number)       -- 90/270 swap; nil def → 1×1
  PlacementRules.Check(state: RulesState, objectId: string, area: string, gx: number, gz: number, rot: number, ignoreId: string?): (boolean, string)
  PlacementRules.CellToWorld(area: Area, gx: number, gz: number, fw: number, fd: number, rot: number): CFrame  -- footprint centre, yaw = area yaw + rot
  PlacementRules.WorldToCell(area: Area, worldPos: Vector3): (number, number)
  ```
- `Check` reasons, tested in this order: `"bad rotation"`, `"no area"`, `"unknown object"`,
  `"area not allowed"`, `"out of bounds"`, `"outside zone"`, `"overlap"`, then `true, "ok"`. Overlap
  counts only placements in the same area, skipping `ignoreId`. A footprint is inside a zone when every
  cell lies in some rect of one of the object's listed zones.

- [ ] **Step 1: Write the failing test** `placement-rules` (`"framework": false` is wrong here: it needs the
  module, so use the default). It prints `[Rules] ok` or `[Rules] FAIL: <case>`. Cases:
  - Footprint `2×3` at rot 90 → `3, 2`; rot 45 → `Check` gives `"bad rotation"`.
  - Area `Main` 40×40, CellSize 4, zone `Beach = {{X=0,Z=0,W=40,D=6}}`; object `Boat {Footprint 3×3, Zones {"Beach"}}`.
    At `(0,0)`: ok. At `(0,4)`: `"outside zone"` (rows 4–6, row 6 outside).
  - Ring zone made of 4 rects around a 20×20 inner block in a 22×22 area. A `Deco` (Zones nil) at the
    corner `(0,0)` is ok. A `House` with `Zones {"Inner"}` at `(0,0)` gives `"outside zone"`.
  - Overlap: a placement `p_1` at `(0,0)`; a new one at `(1,1)` gives `"overlap"`; with `ignoreId = "p_1"`
    it is ok. The same cell in another area is ok.
  - `Areas = {"Island1"}` used in area `Main` gives `"area not allowed"`; an unknown area name gives
    `"no area"`; an unknown objectId gives `"unknown object"`.
  - Yaw: area `CFrame = CFrame.new(100,0,100) * CFrame.Angles(0, math.pi, 0)`, CellSize 4. A `2×3` at rot 90 at
    `(5,7)`: `CellToWorld` position equals the hand-computed point, within 1e-4. `WorldToCell` of the
    centre of cell `(5,7)` returns `5, 7`.
- [ ] **Step 2: Run it.** `node tools/run-game.mjs --game tools/harness/tests/placement-rules/game --seconds 5`.
  Expected: a require error (no module).
- [ ] **Step 3: Implement `PlacementRules`** with the Interfaces above. Pure: no services, no state.
- [ ] **Step 4: Run it; expect `[Rules] ok`, exit 0.**
- [ ] **Step 5: Commit** `feat(placement): shared placement rules with areas, zones and yaw`.

### Task 2: Server Placement: areas, Move, hidden placements, replication

**Files:**
- Modify: `src/ServerStorage/__GaxPkgs_Server/Lib/PlacementService.lua`, `tools/check-architecture.mjs` (`LAZY_ALLOW`)
- Test: `tools/harness/tests/placement-server/`

**Interfaces:**
- Consumes: Task 1 (`PlacementRules.*`, types re-exported from PlacementService).
- Produces (server, `GaxiaServer.Placement`):
  ```lua
  AssignArea(player: Player, name: string, area: Area): ()   -- fires OnPlace for saved placements of `name`
  RemoveArea(player: Player, name: string): ()               -- fires OnRemove(player, p, "area") for each; saves untouched
  GetAreas(player: Player): { [string]: Area }
  AssignPlot(player: Player, plot: Plot): ()                 -- = AssignArea(player, "Main", { CFrame = CFrame.new(plot.Origin), Cells = plot.Cells, CellSize = plot.CellSize })
  GetPlot(player: Player): Plot?                             -- the Main area as { Origin = CFrame.Position, Cells, CellSize }
  DefineObject(objectId: string, def: ObjectDef): ()
  CanPlace(player: Player, objectId: string, gx: number, gz: number, rot: number?, area: string?, ignoreId: string?): (boolean, string)
  Place(player: Player, objectId: string, gx: number, gz: number, rot: number?, area: string?): (string?, string?)
  Move(player: Player, id: string, gx: number, gz: number, rot: number?, area: string?): (boolean, string?)  -- rot/area default to the placement's current ones; unknown id → false, "unknown id"
  Remove(player: Player, id: string): boolean                -- OnRemove(player, p, "removed")
  GetPlacements(player: Player): { Placement }               -- assigned areas only; each has `area`
  Rebuild(player: Player): number                            -- assigned areas only
  OnPlace: Signal<Player, Placement>; OnRemove: Signal<Player, Placement, string>; OnMove: Signal<Player, Placement, Placement>  -- (player, new, previous)
  ```
- Replication: a state container `Placement_<UserId>` with table keys `Areas` (each area as
  `{ cf = {12 numbers from CFrame:GetComponents()}, cells = {x, z}, size = n, zones = … }`) and
  `Placements` (list of `Placement`, assigned areas only). It is written after each assign, remove-area,
  place, move and remove, and destroyed on PlayerRemoving. Object defs go in one container
  `Placement__Objects`, key `Objects`, written by `DefineObject`.

- [ ] **Step 1: Write the failing test** `placement-server` (one player; scenario not needed). It prints
  `[PlacementServer] ok`. Cases:
  - Old save: before `AssignPlot`, `Data.Set(player, "Placements", { __seq = 1, p_1 = { objectId = "House", gx = 0, gz = 0, rot = 0 } })`.
    Then `AssignPlot` (8×8, CellSize 4) and `Rebuild`. `OnPlace` fires once with `area == "Main"`.
    `GetPlot(player).Origin` equals the plot Origin.
  - `Move("p_1", 3, 3)` returns true, keeps id `p_1`, fires `OnMove` once with previous `(0,0)`, and
    `GetPlacements` shows `(3,3)`.
  - Move into another placement's cells returns `false, "overlap"`. The data is unchanged (same table
    contents and no `OnMove`), counted with a `DataManager.Set` call counter.
  - `Move("p_9", …)` returns `false, "unknown id"`.
  - `AssignArea("Island2", …)`, then `Place` there, then `RemoveArea("Island2")`. `OnRemove` fires with
    `"area"`, `GetPlacements` no longer lists it, and the saved data still has it. `AssignArea("Island2")`
    again fires `OnPlace` for it.
  - `Remove("p_1")` fires `OnRemove(..., "removed")`.
  - The state container `Placement_<UserId>` exists, its `Placements` matches `GetPlacements` after each
    step, and it is gone after the player leaves (use `harness` kick/leave as `round-players` does).
- [ ] **Step 2: Run it; expect FAIL** (`node tools/run-game.mjs --game tools/harness/tests/placement-server/game --seconds 10`).
- [ ] **Step 3: Implement.** Areas per player in a table; records gain `area` (missing → `"Main"`);
  `CanPlace` builds a `RulesState` from the player's assigned areas, the object defs and the saved
  placements in assigned areas, then calls `PlacementRules.Check`. Keep the old pure helpers exactly as
  they are.
- [ ] **Step 4: Run `placement-server` and `placement-rules`; expect both ok.** Also run
  `node tools/run-game.mjs --self-test`, which must show every existing case passing.
- [ ] **Step 5: Framework checks** (Global Constraints line). `check-architecture` must show
  `0 violation(s)` with the new `LAZY_ALLOW` entry.
- [ ] **Step 6: Commit** `feat(placement): named areas, zones, Move and client replication`.

### Task 3: Pointer package

**Files:**
- Create: `src/ReplicatedStorage/__GaxPkgs/Shared/PointerGestures.lua` (pure), `src/ReplicatedStorage/__GaxPkgs/Client/Pointer.lua`
- Modify: `Packages.lua` (new package **Pointer**, Category "Client systems", Description "Tap, drag and pinch/wheel zoom for mouse and touch, with grabbers.",
  `Replicated = { "Client/Pointer", "Shared/PointerGestures" }`, `Requires = {}`), `src/ReplicatedStorage/__GaxPkgs/init.lua` (client key `Pointer = "Pointer"` and its type line)
- Test: `tools/harness/tests/pointer-gestures/`

**Interfaces:**
- Produces (pure):
  ```lua
  export type GestureEvent = { kind: "Tap" | "DragStart" | "Drag" | "DragEnd", pos: Vector2, delta: Vector2?, owner: string? }
  PointerGestures.new(dragPixels: number, tapSeconds: number): Tracker
  Tracker:Begin(pos: Vector2, t: number, owner: string?): { GestureEvent }   -- ignored (returns {}) while blocked
  Tracker:Move(pos: Vector2, t: number): { GestureEvent }
  Tracker:End(pos: Vector2, t: number): { GestureEvent }
  Tracker:Claim(owner: string, pos: Vector2): { GestureEvent }  -- DragEnd for the old owner if it was dragging; later events carry the new owner
  Tracker:CancelForPinch(): { GestureEvent }    -- ends the press (DragEnd if dragging), then blocks Begin
  Tracker:SetFingers(n: number): ()             -- n == 0 unblocks
  ```
- Produces (`Gaxia.Pointer`, client): `Tap(pos, owner)`, `DragStart(pos, owner)`, `Drag(pos, delta, owner)`,
  `DragEnd(pos, owner)`, `Zoom(factor, pos)`, `Hover(pos)`; `AddGrabber(name: string, fn: (Vector2) -> boolean, priority: number?): () -> ()`
  (a higher priority is asked first, default 0); `Claim(name: string): ()`;
  `Configure(opts: { DragPixels: number?, TapSeconds: number?, WheelStep: number? }): ()`;
  `SetEnabled(on: boolean): ()`; `IsEnabled(): boolean`; `ToWorldPlane(screenPos: Vector2, y: number): Vector3?`
  (nil when the ray is parallel or points away); `Raycast(screenPos: Vector2, params: RaycastParams?): RaycastResult?`.
- Zoom factor multiplies the camera distance:
  - Wheel up (`Position.Z > 0`) gives `1 - WheelStep`, and wheel down gives `1 + WheelStep`.
  - A pinch gives `lastScale / scale`, so spreading the fingers brings the camera closer.
- Grabber `fn` gets the press position and must not yield. A grabber that errors counts as false and
  warns once.

- [ ] **Step 1: Write the failing test** `pointer-gestures` (a client LocalScript requiring
  `Shared.PointerGestures` directly; prints `[Gestures] ok`). With `new(10, 0.3)`:
  - Begin at t=0, End 4 px away at t=0.2 → one `Tap`.
  - Begin, Move 11 px at t=0.1 → `DragStart` then `Drag` with delta; End → `DragEnd`.
  - Begin, no move, End at t=0.5 → no events.
  - Begin with owner `"ghost"` → every event carries `owner == "ghost"`.
  - Mid-drag `Claim("ghost")` → `DragEnd` with the old owner nil, and the next `Drag` has owner `"ghost"`.
  - `CancelForPinch()` mid-drag → `DragEnd`; then `Begin` returns `{}` until `SetFingers(0)`.
  - Review Focus 4: a press the UI took never reaches the tracker. That is wired in `Client/Pointer`: it
    checks `gameProcessed` before `Begin`, and Task 6 covers it in Studio.
- [ ] **Step 2: Run it; expect FAIL.**
- [ ] **Step 3: Implement `PointerGestures`** per the Interfaces. Then implement **`Client/Pointer`**:
  - Connect `UserInputService.InputBegan/InputChanged/InputEnded` for MouseButton1, Touch and
    MouseWheel, and `TouchStarted/TouchEnded` for finger counting and `TouchPinch` for pinch.
  - Skip `gameProcessed` presses.
  - Ask the grabbers at Begin.
  - Fire the signals from the tracker's events.
  - Fire `Hover` on mouse movement with no button held.
- [ ] **Step 4: Run it; expect `[Gestures] ok`.** Run `node tools/run-game.mjs --quiet --players 1`; expect
  exit 0 with Pointer loaded on the client.
- [ ] **Step 5: Framework checks.**
- [ ] **Step 6: Commit** `feat(pointer): tap, drag, pinch and wheel for mouse and touch`.

### Task 4: Camera rig

**Files:**
- Create: `src/ReplicatedStorage/__GaxPkgs/Shared/CameraRigMath.lua` (pure)
- Modify: `src/ReplicatedStorage/__GaxPkgs/Client/CameraController.lua`, `Packages.lua` (Camera: Description
  "Camera shake, FOV tweens and a fixed-angle camera rig with pan and zoom.", add `Shared/CameraRigMath`
  to `Replicated`)
- Test: `tools/harness/tests/camera-rig/`

**Interfaces:**
- Produces (pure):
  ```lua
  CameraRigMath.BaseDistance(viewWidth: number, fovDeg: number, aspect: number): number  -- (viewWidth/2) / (tan(fov/2) * aspect)
  CameraRigMath.PanStuds(screenDelta: Vector2, distance: number, fovDeg: number, viewportY: number, pitchDeg: number): Vector2
      -- k = 2·distance·tan(fov/2)/viewportY; X = -delta.X·k; Y(forward) = delta.Y·k / sin(pitch), and 0 when pitch < 1°
  CameraRigMath.Clamp(focus: Vector3, bounds: { Min: Vector3, Max: Vector3 }): Vector3  -- clamps X and Z, keeps Y
  CameraRigMath.CameraCFrame(focus: Vector3, pitchDeg: number, yawDeg: number, distance: number): CFrame  -- looks at focus
  ```
- Produces (`Gaxia.Camera`, client), as in the spec:
  - `StartRig(config: RigConfig): ()`, `StopRig(): ()`, `IsRigRunning(): boolean`
  - `Pan(screenDelta: Vector2): ()`
  - `SetFocus(v: Vector3): ()`, `GetFocus(): Vector3`
  - `SetZoom(z: number): ()`, `GetZoom(): number`
  - `RigChanged: Signal<Vector3, number>`, which gives the focus and the distance in studs
  ```lua
  export type RigConfig = { Pitch: number, Yaw: number, Fov: number?, Focus: Vector3?,
      Follow: (BasePart | () -> Vector3)?, Bounds: ({ Min: Vector3, Max: Vector3 } | (Vector3) -> Vector3)?,
      Zoom: { Min: number, Max: number, Start: number }, ViewWidth: number?, Smoothing: number?, UsePointer: boolean? }
  ```
- Rules:
  - With `ViewWidth`, the zoom is a factor of `BaseDistance(…, ViewportSize.X/ViewportSize.Y)`. It is
    recomputed on `ViewportSize` changes and keeps the factor.
  - `Pan` moves the focus along the yawed ground axes and then clamps it.
  - `UsePointer` (default true when `script.Parent:FindFirstChild("Pointer")` exists) connects `Drag` with
    owner nil to `Pan` and `Zoom` to the zoom. It disconnects on `StopRig`.
  - The Pointer module is found by a top-level `FindFirstChild`. If `check-architecture` flags the
    conditional require, add a `DYNAMIC_ALLOW` entry with a comment.
  - While the rig runs, it adds the shake offset after setting the CFrame, and the existing RenderStepped
    shake returns early.
  - `StopRig` restores the saved `CameraType` and `FieldOfView`.

- [ ] **Step 1: Write the failing test** `camera-rig` (prints `[Rig] ok`). Math cases:
  - `BaseDistance(60, 40, 16/9)` and `(60, 40, 4/3)`: the width seen at each distance is 60 within 1e-6.
  - `PanStuds(Vector2.new(10, 0), 90, 40, 540, 50)`.X equals `-10·2·90·tan(20°)/540`.
  - `PanStuds` at pitch 0 returns finite numbers with Y 0 (Review: no divide by zero).
  - `Clamp` keeps Y, and equal Min/Max Z pins Z (a one-axis pan).
  - `CameraCFrame` LookVector points at the focus.

  Live cases, in a client script:
  - `StartRig{Pitch=50, Yaw=0, Focus=Vector3.zero, Zoom={Min=40,Max=140,Start=90}}` → after one render
    step, `CameraType` is Scriptable and the camera is 90 studs from the focus.
  - `Pan` clamps to Bounds.
  - `SetZoom(200)` clamps to 140.
  - `StopRig` restores `CameraType` and FOV.
  - `Shake(2, 0.2)` while the rig runs raises no error.
- [ ] **Step 2: Run it; expect FAIL.**
- [ ] **Step 3: Implement** `CameraRigMath`, then the rig in `CameraController` (BindToRenderStep name
  `"GaxiaCameraRig"`; smoothing `1 - exp(-Smoothing·dt)` when `Smoothing > 0`).
- [ ] **Step 4: Run `camera-rig` and `pointer-gestures`; expect both ok.** Run the self-test.
- [ ] **Step 5: Framework checks.**
- [ ] **Step 6: Commit** `feat(camera): fixed-angle camera rig with pan, zoom and screen-width framing`.

### Task 5: Client Placement view and ghost

**Files:**
- Create: `src/ReplicatedStorage/__GaxPkgs/Client/PlacementClient.lua`
- Modify: `Packages.lua` (Placement: `Replicated = { "Shared/PlacementRules", "Client/PlacementClient" }`,
  `Requires = { "Data", "Pointer" }`), `src/ReplicatedStorage/__GaxPkgs/init.lua` (client key
  `Placement = "PlacementClient"` and its type line)
- Test: `tools/harness/tests/placement-client/`

**Interfaces:**
- Consumes: Task 1 (`PlacementRules`), Task 2 (containers `Placement_<UserId>`, `Placement__Objects`),
  Task 3 (`Pointer.AddGrabber`, `Pointer.Claim`, `Hover`, `Tap`, `Drag`, `ToWorldPlane`).
- Produces (`Gaxia.Placement`, client):
  - `GetAreas(): { [string]: Area }`
  - `GetPlacements(): { Placement }`
  - `Changed: Signal<()>`
  - `CanPlace(objectId: string, gx: number, gz: number, rot: number?, area: string?, ignoreId: string?): (boolean, string)`
  - `Ghost.new(opts: GhostOptions): Ghost`
  ```lua
  export type GhostOptions = { ObjectId: string?, Area: string?, Rot: number?, MoveId: string?, Size: Vector3?,
      Model: Model?, FromPress: boolean?, ExtraCheck: ((string, number, number, number) -> (boolean, string?))? }
  Ghost:Rotate(): ()                       -- +90°
  Ghost:SetCell(area: string, gx: number, gz: number): ()
  Ghost:Get(): (string, number, number, number, boolean, string)   -- area, gx, gz, rot, valid, reason
  Ghost:Destroy(): ()
  Ghost.Changed: Signal<string, number, number, number, boolean, string>
  ```
- Rules:
  - `MoveId`: the ghost starts at that placement's cell, area and rot, and uses its object. It checks
    with `ignoreId = MoveId`.
  - Validity is `PlacementRules.Check`, then `ExtraCheck`. `ExtraCheck`'s reason wins only when the rules
    pass.
  - The pointer follows the plane at the area's Y. The ghost picks the cell under the pointer in the
    first allowed area that contains it.
  - The ghost's grabber name is `"PlacementGhost"`. `FromPress` calls `Pointer.Claim("PlacementGhost")`.
  - On the server the module is an empty typed shell.

- [ ] **Step 1: Write the failing test** `placement-client` (server: AssignArea `Main` with a yaw and zone
  `Beach`, `Island1` with `Inner`/`Ring`, objects `Boat`, `House`, `Deco`, a few placements; client prints
  `[ClientView] ok` and `[Agree] ok`):
  - The client `GetAreas`/`GetPlacements` match the server's (areas compared by CFrame components).
  - `Changed` fires after the server's next `Place`.
  - **Agree** (Review Focus 1): the server writes the results of `CanPlace` for every cell of both areas,
    for `Boat`/`House`/`Deco`, at rot 0 and 90, into a test-only state key. The client computes its own
    and compares: zero differences.
  - Ghost: `Ghost.new{ObjectId="House"}`, then `SetCell("Island1", 0, 0)`. `Get` returns
    `valid == false, reason == "outside zone"`. `SetCell` on an inner free cell gives valid. `Rotate`
    gives rot 90. `MoveId` ignores its own cells. `ExtraCheck` returning `false, "cost"` gives reason
    `"cost"` on an otherwise valid cell. `Destroy` removes its part.
- [ ] **Step 2: Run it; expect FAIL.**
- [ ] **Step 3: Implement** the view (read both containers, decode CFrames, fire `Changed` on table
  changes) and the ghost: a part `(fw·CellSize, 1, fd·CellSize)` or a clone of `Model` (Anchored,
  CanCollide/CanQuery/CanTouch false, Transparency 0.5), coloured green `0,200,90` or red `220,50,50`.
- [ ] **Step 4: Run every placement test, `pointer-gestures` and `camera-rig`; expect all ok.** Run the
  self-test and `node tools/run-game.mjs --quiet --players 3` (exit 0).
- [ ] **Step 5: Framework checks.**
- [ ] **Step 6: Commit** `feat(placement): client view and placement ghost`.

### Task 6: Studio check in the DEV place

**Files:** none in the repo, unless a check finds a bug. Then fix it in the owning task's files, with a
harness test where possible.

- [ ] **Step 1: Claim** `studio:DEV` on the agent board.
- [ ] **Step 2: Sync** this worktree into DEV with `script sync`. DEV holds master, and these worktrees
  carry no `.gaxia-sync.json`, so expect `no_base` conflicts. Compare the Studio source hashes with git
  (`git show upstream/master:<file>`) before passing `overwrite_studio`. Use only the paths that match
  master.
- [ ] **Step 3: Build a temporary test scene.** Use the Studio tools in Edit mode:
  - Folder `Workspace.SetCTest` with a 40×40-cell Baseplate plot (CellSize 4).
  - A Script that assigns `Main`, with zone `Beach` rows 0–5, and `Island1`, with `Inner`/`Ring`, to the
    player on join. It defines `Boat` (Beach), `House` (Inner) and `Deco`, and handles a `Net` remote
    `SetCTest` that calls `Move`/`Place`.
  - A LocalScript that starts the rig (`Pitch 50, Zoom 40–140 start 90, ViewWidth 120, Bounds` around the
    plot) and makes a `House` ghost.
- [ ] **Step 4: Play-test with `playtest run`.** Drive it with `client_code` and VirtualInput
  (`virtual_pointer: true`), never the owner's mouse. Return numbers for each check:
  - **Tap and drag:** a tap fires `Tap` and does not pan. A drag of 50 px pans by
    `PanStuds(...)` within 10%.
  - **UI press:** a drag that starts on a TextButton moves neither the camera nor the ghost (Review
    Focus 4).
  - **Wheel:** changes `GetZoom` and stays within the limits.
  - **Building drag:** a drag that starts on the ghost moves the ghost, and the focus stays the same.
  - **Ghost colour:** goes red on an occupied cell and on Beach, and green on a free inner cell.
  - **Move after rejoin:** confirm through the remote, then `GetPlacements` keeps the id after a rejoin
    (stop, then `playtest run` again with Data in Studio).
  - **Screen width:** with `ViewWidth` the world width seen is equal at viewport 844×390 and 1024×768,
    within 2%. Set it by `resize`, or compute it from `ViewportSize` in the client.
  - **Shake:** `Shake(2, 0.3)` while the rig runs shows no red errors.
  - **Pinch:** check it on the Device Simulator if VirtualInput can't make a pinch. If neither can, say so
    in the report.
- [ ] **Step 5: Clean up.** Delete `Workspace.SetCTest`, the test scripts and the remote. Put DEV back on
  master by syncing an LF checkout of `upstream/master`. Release the sync and the board claim.
- [ ] **Step 6: Commit fixes** (if any) as `fix(<package>): …` with their tests.

### Task 7: Playbook and docs

**Files:**
- Create: `playbooks/game/top-down-camera-and-building.md` (template `playbooks/TEMPLATE.md`)
- Modify: `AGENTS.md` (router row), `MANUAL.md` (§8.38 Placement update; a new Camera rig + Pointer
  section next to it), `CHANGELOG.md` (`## Unreleased`), the spec (`### Config` → "Pointer settings are set
  with `Pointer.Configure`; there is no server Config for them, because clients cannot read
  `ServerStorage`.")

- [ ] **Step 1: Write the playbook.** It runs in an empty Baseplate:
  - A server Script builds a plot with a beach zone, assigns the area, defines objects, and handles a
    `Net` remote. The remote checks the request types and the game's own rule (a coin cost through a
    leaderstat), then calls `Placement.Place` or `Placement.Move`.
  - A LocalScript starts the rig with `ViewWidth`, uses `Pointer.Tap` to select a building, makes a ghost
    for build or move (`FromPress` when dragging a selected building), and shows a PLACE/CANCEL bar.
  - "Check that it works" lists the Output lines and the Studio checks.
- [ ] **Step 2: AGENTS.md row:** "top-down camera, drag to pan, pinch zoom, place and move buildings on a
  grid / กล้องมุมบน, ลากเลื่อน, ซูม, วางและย้ายอาคาร" → `game/top-down-camera-and-building`.
- [ ] **Step 3: MANUAL and CHANGELOG.** The CHANGELOG notes the two behaviour changes. `CanPlace` now
  refuses objects that were never defined (`"unknown object"`). `OnRemove` gets a third argument.
- [ ] **Step 4: Run** `node tools/check-playbooks.mjs --v2 --run playbooks/game/top-down-camera-and-building.md`
  with the type env set, and `node tools/check-playbooks.mjs --no-types --run`. Expected: `0 problem(s)`.
- [ ] **Step 5: Full checks:** the framework checks, `node tools/check-architecture.mjs --complete`, the
  self-test, and `node tools/run-game.mjs --quiet --players 3`.
- [ ] **Step 6: Commit** `docs(placement): top-down camera and building playbook, manual, changelog`.
