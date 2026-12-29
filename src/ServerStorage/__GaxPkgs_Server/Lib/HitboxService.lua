--!strict
-- ─────────────────────────────────────────────────────────────
-- HitboxService.lua
-- Location: ServerStorage/__GaxPkgs_Server/Lib/HitboxService
-- Purpose : Hits judged by what the player saw, for players, NPCs and moving traps.
--           The player's client finds the hit on its own screen (Gaxia.Hitbox.Swing)
--           and sends only which thing and when. The server goes back to that moment
--           (at most Config.Hitbox.MaxRewind seconds) and checks the boxes itself.
--           Positions and their history come from Chrono (Shared/Chrono).
--
-- Access  : GaxiaServer.Hitbox  (server)
--   GaxiaServer.Hitbox.Define("Sword", { Size = …, Duration = 0.15, Cooldown = 0.5, OnHit = … })
--   local untrack = GaxiaServer.Hitbox.Track(enemy)
--   GaxiaServer.Hitbox.Track(saw, { OnTouch = function(player) … end })
-- See playbooks/game/hitboxes.md.
-- ─────────────────────────────────────────────────────────────
local Players           = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService        = game:GetService("RunService")

-- ── Dependencies (static requires only; see playbooks/framework) ──
local Shared       = ReplicatedStorage.__GaxPkgs.Shared
local Chrono       = require(Shared.Chrono)
local HitboxChrono = require(Shared.HitboxChrono)
local HitboxMath   = require(Shared.HitboxMath)
local Net          = require(Shared.NetService)
local Signal       = require(Shared.Signal)
local Trove        = require(Shared.Trove)
local Lifecycle    = require(script.Parent.ServiceLifecycle)
local Config       = require(script.Parent.Parent.Config)

-- ── Types ──

export type AttackDef = {
	Size: Vector3,
	Offset: CFrame?, -- from the attacker's HumanoidRootPart (default: centred on it)
	Delay: number?, -- seconds from the swing until it can hit (default 0)
	Duration: number, -- seconds it can hit
	Cooldown: number, -- seconds between two swings of one player
	CanUse: ((player: Player) -> boolean)?, -- the game's own rule: weapon in hand, not stunned
	OnHit: (player: Player, thing: Instance) -> (), -- once per thing per swing; `thing` is what Track got, or a character
}

export type TrackOptions = {
	Size: Vector3?, -- default: the part's size, Config.Hitbox.CharacterSize for a Humanoid, else the model's extents
	OnTouch: ((player: Player) -> ())?, -- the thing touched a living player; once until they part
}

type Attack = {
	name: string,
	size: Vector3,
	offset: CFrame,
	delay: number,
	duration: number,
	cooldown: number,
	canUse: ((Player) -> boolean)?,
	onHit: (Player, Instance) -> (),
}

type Tracked = {
	id: number,
	thing: Instance,
	player: Player?, -- whose character it is
	root: BasePart,
	size: Vector3,
	offset: CFrame, -- from the root to the middle of the box
	entity: any?, -- Chrono's record; nil for a player whose client doesn't run Chrono (yet)
	trove: any,
}

-- A tracked thing with OnTouch.
type Trap = {
	tracked: Tracked,
	onTouch: (Player) -> (),
	lastPosition: Vector3,
	jumpedAt: number, -- os.clock() of its last teleport
	seen: { [Tracked]: { trap: CFrame, body: CFrame, inside: boolean } }, -- the last frame, per character
}

type Swing = { attack: Attack, clock: number, at: number, hits: { [number]: boolean } }

type PlayerState = {
	ready: boolean, -- the client runs Chrono
	character: Tracked?,
	nextAt: { [string]: number },
	swing: Swing?,
	age: number, -- how old this player's picture of server things is, in seconds
	ageAt: number, -- os.clock() of the last report; 0 = none
	-- Position check. `trusted` is false while the player is judged by Roblox's position alone.
	trusted: boolean,
	speed: number, -- fastest the server saw this player move lately, studs/s
	lastPosition: Vector3?,
	farSince: number?, -- os.clock() since when Chrono's position is too far off
	pausedUntil: number?,
	heardAt: number, -- os.clock() of the last position update that was used
	updates: number, -- position updates since updatesFrom
	updatesFrom: number,
	trove: any,
}

local HitboxService = {}

-- (player, reason) when a swing or hit is refused: "unknown", "cooldown", "refused" (CanUse),
-- "no-swing", "untracked", "self", "repeat", "early", "late", "dead" or "reach". For debugging:
-- lag refuses honest hits too, so never punish a player for one.
HitboxService.OnRejected = Signal.new() :: Signal.Signal<Player, string>

-- ── Constants ──
local AGE_SMOOTHING   : number = 0.2
local AGE_EXPIRES     : number = 2    -- s without a report: the player's picture counts as current
local TELEPORT        : number = 20   -- studs in one frame
local TELEPORT_BLUR   : number = 0.1  -- s around a teleport in which the history shows it on its way
local CHECK_INTERVAL  : number = 0.1 -- s between two position checks
local SPEED_FADE      : number = 0.8 -- share of the measured speed kept per check: about a second to forget
local SILENT          : number = 0.25 -- s without an update: no more allowance for updates on their way
local FAR_TOO_LONG    : number = 0.5 -- s too far off before Chrono is paused for a player
local PAUSE           : number = 5   -- s
local MAX_UPDATES     : number = 40  -- position updates a second; more would push out the history (Chrono sends 20)
local NEAR            : number = 40   -- studs; farther apart than this plus both boxes, nothing can touch in a frame

-- ── State ──
local attacks : { [string]: Attack } = {}
local byId : { [number]: Tracked } = {}
local byThing : { [Instance]: Tracked } = {}
local players : { [Player]: PlayerState } = {}
local traps : { [Tracked]: Trap } = {}
local trapLoop : RBXScriptConnection? = nil
local lastId = 0
local attackFolder : Folder? = nil

-- ── Helpers ──

local function isFinite(n: any): boolean
	return type(n) == "number" and math.abs(n) < math.huge
end

local function isText(v: any): boolean
	return type(v) == "string"
end

local function isSize(v: any): boolean
	return typeof(v) == "Vector3" and v.X > 0 and v.Y > 0 and v.Z > 0 and v.Magnitude < math.huge
end

-- Runs a game callback on its own thread, so an error or a wait in it stops nothing else.
local function run(what: string, fn: (...any) -> ...any, ...: any): ()
	task.spawn(function(...)
		local ok, err = xpcall(fn, function(e)
			return debug.traceback(tostring(e), 2)
		end, ...)
		if not ok then
			task.spawn(error, `[Hitbox] {what}: {err}`, 0)
		end
	end, ...)
end

local function isAlive(thing: Instance): boolean
	local humanoid = thing:FindFirstChildOfClass("Humanoid")
	return humanoid == nil or humanoid.Health > 0
end

-- Chrono destroys the model of an entity it destroys, so take the model out first.
local function releaseEntity(tracked: Tracked): ()
	local entity = tracked.entity
	tracked.entity = nil
	if entity and not entity.destroyed then
		Chrono.Entity.SetModel(entity, nil, nil, true)
		Chrono.Entity.Destroy(entity)
	end
end

local function isTrusted(tracked: Tracked): boolean
	local state = tracked.player and players[tracked.player]
	return state == nil or state.trusted
end

-- Where a thing's root was at `renderTime` (a client's render time for it), at most MaxRewind
-- seconds ago; nil = now. Without Chrono's record: where the server has it now.
local function poseAt(tracked: Tracked, renderTime: number?): CFrame
	local entity = tracked.entity
	if entity == nil or entity.destroyed or not isTrusted(tracked) then
		return tracked.root.CFrame
	end
	if renderTime == nil then
		return Chrono.Entity.GetCFrame(entity) or tracked.root.CFrame
	end
	local serverTime = Chrono.ServerClock.ToServerTime(entity, renderTime, Config.Hitbox.MaxRewind)
	return (if serverTime then Chrono.Entity.GetAt(entity, serverTime) else nil) or tracked.root.CFrame
end

-- Where a thing of the server's was `ago` seconds ago.
local function poseAgo(tracked: Tracked, ago: number): CFrame
	local entity = tracked.entity
	if entity == nil or ago <= 0 then
		return tracked.root.CFrame
	end
	return Chrono.Entity.GetAt(entity, os.clock() - ago) or tracked.root.CFrame
end

local function pictureAge(state: PlayerState): number
	return if os.clock() - state.ageAt <= AGE_EXPIRES then state.age else 0
end

-- ── Tracking ──

local function forget(tracked: Tracked): ()
	if byId[tracked.id] ~= tracked then
		return
	end
	byId[tracked.id] = nil
	byThing[tracked.thing] = nil
	traps[tracked] = nil
	for _, trap in traps do
		trap.seen[tracked] = nil
	end
	tracked.trove:Destroy()
	releaseEntity(tracked)
	tracked.thing:RemoveTag(HitboxChrono.TAG)
	for _, name in { "HitboxId", "HitboxSize", "HitboxOffset" } do
		tracked.thing:SetAttribute(name, nil)
	end
end

local function remember(thing: Instance, root: BasePart, size: Vector3, offset: CFrame, player: Player?): Tracked
	lastId += 1
	local tracked : Tracked = {
		id = lastId, thing = thing, player = player, root = root, size = size, offset = offset, entity = nil, trove = Trove.new(),
	}
	byId[tracked.id] = tracked
	byThing[thing] = tracked
	thing:SetAttribute("HitboxId", tracked.id)
	thing:SetAttribute("HitboxSize", size)
	thing:SetAttribute("HitboxOffset", offset)
	thing:AddTag(HitboxChrono.TAG)
	tracked.trove:Connect(thing.Destroying, function()
		forget(tracked)
	end)
	return tracked
end

-- One frame of the traps: each is compared with every player at the moment that player saw it.
local function stepTraps(): ()
	if next(traps) == nil then
		if trapLoop then
			trapLoop:Disconnect()
			trapLoop = nil
		end
		return
	end
	local now = os.clock()
	for tracked, trap in traps do
		local position = tracked.root.Position
		if (position - trap.lastPosition).Magnitude > TELEPORT then
			trap.jumpedAt = now
		end
		trap.lastPosition = position
	end
	local entered : { { trap: Trap, player: Player } } = {}
	for player, state in players do
		local body = state.character
		if body == nil or not isAlive(body.thing) then
			continue
		end
		local age = pictureAge(state)
		local bodyPose = poseAt(body, nil) * body.offset
		for tracked, trap in traps do
			if math.abs(now - age - trap.jumpedAt) < TELEPORT_BLUR then
				trap.seen[body] = nil
				continue
			end
			local pose = poseAgo(tracked, age) * tracked.offset
			local last = trap.seen[body]
			if last == nil then
				last = { trap = pose, body = bodyPose, inside = false }
				trap.seen[body] = last
			end
			local reach = NEAR + (tracked.size.Magnitude + body.size.Magnitude) / 2
			local touching = (pose.Position - bodyPose.Position).Magnitude < reach
				and HitboxMath.SweptOverlap(last.trap, pose, tracked.size, last.body, bodyPose, body.size)
			if touching and not last.inside then
				table.insert(entered, { trap = trap, player = player })
			end
			last.trap, last.body, last.inside = pose, bodyPose, touching
		end
	end
	-- After the loops: a callback may track or let go of things.
	for _, touch in entered do
		run(`OnTouch of {touch.trap.tracked.thing.Name}`, touch.trap.onTouch, touch.player)
	end
end

-- Makes a model or part hittable until it is destroyed or the returned function is called.
-- Player characters are tracked by themselves.
function HitboxService.Track(thing: Model | BasePart, options: TrackOptions?): () -> ()
	assert(typeof(thing) == "Instance" and (thing:IsA("Model") or thing:IsA("BasePart")), "[Hitbox] Track expects a Model or a BasePart")
	local name = thing:GetFullName()
	assert(byThing[thing] == nil, `[Hitbox] {name} is tracked already`)
	assert(not (thing:IsA("Model") and Players:GetPlayerFromCharacter(thing)), `[Hitbox] {name} is a player's character: those are tracked by themselves`)
	local root = HitboxChrono.RootOf(thing)
	assert(root, `[Hitbox] {name} needs a PrimaryPart`)
	local size, onTouch = options and options.Size, options and options.OnTouch
	assert(onTouch == nil or type(onTouch) == "function", `[Hitbox] {name}: OnTouch must be a function`)
	assert(size == nil or isSize(size), `[Hitbox] {name}: Size must be a Vector3 with sides above 0`)

	local offset = CFrame.identity
	if thing:IsA("Model") then
		if thing:FindFirstChildOfClass("Humanoid") then
			size = size or Config.Hitbox.CharacterSize
			if thing.PrimaryPart ~= root then
				Chrono.Config.SetModelPrimaryForChrono(thing, root.Name)
			end
		else
			local middle, extents = thing:GetBoundingBox()
			size = size or extents
			offset = root.CFrame:ToObjectSpace(middle)
		end
	end
	local tracked = remember(thing, root, size or root.Size, offset)
	tracked.entity = Chrono.Entity.new(HitboxChrono.TYPE, thing)
	if onTouch then
		traps[tracked] = { tracked = tracked, onTouch = onTouch, lastPosition = root.Position, jumpedAt = -math.huge, seen = {} }
		trapLoop = trapLoop or RunService.Heartbeat:Connect(stepTraps)
	end
	return function()
		forget(tracked)
	end
end

-- The living players inside a box in front of a tracked NPC or trap, each judged by where that player saw it.
-- For an NPC's attack: call it once, at the moment the blow lands.
function HitboxService.PlayersIn(from: Model | BasePart, offset: CFrame, size: Vector3): { Player }
	local tracked = byThing[from]
	assert(tracked, "[Hitbox] PlayersIn expects a thing that is tracked (GaxiaServer.Hitbox.Track)")
	assert(typeof(offset) == "CFrame" and isSize(size), "[Hitbox] PlayersIn expects (thing, CFrame, Vector3)")
	local found : { Player } = {}
	for player, state in players do
		local body = state.character
		if body and body ~= tracked and isAlive(body.thing) then
			local box = poseAgo(tracked, pictureAge(state)) * offset
			if HitboxMath.BoxesOverlap(box, size, poseAt(body, nil) * body.offset, body.size) then
				table.insert(found, player)
			end
		end
	end
	return found
end

-- ── Player characters ──

local function register(player: Player, state: PlayerState): ()
	local tracked = state.character
	if tracked and state.ready and tracked.entity == nil then
		tracked.entity = Chrono.Player.RegisterPlayer(player, tracked.thing :: Model, { config = "PLAYER" })
	end
end

local function dropCharacter(state: PlayerState): ()
	state.swing = nil
	local tracked = state.character
	if tracked then
		state.character = nil
		forget(tracked)
	end
end

local function onCharacter(player: Player, state: PlayerState, character: Model): ()
	local root = character:WaitForChild("HumanoidRootPart", 10)
	if player.Character ~= character or players[player] ~= state or not root or not root:IsA("BasePart") then
		return
	end
	dropCharacter(state)
	state.character = remember(character, root, Config.Hitbox.CharacterSize, CFrame.identity, player)
	state.trusted, state.speed, state.lastPosition, state.farSince, state.pausedUntil = true, 0, nil, nil, nil
	register(player, state)
end

local function onPlayer(player: Player): ()
	if players[player] then
		return
	end
	local state : PlayerState = {
		ready = false, character = nil, nextAt = {}, swing = nil, age = 0, ageAt = 0,
		trusted = true, speed = 0, lastPosition = nil, farSince = nil, pausedUntil = nil, heardAt = 0, updates = 0, updatesFrom = 0,
		trove = Trove.new(),
	}
	players[player] = state
	state.trove:Connect(player.CharacterAdded, function(character: Model)
		onCharacter(player, state, character)
	end)
	state.trove:Connect(player.CharacterRemoving, function()
		dropCharacter(state)
	end)
	if player.Character then
		task.spawn(onCharacter, player, state, player.Character)
	end
end

local function onLeave(player: Player): ()
	local state = players[player]
	if state then
		players[player] = nil
		state.trove:Destroy()
		dropCharacter(state)
	end
end

local function onReady(player: Player): ()
	local state = players[player]
	if state then
		state.ready = true
		register(player, state)
	end
end

-- ── Position check ──
-- A client tells Chrono its position apart from Roblox's physics, so AntiCheat never sees a lie
-- there. The server's own HumanoidRootPart is the witness.

local function isNear(state: PlayerState, position: Vector3, lag: number): boolean
	local body = state.character
	if body == nil then
		return true
	end
	local gap = (position - body.root.Position).Magnitude
	return HitboxMath.GapAllowed(gap, state.speed, Config.Hitbox.PositionGap, lag)
end

-- May this position from a player's client be used? (Internal: Chrono asks for every update.)
function HitboxService._checkPosition(player: Player, claimed: CFrame, now: number): boolean
	local state = players[player]
	if state == nil then
		return true
	end
	if now - state.updatesFrom >= 1 then
		state.updatesFrom, state.updates = now, 0
	end
	state.updates += 1
	if state.updates > MAX_UPDATES or not isNear(state, claimed.Position, Config.Hitbox.PositionLag) then
		return false
	end
	state.heardAt = now
	return true
end

-- Notices a client that went silent or whose good positions stopped: pauses Chrono for that player,
-- so that everyone sees and judges them by Roblox's position, and tries again later.
local function checkPlayer(state: PlayerState, now: number): ()
	local body = state.character
	local entity = body and body.entity
	if body == nil or entity == nil or entity.destroyed then
		return
	end
	local position = body.root.Position
	local moved = if state.lastPosition then (position - state.lastPosition).Magnitude / CHECK_INTERVAL else 0
	state.lastPosition = position
	-- A jump is a teleport, not a speed that would allow a big gap.
	state.speed = math.max(state.speed * SPEED_FADE, if moved * CHECK_INTERVAL > TELEPORT then 0 else moved)

	if state.pausedUntil then
		if now >= state.pausedUntil then
			state.pausedUntil, state.farSince = nil, now
			Chrono.Entity.ResumeReplication(entity)
		end
		return
	end
	local newest = Chrono.Entity.GetCFrame(entity)
	local silent = now - state.heardAt > SILENT
	local lag = if silent then 0 else Config.Hitbox.PositionLag
	if newest == nil or isNear(state, newest.Position, lag) then
		state.trusted, state.farSince = true, nil
		return
	end
	local since = state.farSince or now
	state.farSince = since
	if silent then
		state.trusted = false
	end
	if now - since >= FAR_TOO_LONG then
		state.trusted, state.pausedUntil = false, now + PAUSE
		Chrono.Entity.PauseReplication(entity)
	end
end

-- `renderTime`: the moment of the server's clock that this player's screen shows now.
local function onAge(player: Player, renderTime: number): ()
	local state = players[player]
	if state then
		local now = os.clock()
		local age = math.clamp(now - renderTime, 0, Config.Hitbox.MaxRewind)
		state.age = if now - state.ageAt > AGE_EXPIRES then age else state.age + AGE_SMOOTHING * (age - state.age)
		state.ageAt = now
	end
end

-- ── Attacks ──

-- Adds an attack that every client can swing by name. Call it once per name, in a server script that runs at start.
function HitboxService.Define(name: string, def: AttackDef): ()
	assert(type(name) == "string" and name ~= "", "[Hitbox] Define expects a name")
	assert(attacks[name] == nil, `[Hitbox] the attack "{name}" is defined already`)
	assert(type(def) == "table", `[Hitbox] {name}: Define expects a table`)
	local function need(ok: boolean, what: string): ()
		assert(ok, `[Hitbox] {name}: {what}`)
	end
	local function seconds(value: any): boolean
		return isFinite(value) and value >= 0
	end
	local delay = def.Delay or 0
	need(isSize(def.Size), "Size must be a Vector3 with sides above 0")
	need(def.Offset == nil or typeof(def.Offset) == "CFrame", "Offset must be a CFrame")
	need(seconds(delay), "Delay must be 0 or more seconds")
	need(seconds(def.Duration), "Duration must be 0 or more seconds")
	need(seconds(def.Cooldown), "Cooldown must be 0 or more seconds")
	need(def.CanUse == nil or type(def.CanUse) == "function", "CanUse must be a function")
	need(type(def.OnHit) == "function", "OnHit must be a function")

	local attack : Attack = {
		name = name, size = def.Size, offset = def.Offset or CFrame.identity, delay = delay, duration = def.Duration,
		cooldown = def.Cooldown, canUse = def.CanUse, onHit = def.OnHit,
	}
	attacks[name] = attack
	local settings = Instance.new("Configuration")
	settings.Name = name
	settings:SetAttribute("Size", attack.size)
	settings:SetAttribute("Offset", attack.offset)
	settings:SetAttribute("Delay", attack.delay)
	settings:SetAttribute("Duration", attack.duration)
	settings:SetAttribute("Cooldown", attack.cooldown)
	settings.Parent = attackFolder
end

local function onSwing(player: Player, name: string, clock: number): ()
	local at = os.clock()
	local state, attack = players[player], attacks[name]
	if state == nil then
		return
	elseif attack == nil then
		HitboxService.OnRejected:Fire(player, "unknown")
		return
	end
	local character = state.character
	if character == nil or not isAlive(character.thing) then
		HitboxService.OnRejected:Fire(player, "dead")
		return
	end
	local before = state.nextAt[name] or 0
	local allowed, nextAt = HitboxMath.NextSwing(before, at, attack.cooldown)
	if not allowed then
		HitboxService.OnRejected:Fire(player, "cooldown")
		return
	end
	state.nextAt[name] = nextAt -- before CanUse: one that waits must not let a second swing in
	if attack.canUse and not attack.canUse(player) then
		state.nextAt[name] = before
		HitboxService.OnRejected:Fire(player, "refused")
		return
	end
	if state.character == character then
		state.swing = { attack = attack, clock = clock, at = at, hits = {} }
	end
end

-- The reason to refuse a hit, or nil and the thing that was hit.
local function judge(state: PlayerState, id: number, renderTime: number, clock: number): (string?, Tracked?)
	local swing, me, target = state.swing, state.character, byId[id]
	if swing == nil or me == nil then
		return "no-swing", nil
	elseif target == nil then
		return "untracked", nil
	elseif target == me then
		return "self", nil
	elseif swing.hits[id] then
		return "repeat", nil
	end
	local attack = swing.attack
	local window = HitboxMath.InHitWindow(clock - swing.clock, os.clock() - swing.at, attack.delay, attack.duration, Config.Hitbox.MaxRewind)
	if window ~= "ok" then
		return window, nil
	elseif not isAlive(me.thing) or not isAlive(target.thing) then
		return "dead", nil
	end
	-- The attacker's last position update can be 50 ms old: Tolerance covers that.
	local size = attack.size + Vector3.one * (2 * Config.Hitbox.Tolerance)
	if not HitboxMath.BoxesOverlap(poseAt(me, clock) * attack.offset, size, poseAt(target, renderTime) * target.offset, target.size) then
		return "reach", nil
	end
	swing.hits[id] = true
	return nil, target
end

local function onHit(player: Player, id: number, renderTime: number, clock: number): ()
	local state = players[player]
	if state == nil then
		return
	end
	local swing = state.swing
	local reason, target = judge(state, id, renderTime, clock)
	if reason then
		HitboxService.OnRejected:Fire(player, reason)
	elseif swing and target then
		run(`OnHit of "{swing.attack.name}"`, swing.attack.onHit, player, target.thing)
	end
end

-- ── Lifecycle ──

Lifecycle.Define(HitboxService, {
	Name = "Hitbox",
	Needs = {},
	Init = function()
		if Lifecycle.IsBooted() and #Players:GetPlayers() > 0 then
			warn("[Hitbox] started after players joined: their clients may not have it. List \"Hitbox\" in ServerStorage.GaxiaFeatures, or use GaxiaServer.Hitbox in a server script that runs at start")
		end
		HitboxChrono.Start()
		local folder = Instance.new("Folder")
		folder.Name = HitboxChrono.ATTACKS
		folder.Parent = ReplicatedStorage
		attackFolder = folder

		Net.OnServer("Hitbox.Ready", onReady, { rate = 1, burst = 2 })
		Net.OnServer("Hitbox.Age", onAge, { rate = 4, burst = 8, validators = { isFinite } })
		Net.OnServer("Hitbox.Swing", onSwing, {
			rate = 10, burst = 20,
			validators = { isText, isFinite },
		})
		Net.OnServer("Hitbox.Hit", onHit, { rate = 40, burst = 80, validators = { isFinite, isFinite, isFinite } })

		Players.PlayerAdded:Connect(onPlayer)
		Players.PlayerRemoving:Connect(onLeave)
		for _, player in Players:GetPlayers() do
			onPlayer(player)
		end
		-- True drops the update.
		Chrono.ServerReceiver.RegisterMiddleMan("GaxiaHitbox", 0, function(player: Player, entity: any, claimed: CFrame): boolean
			local state = players[player]
			local body = state and state.character
			return body ~= nil and body.entity == entity and not HitboxService._checkPosition(player, claimed, os.clock())
		end :: any)
	end,
	Start = function()
		while true do
			task.wait(CHECK_INTERVAL)
			local now = os.clock()
			for _, state in players do
				checkPlayer(state, now)
			end
		end
	end,
})

return HitboxService
