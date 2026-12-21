--!strict
-- ─────────────────────────────────────────────────────────────
-- RoundService.lua
-- Location: ServerStorage/__GaxPkgs_Server/Lib/RoundService
-- Purpose : Rounds and waves: ordered phases with timers, several rounds per server, synced to clients.
--
-- Access  : GaxiaServer.Round  (server)
--   local round = GaxiaServer.Round.new({ name = "Plot_3", phases = { … } })
--   round:Start()
--
-- Each round runs its own loop, checking endWhen and the phase time every
-- Config.Round.CheckInterval seconds. A phase token (a number that grows at every
-- boundary) makes late callbacks and dead phase handles do nothing.
--
-- Replication: from Start, each round mirrors itself into the Gaxia.State container
-- "Round_<name>" (Phase, Wave, EndsAt, Frozen, Players, Result), written only at a
-- boundary. EndsAt is the server time the phase ends (0 = no limit); while Frozen it is the
-- seconds left instead (-1 = no limit). End writes Result; the container is destroyed TEARDOWN_SECONDS later and only
-- then is the name free again. Clients read it through Gaxia.Round (Shared/Round).
--
-- Lifecycle: the module body only defines things; it starts the first time it is used.
-- ─────────────────────────────────────────────────────────────
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Players           = game:GetService("Players")
local RunService        = game:GetService("RunService")

-- ── Dependencies (static requires only; see playbooks/framework) ──
local Shared    = ReplicatedStorage.__GaxPkgs.Shared
local Signal    = require(Shared.Signal)
local Trove     = require(Shared.Trove)
local Lifecycle = require(script.Parent.ServiceLifecycle)
local Config    = require(script.Parent.Parent.Config)

-- ── Types ──

-- The part of a Gaxia.State object a round uses (ReplicatedState is required on first use, R7).
type RoundState = {
	Get: (self: any, key: string) -> any,
	Set: (self: any, key: string, value: any) -> (),
	Destroy: (self: any) -> (),
}

-- The value Trove.new() returns. (The exported Trove.Trove does not unify with it;
-- see Client/TooltipSystem.)
export type TroveObject = typeof(Trove.new())

-- The handle onEnter gets: it acts only while its phase is the current one.
export type PhaseHandle = {
	-- cleaned when this phase ends (the same Trove as round.trove during the phase);
	-- anything added after that is cleaned at once
	trove: TroveObject,
	IsCurrent: (self: PhaseHandle) -> boolean,
	Next: (self: PhaseHandle) -> (),
	End: (self: PhaseHandle, result: any?) -> (),
}

export type PhaseDef = {
	name: string,
	length: number?, -- seconds; nil = until something ends it
	endWhen: ((Round) -> boolean)?, -- checked every CheckInterval; must not yield
	onEnter: ((Round, PhaseHandle) -> ())?, -- own thread, may yield
	onExit: ((Round, string) -> ())?, -- (round, reason) own thread, may yield
	nextPhase: string?, -- phase to hand over to (a loop); default the next one, or the end
	nextWave: boolean?, -- add 1 to round.wave when this phase hands over
}

export type RoundDef = {
	name: string,
	phases: { PhaseDef },
	players: { Player }?, -- a player who already left the server is skipped
	endWhenEmpty: boolean?,
	onPlayerRemoved: ((Round, Player) -> ())?,
	onEnd: ((Round, any) -> ())?,
}

export type Round = {
	name: string,
	phase: string, -- "" until Start
	wave: number,
	endsAt: number?, -- workspace:GetServerTimeNow() when the phase's time runs out; nil = no limit or frozen
	trove: TroveObject, -- cleaned when the phase ends; an ended phase's trove cleans late adds at once
	roundTrove: TroveObject, -- cleaned when the round ends; after that it cleans late adds at once
	-- (phase, wave, reason the previous phase ended; "" for the first phase)
	PhaseChanged: Signal.Signal<string, number, string>,
	-- (result) once, when the round ends
	Ended: Signal.Signal<any>,
	Start: (self: Round) -> (),
	NextPhase: (self: Round) -> (),
	GoTo: (self: Round, phase: string, wave: number?) -> (),
	End: (self: Round, result: any?) -> (),
	TimeLeft: (self: Round) -> number,
	IsRunning: (self: Round) -> boolean,
	AddPlayer: (self: Round, player: Player) -> (),
	RemovePlayer: (self: Round, player: Player) -> (),
	GetPlayers: (self: Round) -> { Player },
}

-- Internal state of a live round. Removed when the round ends, so every method
-- of an ended round does nothing.
type Private = {
	def: RoundDef,
	indexOf: { [string]: number },
	running: boolean,
	index: number, -- current phase (0 before Start)
	token: number, -- grows at every boundary
	open: boolean, -- the current phase has not started to end
	failed: boolean, -- the current phase's onEnter errored: hand over on the next check
	-- a GoTo while the phase is ending (from onExit): the phase to start instead of the default
	pendingIndex: number?,
	pendingWave: number?,
	players: { Player },
	state: RoundState?, -- the "Round_<name>" container, from Start
	frozen: boolean, -- Studio debug: the phase clock is stopped
	frozenLeft: number?, -- seconds left when frozen (nil = the phase has no limit)
	lengths: { [string]: number }, -- Studio debug: lengths for phases that start later
}

-- The part of the Admin service RoundService uses (optional package: found in Start).
type AdminApi = {
	Register: (
		name: string,
		opts: { role: string, args: { string }?, help: string? },
		handler: (caller: Player, args: { string }) -> (string?, boolean?)
	) -> (),
}

local RoundService = {}

-- (round) whenever RoundService.new creates a round
RoundService.Created = Signal.new() :: Signal.Signal<Round>

-- ── Constants ──
local TEARDOWN_SECONDS = 2 -- an ended round's container lives this long, so clients see Result

-- ── State ──
local private: { [Round]: Private } = {}
local byName: { [string]: Round } = {}
local liveCount = 0

-- ── Helpers ──

local function now(): number
	return workspace:GetServerTimeNow()
end

-- Prints red (like an uncaught error) without stopping the caller.
local function report(round: Round, phase: string, err: any): ()
	task.spawn(error, `[Round] {round.name}/{phase}: {tostring(err)}`, 0)
end

-- Runs fn(...) on its own thread, protected; onError runs after the error is printed.
local function spawnProtected(round: Round, phase: string, onError: (() -> ())?, fn: (...any) -> ...any, ...: any): ()
	task.spawn(function(...: any)
		local ok, err = xpcall(fn, function(e: any): any
			return e
		end, ...)
		if not ok then
			report(round, phase, err)
			if onError then
				onError()
			end
		end
	end, ...)
end

local function cleanTrove(round: Round, phase: string, trove: TroveObject): ()
	local ok, err = pcall(trove.Clean :: any, trove)
	if not ok then
		report(round, phase, `cleaning its trove: {tostring(err)}`)
	end
end

-- Cleans `trove` and makes it dead: anything added to it later is cleaned at once (a late
-- spawn through a dead phase handle). Only this trove changes; Trove itself is untouched.
-- (Every Trove method that keeps an object goes through Add.)
local function cleanAndKill(round: Round, phase: string, trove: TroveObject): ()
	cleanTrove(round, phase, trove)
	local dead = trove :: any
	local add = dead.Add -- the class method (the instance has none of its own)
	dead.Add = function(self: any, object: any, cleanupMethod: string?): any
		add(self, object, cleanupMethod)
		cleanTrove(round, phase, self)
		return object
	end
end

-- Gaxia.State, required here and not at the top: R7 keeps it lazy in Lib modules.
local function stateModule()
	return require(Shared.ReplicatedState)
end

-- Writes one key of the round's container, only when its value changes.
local function put(p: Private, key: string, value: any): ()
	local state = p.state
	if state ~= nil and state:Get(key) ~= value then
		state:Set(key, value)
	end
end

-- The EndsAt value clients see: the end time (0 = no limit), or while frozen the
-- seconds left (-1 = no limit), so a frozen countdown still shows its time.
local function endsAtValue(round: Round, p: Private): number
	if p.frozen then
		return p.frozenLeft or -1
	end
	return round.endsAt or 0
end

-- The players' UserIds, comma-separated, in join order ("" when none).
local function playerIds(p: Private): string
	local ids = table.create(#p.players)
	for i, player in p.players do
		ids[i] = tostring(player.UserId)
	end
	return table.concat(ids, ",")
end

-- The one place that adds or removes a player of a round; true when the set changed.
local function changePlayers(p: Private, player: Player, add: boolean): boolean
	local at = table.find(p.players, player)
	if add then
		if at ~= nil then
			return false
		end
		table.insert(p.players, player)
	else
		if at == nil then
			return false
		end
		table.remove(p.players, at)
	end
	put(p, "Players", playerIds(p))
	return true
end

-- The one place that frees a round's name (when its teardown is done).
local function release(round: Round): ()
	if byName[round.name] == round then
		byName[round.name] = nil
	end
end

-- The round, when it is live (created and not ended); nil otherwise.
local function live(round: Round?): Round?
	return if round ~= nil and private[round] ~= nil then round else nil
end

local function newHandle(round: Round, p: Private, token: number, trove: TroveObject): PhaseHandle
	local warned = false
	local function alive(): boolean
		if private[round] == p and p.token == token then
			return true
		end
		if not warned and RunService:IsStudio() then
			warned = true
			warn(`[Round] {round.name}: a phase handle was used after its phase ended; the call does nothing`)
		end
		return false
	end
	local handle: PhaseHandle = {
		trove = trove,
		IsCurrent = function(_self: PhaseHandle): boolean
			return private[round] == p and p.token == token
		end,
		Next = function(_self: PhaseHandle): ()
			if alive() then
				round:NextPhase()
			end
		end,
		End = function(_self: PhaseHandle, result: any?): ()
			if alive() then
				round:End(result)
			end
		end,
	}
	return handle
end

-- The one place that changes phase, wave and endsAt.
-- The phase clock starts now, when the phase starts.
local function enterPhase(round: Round, p: Private, index: number, wave: number, reason: string): ()
	local def = p.def.phases[index]
	p.token += 1
	local token = p.token
	p.index = index
	p.open = true
	p.failed = false
	round.phase = def.name
	round.wave = wave
	local length = p.lengths[def.name] or def.length
	if p.frozen then
		-- a phase that starts while frozen starts frozen, with its whole time left
		p.frozenLeft = length
		round.endsAt = nil
	else
		round.endsAt = if length ~= nil then now() + length else nil
	end
	put(p, "Phase", round.phase)
	put(p, "Wave", round.wave)
	put(p, "EndsAt", endsAtValue(round, p))

	round.PhaseChanged:Fire(def.name, wave, reason)
	if private[round] ~= p or p.token ~= token then
		return -- a listener moved the round on
	end
	local onEnter = def.onEnter
	if onEnter then
		local handle = newHandle(round, p, token, round.trove)
		spawnProtected(round, def.name, function()
			if private[round] == p and p.token == token then
				p.failed = true
			end
		end, onEnter :: any, round, handle)
	end
end

-- Ends the current phase with `reason` and starts the next one: `index`/`wave`
-- when given, otherwise the phase's nextPhase (or the next in order, or the end).
local function advance(round: Round, p: Private, reason: string, index: number?, wave: number?): ()
	if not p.open then
		-- The phase is already ending (a call from its onExit or a cleanup): a GoTo
		-- replaces the phase that starts next; NextPhase keeps the default.
		if index ~= nil then
			p.pendingIndex = index
			p.pendingWave = wave
		end
		return
	end
	local def = p.def.phases[p.index]
	p.open = false
	p.pendingIndex = nil
	p.pendingWave = nil
	p.token += 1
	local onExit = def.onExit
	if onExit then
		spawnProtected(round, def.name, nil, onExit :: any, round, reason)
	end
	if private[round] ~= p then
		return -- onExit ended the round (End cleaned the trove; no new one)
	end
	local old = round.trove
	round.trove = Trove.new()
	cleanAndKill(round, def.name, old)
	if private[round] ~= p then
		return -- onExit (or a cleanup) ended the round
	end

	if p.pendingIndex ~= nil then
		index, wave = p.pendingIndex, p.pendingWave
		p.pendingIndex = nil
		p.pendingWave = nil
	end
	local nextIndex = index
	local nextWave = wave or round.wave
	if nextIndex == nil then
		if def.nextPhase ~= nil then
			nextIndex = p.indexOf[def.nextPhase]
		elseif p.index < #p.def.phases then
			nextIndex = p.index + 1
		end
		if def.nextWave then
			nextWave = round.wave + 1
		end
	end
	if nextIndex == nil then
		round:End(nil)
		return
	end
	enterPhase(round, p, nextIndex, nextWave, reason)
end

-- endWhen runs protected and must not yield: a yield counts as an error.
local function callEndWhen(round: Round, endWhen: (Round) -> boolean): (boolean, any)
	local thread = coroutine.create(endWhen)
	local ok, result = coroutine.resume(thread, round)
	if coroutine.status(thread) ~= "dead" then
		task.cancel(thread)
		return false, "endWhen yielded; it must return at once"
	end
	return ok, result
end

local function checkPhase(round: Round, p: Private): ()
	local def = p.def.phases[p.index]
	if p.frozen then
		return -- a frozen phase neither ends on time nor runs endWhen
	end
	if p.failed then
		advance(round, p, "error")
		return
	end
	local endWhen = def.endWhen
	if endWhen then
		local token = p.token
		local ok, result = callEndWhen(round, endWhen)
		if private[round] ~= p or p.token ~= token then
			return -- endWhen moved the round on itself
		end
		if not ok then
			report(round, def.name, result)
			advance(round, p, "error")
			return
		end
		if result then
			advance(round, p, "done")
			return
		end
	end
	local endsAt = round.endsAt
	if endsAt ~= nil and now() >= endsAt then
		advance(round, p, "time")
	end
end

local function runLoop(round: Round, p: Private): ()
	while private[round] == p do
		task.wait(Config.Round.CheckInterval)
		if private[round] == p and p.open then
			checkPhase(round, p)
		end
	end
end

-- ── Round object ──

local RoundClass = {}
RoundClass.__index = RoundClass

-- Starts the first phase (wave 1). Does nothing when already started or ended.
function RoundClass.Start(self: Round): ()
	local p = private[self]
	if p == nil or p.running then
		return
	end
	p.running = true
	p.state = stateModule().Create(`Round_{self.name}`, {
		Phase = self.phase,
		Wave = self.wave,
		EndsAt = 0,
		Frozen = false,
		Players = playerIds(p),
		Result = "",
	})
	task.spawn(runLoop, self, p)
	enterPhase(self, p, 1, 1, "")
end

-- Ends the current phase ("skipped") and hands over as if it ended by itself.
function RoundClass.NextPhase(self: Round): ()
	local p = private[self]
	if p == nil or not p.running then
		return
	end
	advance(self, p, "skipped")
end

-- Ends the current phase ("skipped") and starts `phase`, at `wave` (default: the current wave).
function RoundClass.GoTo(self: Round, phase: string, wave: number?): ()
	local p = private[self]
	if p == nil then
		return
	end
	local index = p.indexOf[phase]
	if index == nil then
		error(`[Round] {self.name}: no phase named "{tostring(phase)}"`, 2)
	end
	if not p.running then
		return
	end
	advance(self, p, "skipped", index, wave or self.wave)
end

-- Ends the round: onExit of the current phase gets "end", then onEnd(result), both troves
-- are cleaned, Result is sent to clients ("ended" when `result` is nil) and Ended fires with
-- `result`. Later calls do nothing.
-- The MaxRounds slot is free at once; the name about 2 s later, when the round's state is removed.
function RoundClass.End(self: Round, result: any?): ()
	local p = private[self]
	if p == nil then
		return
	end
	private[self] = nil
	p.token += 1
	if p.open then
		p.open = false
		local onExit = p.def.phases[p.index].onExit
		if onExit then
			spawnProtected(self, self.phase, nil, onExit :: any, self, "end")
		end
	end
	local onEnd = p.def.onEnd
	if onEnd then
		spawnProtected(self, self.phase, nil, onEnd :: any, self, result)
	end
	cleanAndKill(self, self.phase, self.trove)
	cleanAndKill(self, self.phase, self.roundTrove)
	liveCount -= 1
	local state = p.state
	if state ~= nil then
		-- "ended" when End got no result, so clients see the end at once ("" means still running)
		put(p, "Result", if result == nil then "ended" else tostring(result))
		task.delay(TEARDOWN_SECONDS, function()
			state:Destroy()
			release(self)
		end)
	else
		release(self)
	end
	self.Ended:Fire(result)
end

-- Seconds left in the current phase: math.huge when it has no limit, 0 when the round is not running.
function RoundClass.TimeLeft(self: Round): number
	local p = private[self]
	if p == nil or not p.running then
		return 0
	end
	if p.frozen then
		return p.frozenLeft or math.huge
	end
	local endsAt = self.endsAt
	if endsAt == nil then
		return math.huge
	end
	return math.max(0, endsAt - now())
end

-- True between Start and End.
function RoundClass.IsRunning(self: Round): boolean
	local p = private[self]
	return p ~= nil and p.running
end

-- Adds a player to the round (once). A player who already left the server is skipped.
function RoundClass.AddPlayer(self: Round, player: Player): ()
	local p = private[self]
	if p ~= nil and player.Parent == Players then
		changePlayers(p, player, true)
	end
end

-- Removes a player from the round: onPlayerRemoved(round, player) runs, then the round ends
-- with "empty" when it has no players left (unless endWhenEmpty = false).
function RoundClass.RemovePlayer(self: Round, player: Player): ()
	local p = private[self]
	if p == nil or not changePlayers(p, player, false) then
		return
	end
	local onPlayerRemoved = p.def.onPlayerRemoved
	if onPlayerRemoved then
		spawnProtected(self, self.phase, nil, onPlayerRemoved :: any, self, player)
	end
	if private[self] == p and p.def.endWhenEmpty ~= false and #p.players == 0 then
		self:End("empty")
	end
end

-- The round's players (a copy).
function RoundClass.GetPlayers(self: Round): { Player }
	local p = private[self]
	return if p ~= nil then table.clone(p.players) else {}
end

-- ── Public API ──

-- Creates a round (not started: call round:Start()). Errors when the name is used by a
-- live round or by one that ended less than 2 s ago, when Config.Round.MaxRounds rounds are live, or when the phases are wrong.
function RoundService.new(def: RoundDef): Round
	assert(type(def) == "table", "[Round] new expects a table")
	assert(type(def.name) == "string" and def.name ~= "", "[Round] new: name must be a non-empty string")
	local name = def.name
	assert(type(def.phases) == "table" and #def.phases > 0, `[Round] {name}: phases must be a non-empty list`)
	local indexOf: { [string]: number } = {}
	for i, phase in def.phases do
		assert(type(phase.name) == "string" and phase.name ~= "", `[Round] {name}: phase {i} needs a name`)
		assert(indexOf[phase.name] == nil, `[Round] {name}: two phases are named "{phase.name}"`)
		assert(
			phase.length == nil or (type(phase.length) == "number" and phase.length >= 0),
			`[Round] {name}/{phase.name}: length must be nil or a number >= 0`
		)
		indexOf[phase.name] = i
	end
	for _, phase in def.phases do
		assert(
			phase.nextPhase == nil or indexOf[phase.nextPhase] ~= nil,
			`[Round] {name}/{phase.name}: nextPhase "{tostring(phase.nextPhase)}" is not a phase`
		)
	end
	local existing = byName[name]
	if existing ~= nil then
		if private[existing] ~= nil then
			error(`[Round] a round named "{name}" is still live; End it first or use another name`, 2)
		end
		error(`[Round] a round named "{name}" ended less than {TEARDOWN_SECONDS} s ago; its name is free once its state is removed`, 2)
	end
	local max = Config.Round.MaxRounds
	if liveCount >= max then
		error(`[Round] cannot create "{name}": {max} rounds are live (Config.Round.MaxRounds); End rounds you no longer need`, 2)
	end

	local round: Round = setmetatable({
		name = name,
		phase = "",
		wave = 1,
		endsAt = nil,
		trove = Trove.new(),
		roundTrove = Trove.new(),
		PhaseChanged = Signal.new() :: Signal.Signal<string, number, string>,
		Ended = Signal.new() :: Signal.Signal<any>,
	}, RoundClass) :: any
	private[round] = {
		def = def,
		indexOf = indexOf,
		running = false,
		index = 0,
		token = 0,
		open = false,
		failed = false,
		players = {},
		frozen = false,
		lengths = {},
	}
	-- a player who already left is skipped (the round would never end "empty")
	local given: { Player } = def.players or {}
	for _, player in given do
		if player.Parent == Players then
			table.insert(private[round].players, player)
		end
	end
	byName[name] = round
	liveCount += 1
	RoundService.Created:Fire(round)
	return round
end

-- The live round with this name, or nil.
function RoundService.Get(name: string): Round?
	return live(byName[name])
end

-- Every live round (created and not ended).
function RoundService.All(): { Round }
	local out: { Round } = {}
	for _, round in byName do
		if private[round :: any] ~= nil then
			out[#out + 1] = round :: any -- (the old type solver sees two different Round types here)
		end
	end
	return out
end

-- ── Studio debug tools ──
-- Each does nothing and returns false outside Studio, or when the round is not live and running;
-- true when it acted.

local function debugTarget(name: string): (Round?, Private?)
	if not RunService:IsStudio() then
		return nil, nil
	end
	local round = live(byName[name])
	local p = if round ~= nil then private[round] else nil
	if round == nil or p == nil or not p.running then
		return nil, nil
	end
	return round, p
end

local Debug = {}
RoundService.Debug = Debug

-- Ends the current phase ("skipped") and hands over.
function Debug.Skip(name: string): boolean
	local round = debugTarget(name)
	if round == nil then
		return false
	end
	round:NextPhase()
	return true
end

-- Starts `phase` now, at `wave` (default: the current wave). False for an unknown phase.
function Debug.GoTo(name: string, phase: string, wave: number?): boolean
	local round, p = debugTarget(name)
	if round == nil or p == nil or p.indexOf[phase] == nil then
		return false
	end
	round:GoTo(phase, wave)
	return true
end

-- Freeze stops the phase clock (Frozen = true, EndsAt = the seconds left, -1 when the phase has no
-- limit; round.endsAt is nil while frozen); unfreeze gives the phase the time it had left.
function Debug.Freeze(name: string, on: boolean): boolean
	local round, p = debugTarget(name)
	if round == nil or p == nil or p.frozen == on then
		return false
	end
	if on then
		local endsAt = round.endsAt
		p.frozenLeft = if endsAt ~= nil then math.max(0, endsAt - now()) else nil
		p.frozen = true
		round.endsAt = nil
		put(p, "EndsAt", endsAtValue(round, p))
		put(p, "Frozen", true)
	else
		local left = p.frozenLeft
		p.frozen = false
		p.frozenLeft = nil
		round.endsAt = if left ~= nil then now() + left else nil
		put(p, "EndsAt", endsAtValue(round, p))
		put(p, "Frozen", false)
	end
	return true
end

-- Changes the length (seconds) of phases that start later in this round; the running phase keeps its time.
function Debug.SetLengths(name: string, lengths: { [string]: number }): boolean
	local round, p = debugTarget(name)
	if round == nil or p == nil then
		return false
	end
	for phase, length in lengths do
		if p.indexOf[phase] ~= nil and type(length) == "number" and length >= 0 then
			p.lengths[phase] = length
		end
	end
	return true
end

-- /round skip|goto|freeze|unfreeze <name> [phase] [wave]
local function roundCommand(_caller: Player, args: { string }): (string?, boolean?)
	local sub, name = args[1], args[2]
	if sub == nil or name == nil then
		return "Usage: /round skip|goto|freeze|unfreeze <name> [phase] [wave]", true
	end
	local ok = false
	if sub == "skip" then
		ok = Debug.Skip(name)
	elseif sub == "goto" then
		if args[3] == nil then
			return "Usage: /round goto <name> <phase> [wave]", true
		end
		ok = Debug.GoTo(name, args[3], tonumber(args[4]))
	elseif sub == "freeze" or sub == "unfreeze" then
		ok = Debug.Freeze(name, sub == "freeze")
	else
		return `Unknown /round command "{sub}"`, true
	end
	if not ok then
		return `/round {sub} {name}: nothing done (Studio only; the round must be running{if sub == "goto" then " and have that phase" else ""})`, true
	end
	return `/round {sub} {name}: done`
end

Lifecycle.Define(RoundService, {
	Name = "Round",
	Needs = {},
	Start = function()
		-- Optional link to the Admin package: found here, never required statically.
		local Admin: AdminApi? = Lifecycle.Find("Admin")
		if Admin then
			Admin.Register("round", {
				role = "admin",
				args = { "skip|goto|freeze|unfreeze", "name", "phase", "wave" },
				help = "Studio only: /round skip|goto|freeze|unfreeze <name> [phase] [wave]",
			}, roundCommand)
		end
	end,
	Init = function()
		-- A leaving player is removed from every live round (iterates a copy: End edits `private`).
		Players.PlayerRemoving:Connect(function(player: Player)
			local live: { any } = {} -- (any: the old type solver sees two different Round types here)
			for round in private do
				table.insert(live, round)
			end
			for _, round in live do
				round:RemovePlayer(player)
			end
		end)
	end,
})

return RoundService
