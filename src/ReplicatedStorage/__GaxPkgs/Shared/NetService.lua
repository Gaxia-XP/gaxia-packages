--!strict
--[[
	Module : NetService
	Location: ReplicatedStorage/__GaxPkgs/Shared/NetService
	Purpose : Centralised RemoteEvent/RemoteFunction wrapper. Auto-creates
	          remotes under ReplicatedStorage.Events.Net and owns their inbound
	          connections. Before a gameplay handler runs, the server applies a
	          global + per-RPC rate gate, a bounded decode, replay blocking,
	          structural validation, argument validators and a per-RPC
	          concurrency limit. Messages travel as buffers (Shared/NetCodec):
	          client → server ones are masked with a per-player key, which is
	          only a deterrent, never authentication: the server must still
	          validate every request. Server → client messages are not masked,
	          are encoded once per call, and go out in one batch per player per
	          frame (one remote call), or unreliably for an event declared so.

	Server:
		Net.OnServer("AwardCoin", function(player, amount) ... end, { rate=5 })
		Net.OnInvoke("Buy", function(player, item) return ok, message end)
		Net.FireClient(player, "Notify", "hi")
		Net.FireAllClients("AnnounceWinner", player.Name)
		Net.FireOtherClients(player, "ChatMessage", text)
		Net.DeclareEvent("Announce")  -- server → client only: create it so clients can listen

	Client:
		Net.OnClient("Notify", function(text) ... end)
		Net.FireServer("AwardCoin", 10)
		local ok, msg = Net.InvokeServer("Buy", "Sword")

	Definition API (one table payload, schema required, returns a handle):
		Net.Server.RegisterEvent("PetEquip", { schema = ..., handler = function(context, payload) end })
		Net.Server.RegisterFunction("PetGetState", { schema = ..., handler = ... })
		Net.Client.Fire("PetEquip", { uid = uid })
		local result = Net.Client.Invoke("PetGetState", {}) -- { ok = true, data = ... } | { ok = false, code = "..." }
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

-- WHY the extra Studio clause: in Edit mode via tooling (plugin runners, MCP
-- tests) IsServer()/IsClient() are BOTH false — the module would take the
-- client path, stall on WaitForChild("Events"), and assert. Edit mode has no
-- real client, so server semantics are the correct default there. Play mode
-- and live servers are unaffected (IsRunning() gates the clause off).
local IS_SERVER: boolean = RunService:IsServer()
	or (RunService:IsStudio() and not RunService:IsRunning())

-- Sibling modules (typed static requires; Constants keys autocomplete).
local Constants = require(script.Parent.Constants)
local NetProtocol = require(script.Parent.NetProtocol)
local NetCodec = require(script.Parent.NetCodec)

local DEFAULT_RATE: number = Constants.REMOTE_RATE_LIMIT_DEFAULT or 10
local DEFAULT_BURST: number = Constants.REMOTE_RATE_BURST or 20
local GLOBAL_RATE: number = Constants.REMOTE_GLOBAL_RATE_LIMIT_DEFAULT or 60
local GLOBAL_BURST: number = Constants.REMOTE_GLOBAL_RATE_BURST or 100
local DEFAULT_CONCURRENCY: number = Constants.REMOTE_CONCURRENCY_DEFAULT or 4
local HANDSHAKE_NAME: string = "_gxk"
-- On the remote of an endpoint with `allowInstances`, so the client knows before it sends.
local ALLOW_INSTANCES_ATTRIBUTE: string = "AllowInstances"
local MAX_ARGUMENTS: number = 64

-- ── Types ──

export type RemoteOpts = {
	rate: number?, -- requests per second (token refill rate)
	burst: number?, -- bucket capacity (max queue before throttle)
	budget: string?, -- NetProtocol payload profile: "tiny" | "small" (default) | "medium"
	concurrency: number?, -- max in-flight handlers per player/RPC (default 4)
	-- One predicate per positional arg; a falsy first return rejects (drop + a
	-- `RemoteValidation:<name>` flag of `validationSeverity`). A predicate that
	-- errors also rejects (no flag; a warning names the remote). Gaxia.Guard checks
	-- plug in directly — they return (ok, err) and Net only reads the truthy `ok`.
	-- For a single table payload validate its SHAPE:
	--   { validators = { Guard.strictInterface({ id = Guard.string, qty = Guard.integer }) } }
	-- (typed `-> (boolean, ...any)` so both plain predicates and Guard checks fit)
	validators: { (any) -> (boolean, ...any) }?,
	-- Severity of the AntiCheat flag when a validator rejects: "soft" (default,
	-- counts toward the threshold ladder) or "hard" (escalates at once).
	validationSeverity: ("soft" | "hard")?,
	-- Internal (definition API): builds the response a rejected invoke returns.
	-- Without it a rejected Net.InvokeServer returns nil, as it always has.
	reject: ((code: string) -> ...any)?,
	-- Internal (definition API): exact positional argument count.
	argumentCount: number?,
	-- Internal (definition API): accept Instances from the client.
	allowInstances: boolean?,
	-- Net.DeclareEvent only: send this event through an UnreliableRemoteEvent
	-- (no resend, no order, may be dropped). For effects that are fine to lose.
	-- A message over about 900 bytes (counting the Roblox values it carries)
	-- goes reliably instead.
	unreliable: boolean?,
}

-- Who produced the evidence. Every NetService violation comes from what a
-- client sent, so it is "client": telemetry for AntiCheat, never enough to
-- punish a player by itself.
export type ViolationSource = "client"

-- (player, reason, severity, source) — installed by the server's AntiCheat
-- (Init), which decides escalation. Kept as a hook so this shared module never
-- reaches into ServerStorage. Violations before a handler is installed are dropped.
export type ViolationHandler = (player: Player, reason: string, severity: "soft" | "hard", source: ViolationSource) -> ()

-- Passed to definition-API handlers and context validators.
export type RpcContext = {
	player: Player,
	name: string,
}

-- A definition-API endpoint. `schema` validates the payload table; `validate`
-- checks server-side context (permission, ownership, state). A `mutation`
-- endpoint must have `validate` and `concurrency = 1`; repeated request ids
-- within 30 s run its handler once.
-- By default a payload that carries any Roblox value is refused. With
-- `allowInstances = true` it may carry Instances (as values, not table keys);
-- `validate` is then required, because a client can send any Instance it can
-- see: check that this player may use this one. An Instance the server has just
-- destroyed usually still arrives, with Parent = nil: check in `handler` that it is
-- still in place. A request whose Instance the server cannot see (one made on the
-- client) is refused with code "SCHEMA" and raises no AntiCheat flag.
export type RpcDefinition = {
	schema: (payload: any) -> (boolean, ...any), -- a Gaxia.Guard check fits
	handler: (context: RpcContext, payload: any) -> ...any,
	validate: ((context: RpcContext, payload: any) -> boolean)?,
	mutation: boolean?,
	rate: number?,
	burst: number?,
	budget: string?,
	concurrency: number?,
	allowInstances: boolean?,
}

-- What Net.Client.Invoke returns: `{ ok = true, data = ... }` or `{ ok = false, code = "..." }`
-- (code is one of NetProtocol.Code).
export type RpcResult = { [string]: any }

-- Returned by Net.Server.RegisterEvent / RegisterFunction.
export type RegistrationHandle = {
	-- Stops the endpoint; the same name can then be registered again.
	Destroy: (self: RegistrationHandle) -> (),
	IsActive: (self: RegistrationHandle) -> boolean,
}

export type RpcMetrics = {
	received: number,
	accepted: number,
	rejected: number,
	inFlight: number,
	handlerErrors: number,
	idempotentHits: number,
	totalHandlerSeconds: number,
	maxHandlerSeconds: number,
	reasons: { [string]: number },
}

-- ── Folder bootstrap ──

-- ReplicatedStorage.Events/Net. The server creates it when NetService is first
-- required (the server loader does that before any player joins). The client
-- resolves it on first use instead of in this module body, which can run inside
-- the Gaxia loader's __index metamethod where waiting is not allowed; by then the
-- folder has replicated, so the lookup normally finds it without waiting.
local netFolder: Folder? = nil

local function ensureServerFolders(): Folder
	local events = ReplicatedStorage:FindFirstChild("Events")
	if not events then
		events = Instance.new("Folder")
		events.Name = "Events"
		events.Parent = ReplicatedStorage
	end
	local found = (events :: Instance):FindFirstChild("Net")
	if not found then
		local net = Instance.new("Folder")
		net.Name = "Net"
		net.Parent = events
		found = net
	end
	return found :: Folder
end

local function getNetFolder(): Folder
	local cached = netFolder
	if cached then
		return cached
	end
	local folder: Folder
	if IS_SERVER then
		folder = ensureServerFolders()
	else
		local events = ReplicatedStorage:FindFirstChild("Events") or ReplicatedStorage:WaitForChild("Events", 10)
		assert(events, "[NetService] ReplicatedStorage.Events folder missing")
		local found = events:FindFirstChild("Net") or events:WaitForChild("Net", 10)
		assert(found, "[NetService] Events.Net folder missing on client")
		folder = found :: Folder
	end
	netFolder = folder
	return folder
end

if IS_SERVER then
	getNetFolder()
end

-- ── Per-player request state ──
-- Weak keys so GC collects entries when the Player Instance is GC'd (and
-- PlayerRemoving clears them at once).
type Bucket = { tokens: number, lastClock: number }
-- Each registration gets a monotonically increasing scope. A logical RPC name
-- can be destroyed and re-registered, so its mutable request state must never
-- be keyed by that reusable name.
type RegistrationScope = number

local buckets: { [Player]: { [RegistrationScope]: Bucket } } = setmetatable({}, { __mode = "k" }) :: any
local globalBuckets: { [Player]: Bucket } = setmetatable({}, { __mode = "k" }) :: any
local sessionKeys: { [Player]: number } = setmetatable({}, { __mode = "k" }) :: any
local replayWindows: { [Player]: { [RegistrationScope]: any } } = setmetatable({}, { __mode = "k" }) :: any
local inFlight: { [Player]: { [RegistrationScope]: number } } = setmetatable({}, { __mode = "k" }) :: any
-- A destroy/re-register cycle receives a new scope for replay/cache isolation,
-- but it must not let a new definition bypass work already in progress for the
-- same logical RPC.
local logicalInFlight: { [Player]: { [string]: number } } = setmetatable({}, { __mode = "k" }) :: any
local requestCaches: { [Player]: { [RegistrationScope]: any } } = setmetatable({}, { __mode = "k" }) :: any
local clientSessionKey: number? = nil
local sessionRng = Random.new()
local wireNameOwners: { [string]: string } = {}
local metricsByName: { [string]: RpcMetrics } = {}

local function metricsFor(name: string): RpcMetrics
	local existing = metricsByName[name]
	if existing then
		return existing
	end
	local metrics: RpcMetrics = {
		received = 0,
		accepted = 0,
		rejected = 0,
		inFlight = 0,
		handlerErrors = 0,
		idempotentHits = 0,
		totalHandlerSeconds = 0,
		maxHandlerSeconds = 0,
		reasons = {},
	}
	metricsByName[name] = metrics
	return metrics
end

local function recordReceived(name: string): ()
	metricsFor(name).received += 1
end

local function recordAccepted(name: string): ()
	metricsFor(name).accepted += 1
end

local function recordRejected(name: string, code: string): ()
	local metrics = metricsFor(name)
	metrics.rejected += 1
	metrics.reasons[code] = (metrics.reasons[code] or 0) + 1
end

local function recordHandlerResult(name: string, elapsed: number, succeeded: boolean): ()
	local metrics = metricsFor(name)
	metrics.totalHandlerSeconds += elapsed
	metrics.maxHandlerSeconds = math.max(metrics.maxHandlerSeconds, elapsed)
	if not succeeded then
		metrics.handlerErrors += 1
	end
end

local function getBucket(player: Player, scope: RegistrationScope, burst: number): Bucket
	local perPlayer = buckets[player]
	if not perPlayer then
		perPlayer = {}
		buckets[player] = perPlayer
	end
	local b = perPlayer[scope]
	if not b then
		b = { tokens = burst, lastClock = os.clock() }
		perPlayer[scope] = b
	end
	return b
end

-- Refill (linear top-up at `rate` tokens/sec, capped at `burst`), then take one.
local function consumeBucket(bucket: Bucket, rate: number, burst: number): boolean
	local now = os.clock()
	bucket.tokens = math.min(burst, bucket.tokens + (now - bucket.lastClock) * rate)
	bucket.lastClock = now
	if bucket.tokens < 1 then
		return false
	end
	bucket.tokens -= 1
	return true
end

-- ── Violations (AntiCheat hook) ──

local violationHandler: ViolationHandler? = nil

local function reportViolation(player: Player, reason: string, severity: "soft" | "hard"): ()
	local handler = violationHandler
	if handler then
		handler(player, reason, severity, "client")
	end
end

-- Messages a client can trigger (a validator that errors on its input) and ones a
-- script can repeat every frame are throttled per remote so they cannot flood Output.
local WARN_INTERVAL: number = 10
local lastWarn: { [string]: number } = {}

-- False when `key` was already announced in the last WARN_INTERVAL seconds.
local function mayAnnounce(key: string): boolean
	local now = os.clock()
	local last = lastWarn[key]
	if last and now - last < WARN_INTERVAL then
		return false
	end
	lastWarn[key] = now
	return true
end

local function throttledWarn(key: string, message: string): ()
	if mayAnnounce(key) then
		warn(message)
	end
end

-- ── Internal helpers ──

-- Global bucket first (all of a player's remotes together), then the RPC's own.
-- Returns the violation category on failure: "GlobalRate" | "Rate".
local function consume(player: Player, scope: RegistrationScope, opts: RemoteOpts?): (boolean, string?)
	local global = globalBuckets[player]
	if not global then
		global = { tokens = GLOBAL_BURST, lastClock = os.clock() }
		globalBuckets[player] = global
	end
	if not consumeBucket(global, GLOBAL_RATE, GLOBAL_BURST) then
		return false, "GlobalRate"
	end
	local rate = (opts and opts.rate) or DEFAULT_RATE
	local burst = (opts and opts.burst) or DEFAULT_BURST
	if consumeBucket(getBucket(player, scope, burst), rate, burst) then
		return true, nil
	end
	return false, "Rate"
end

-- "ok" | "rejected" | "errored". A predicate that errors rejects the request.
local function validateArgs(name: string, validators: { (any) -> (boolean, ...any) }?, args: { any }): "ok" | "rejected" | "errored"
	if not validators then
		return "ok"
	end
	for i, predicate in ipairs(validators) do
		local called, passed = pcall(predicate, args[i])
		if not called then
			throttledWarn(`validator:{name}`, `[NetService] validator {i} of remote '{name}' errored (request rejected): {tostring(passed)}`)
			return "errored"
		end
		if not passed then
			return "rejected"
		end
	end
	return "ok"
end

local function getServerSessionKey(player: Player): number
	local existing = sessionKeys[player]
	if existing then
		return existing
	end
	local key = sessionRng:NextInteger(1, 0x7FFFFFFF)
	sessionKeys[player] = key
	return key
end

local function deriveTransportKey(sessionKey: number, name: string): number
	local hash = 5381
	for index = 1, #name do
		hash = bit32.band(hash * 33 + string.byte(name, index), 0xFFFFFFFF)
	end
	local derived = bit32.bxor(sessionKey, hash)
	return if derived == 0 then 0xA341316C else derived
end

-- Checks the decoded argument list: a whole-number count up to MAX_ARGUMENTS
-- and no keys besides 1..count and n.
local function validArgumentList(decoded: any): boolean
	local count = decoded.n
	if typeof(count) ~= "number" or count % 1 ~= 0 or count < 0 or count > MAX_ARGUMENTS then
		return false
	end
	for argumentKey in pairs(decoded) do
		if argumentKey ~= "n" then
			if typeof(argumentKey) ~= "number" or argumentKey % 1 ~= 0 or argumentKey < 1 or argumentKey > count then
				return false
			end
		end
	end
	return true
end

-- Server: decodes a client message (masked with the player's transport key,
-- with a nonce, refs only for `allowInstances`) against the endpoint's payload
-- budget, refusing an oversized buffer before reading it. Returns (ok, args,
-- nonce), or (false, nil, nil, code) for a refusal that is not the client's fault.
local function decodeInbound(key: number, name: string, data: any, refs: any, opts: RemoteOpts?): (boolean, { any }?, number?, string?)
	local budget = NetProtocol.GetBudget(opts and opts.budget)
	local allowInstances = opts ~= nil and opts.allowInstances == true
	local limits: NetCodec.DecodeLimits = {
		maxDepth = budget.maxDepth,
		maxNodes = budget.maxNodes,
		maxEntries = budget.maxEntries,
		maxStringBytes = budget.maxStringBytes,
		maxTotalStringBytes = budget.maxTotalStringBytes,
		maxBufferBytes = budget.maxBufferBytes,
		allowRefs = allowInstances,
		instancesOnly = allowInstances,
	}
	if typeof(data) ~= "buffer" or buffer.len(data) > NetCodec.MaxBytes(limits) then
		return false, nil, nil, nil
	end
	local ok, decoded, nonce = pcall(NetCodec.Decode, data, refs, deriveTransportKey(key, name), limits)
	if not ok and (decoded :: any) == NetCodec.MISSING_INSTANCE then
		return false, nil, nil, NetProtocol.Code.SCHEMA
	end
	if not ok or typeof(decoded) ~= "table" or not validArgumentList(decoded) then
		return false, nil, nil, nil
	end
	return true, decoded, nonce, nil
end

-- Client: decodes a server message (not masked).
local function decodeOutbound(data: any, refs: any): (boolean, { any }?)
	local ok, decoded = pcall(function(): { [any]: any }
		return (NetCodec.Decode(data, refs, nil))
	end)
	if not ok or typeof(decoded) ~= "table" or not validArgumentList(decoded) then
		return false, nil
	end
	return true, decoded
end

-- Client: a message for the server, masked with the transport key and a fresh
-- nonce (the server rejects a nonce it has seen). Returns (buffer, refs).
local function encodeInbound(key: number, name: string, args: { any }): (buffer, { [string]: any }?)
	local message, refs = NetCodec.Encode(args, {
		key = deriveTransportKey(key, name),
		nonce = sessionRng:NextInteger(1, 0x7FFFFFFF),
	})
	return message, NetCodec.WireRefs(refs)
end

-- Server: a message for clients (not masked, so one encoding serves everyone).
local function encodeOutbound(args: { any }): (buffer, { any }?)
	return NetCodec.Encode(args)
end

-- Server: the encoded answer to an invoke the gateway rejected (`code`).
local function encodeReject(name: string, opts: RemoteOpts?, code: string): (buffer, { [string]: any }?)
	local reject = opts and opts.reject
	if reject then
		local result = table.pack(pcall(reject, code))
		if result[1] then
			local message, refs = encodeOutbound(table.pack(table.unpack(result, 2, result.n)))
			return message, NetCodec.WireRefs(refs)
		end
		warn(`[NetService] rejection formatter for '{name}' errored: {tostring(result[2])}`)
	end
	local message = encodeOutbound(table.pack(nil))
	return message, nil
end

local function acceptNonce(player: Player, scope: RegistrationScope, nonce: number?): boolean
	if not NetProtocol.IsValidNonce(nonce) then
		return false
	end
	local perPlayer = replayWindows[player]
	if not perPlayer then
		perPlayer = {}
		replayWindows[player] = perPlayer
	end
	local window = perPlayer[scope]
	if not window then
		window = NetProtocol.NewReplayWindow()
		perPlayer[scope] = window
	end
	return NetProtocol.RememberNonce(window, nonce :: number)
end

local function tryAcquire(player: Player, scope: RegistrationScope, name: string, opts: RemoteOpts?): boolean
	local limit = math.floor((opts and opts.concurrency) or DEFAULT_CONCURRENCY)
	if limit < 1 then
		return false
	end
	local perPlayer = inFlight[player]
	if not perPlayer then
		perPlayer = {}
		inFlight[player] = perPlayer
	end
	local perLogical = logicalInFlight[player]
	if not perLogical then
		perLogical = {}
		logicalInFlight[player] = perLogical
	end
	local current = perPlayer[scope] or 0
	local logicalCurrent = perLogical[name] or 0
	if current >= limit or logicalCurrent >= limit then
		return false
	end
	perPlayer[scope] = current + 1
	perLogical[name] = logicalCurrent + 1
	metricsFor(name).inFlight += 1
	return true
end

local function release(player: Player, scope: RegistrationScope, name: string): ()
	local perPlayer = inFlight[player]
	if perPlayer then
		local current = perPlayer[scope]
		if current and current > 0 then
			if current == 1 then
				perPlayer[scope] = nil
			else
				perPlayer[scope] = current - 1
			end
		end
	end
	local perLogical = logicalInFlight[player]
	if perLogical then
		local current = perLogical[name]
		if current and current > 0 then
			if current == 1 then
				perLogical[name] = nil
			else
				perLogical[name] = current - 1
			end
		end
	end
	-- release is called exactly once after a successful tryAcquire. PlayerRemoving
	-- may have cleared the per-player table while a yielding handler completes,
	-- but that must not leave the aggregate metric permanently elevated.
	local metrics = metricsFor(name)
	metrics.inFlight = math.max(0, metrics.inFlight - 1)
end

-- AntiCheat reason category for a NetProtocol structural rejection code. A type the
-- server refuses is evidence too: Net's own client never sends one (see refusedToSend).
local STRUCTURE_CATEGORY: { [string]: string } = {
	[NetProtocol.Code.BUDGET] = "Budget",
	[NetProtocol.Code.INVALID_NUMBER] = "InvalidNumber",
	[NetProtocol.Code.UNSUPPORTED_TYPE] = "UnsupportedType",
	[NetProtocol.Code.MALFORMED] = "Malformed",
}

-- Rejects with (`Remote<category>:<name>`, "soft") and records the metric code.
local function rejectInbound(player: Player, name: string, category: string, code: string): ()
	reportViolation(player, `Remote{category}:{name}`, "soft")
	recordRejected(name, code)
end

-- The gates every inbound request passes, in this order: rate (global, then
-- per-RPC), bounded decode, structural budget, argument count, validators,
-- replay. Returns the decoded args, or nil and the NetProtocol rejection code.
local function validateInbound(player: Player, name: string, scope: RegistrationScope, data: any, refs: any, opts: RemoteOpts?): ({ any }?, string?)
	local consumed, rateCategory = consume(player, scope, opts)
	if not consumed then
		local category = rateCategory or "Rate"
		rejectInbound(player, name, category, if category == "GlobalRate" then "GLOBAL_RATE" else "RPC_RATE")
		return nil, NetProtocol.Code.RATE_LIMITED
	end
	local decoded, args, nonce, blameless = decodeInbound(getServerSessionKey(player), name, data, refs, opts)
	if blameless then
		-- Not proof of cheating: a LocalScript may have made the Instance.
		recordRejected(name, blameless)
		return nil, blameless
	end
	if not decoded or not args then
		rejectInbound(player, name, "Malformed", NetProtocol.Code.MALFORMED)
		return nil, NetProtocol.Code.MALFORMED
	end
	local structurallyValid, structureCode = NetProtocol.ValidatePayload(args, opts and opts.budget, opts and opts.allowInstances)
	if not structurallyValid then
		local code = structureCode or NetProtocol.Code.BUDGET
		rejectInbound(player, name, STRUCTURE_CATEGORY[code] or "Budget", code)
		return nil, code
	end
	if opts and opts.argumentCount ~= nil and (args :: any).n ~= opts.argumentCount then
		rejectInbound(player, name, "ArgumentCount", NetProtocol.Code.SCHEMA)
		return nil, NetProtocol.Code.SCHEMA
	end
	local verdict = validateArgs(name, opts and opts.validators, args)
	if verdict ~= "ok" then
		-- A validator that errors already warned (throttled); it is not the
		-- client's fault, so only a plain rejection raises an AntiCheat flag.
		if verdict == "rejected" then
			reportViolation(player, `RemoteValidation:{name}`, (opts and opts.validationSeverity) or "soft")
		end
		recordRejected(name, NetProtocol.Code.SCHEMA)
		return nil, NetProtocol.Code.SCHEMA
	end
	-- Only a fully decoded, structurally valid and schema-valid request may
	-- consume replay state. Otherwise forged malformed messages could evict a
	-- player's valid nonce window without ever being eligible for a handler.
	if not acceptNonce(player, scope, nonce) then
		rejectInbound(player, name, "Replay", NetProtocol.Code.REPLAY)
		return nil, NetProtocol.Code.REPLAY
	end
	return args, nil
end

-- The 32-bit hash of a logical RPC name: its remote's name and its id in batches.
local function nameHash(name: string): number
	local hash = 5381
	for index = 1, #name do
		hash = bit32.band(hash * 33 + string.byte(name, index), 0xFFFFFFFF)
	end
	return hash
end

-- Remote instances are named by a hash of the logical name ("r%08x"), so the
-- Explorer does not list every RPC by name. The handshake keeps its own name.
local function wireName(name: string): string
	assert(#name > 0, "[NetService] remote name cannot be empty")
	if name == HANDSHAKE_NAME then
		return name
	end
	local encoded = string.format("r%08x", nameHash(name))
	if IS_SERVER then
		local owner = wireNameOwners[encoded]
		assert(not owner or owner == name, `[NetService] remote name hash collision: '{owner}' and '{name}'`)
		wireNameOwners[encoded] = name
	end
	return encoded
end

-- Get-or-create remote of the requested class under Net folder. On the client
-- this waits up to 10s for replication; on the server it creates immediately.
-- `allowInstances` (server, a registration): marks the remote as taking Instances
-- or not; set before a new remote is parented, so clients never see it unmarked.
local function getOrCreate(className: string, name: string, allowInstances: boolean?): Instance
	if name == HANDSHAKE_NAME then
		assert(className == "RemoteFunction", `[NetService] RPC '{HANDSHAKE_NAME}' is reserved for the session handshake`)
	end
	local folder = getNetFolder()
	local instanceName = wireName(name)
	local existing = folder:FindFirstChild(instanceName)
	if existing then
		assert(
			existing.ClassName == className,
			`[NetService] '{name}' is a {existing.ClassName}, expected {className} (changing remote kind is not supported)`
		)
		if allowInstances ~= nil then
			existing:SetAttribute(ALLOW_INSTANCES_ATTRIBUTE, if allowInstances then true else nil)
		end
		return existing
	end
	if IS_SERVER then
		local inst = Instance.new(className)
		inst.Name = instanceName
		if allowInstances then
			inst:SetAttribute(ALLOW_INSTANCES_ATTRIBUTE, true)
		end
		inst.Parent = folder
		return inst
	end
	local waited = folder:WaitForChild(instanceName, 10)
	if not waited then
		error(`[NetService] Remote '{name}' not registered by server`)
	end
	return waited
end

-- Client: wait (without a time limit) for the server to create remote `name`.
-- Warns once after a few seconds, naming the remote and how to declare it.
local CLIENT_WAIT_WARN_AFTER: number = 5

local function waitForClientRemote(className: string, name: string, caller: string): Instance
	local folder = getNetFolder()
	local instanceName = wireName(name)
	local found = folder:FindFirstChild(instanceName)
	if not found then
		local warnThread = task.delay(CLIENT_WAIT_WARN_AFTER, function()
			warn(
				`[NetService] {caller}('{name}') is still waiting: the server has not created remote '{name}'. The server must declare it at the top level of a Script: Net.DeclareEvent("{name}") (server → client only) or Net.OnServer("{name}", handler).`
			)
		end)
		-- No timeout: a remote the server never creates shows up as a stuck thread
		-- (Roblox also prints its "Infinite yield possible" line).
		found = folder:WaitForChild(instanceName)
		task.cancel(warnThread)
	end
	local inst = found :: Instance
	assert(inst.ClassName == className, `[NetService] '{name}' is a {inst.ClassName}, expected {className}`)
	return inst
end

-- xpcall handler for server handlers: the error text first (so Output links its
-- script line), then the handler's stack.
local function handlerTraceback(err: any): string
	return `{tostring(err)}\n{debug.traceback("Stack:", 2)}`
end

-- Red in Output on its own thread, so the request itself still completes.
local function reportHandlerError(trace: any, note: string): ()
	task.spawn(error, `{tostring(trace)}\n[NetService] ({note})`, 0)
end

-- ── Module ──

local Net = {}

-- Defined further down (server → client delivery).
local sendToClient: (player: Player, id: number, name: string, message: buffer, refs: { any }?) -> ()
local flushPlayer: (player: Player) -> ()
local deliver: (name: string, handler: (...any) -> (), message: buffer, refs: { any }?) -> ()
local listenForBatches: () -> ()

Net.Server = {}
Net.Client = {}

-- ── Registrations ──

type RegistrationState = {
	kind: "event" | "function",
	api: "legacy" | "definition",
	active: boolean,
	scope: RegistrationScope,
	connection: RBXScriptConnection?,
	remoteFunction: RemoteFunction?,
}

type Drain = { connection: RBXScriptConnection, scope: RegistrationScope }

-- The current registration per logical name, and the draining listeners
-- DeclareEvent installed (removed once a handler registers).
local registrations: { [string]: RegistrationState } = {}
local drains: { [string]: Drain } = {}
local nextRegistrationScope: RegistrationScope = 0

local function newScope(): RegistrationScope
	nextRegistrationScope += 1
	return nextRegistrationScope
end

local function isPositiveFinite(value: any): boolean
	return typeof(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge and value > 0
end

local function clearRegistrationState(scope: RegistrationScope): ()
	for _, perPlayer in pairs(buckets) do
		perPlayer[scope] = nil
	end
	for _, perPlayer in pairs(replayWindows) do
		perPlayer[scope] = nil
	end
	for _, perPlayer in pairs(inFlight) do
		perPlayer[scope] = nil
	end
	for _, perPlayer in pairs(requestCaches) do
		perPlayer[scope] = nil
	end
end

local function deactivateRegistration(name: string, state: RegistrationState): ()
	if not state.active then
		return
	end
	state.active = false
	if state.connection then
		state.connection:Disconnect()
		state.connection = nil
	end
	local remoteFunction = state.remoteFunction
	if remoteFunction then
		-- (the definitions type OnServerInvoke as non-optional; nil unbinds it)
		(remoteFunction :: any).OnServerInvoke = nil
		state.remoteFunction = nil
	end
	clearRegistrationState(state.scope)
	if registrations[name] == state then
		registrations[name] = nil
	end
end

local function removeDrain(name: string): ()
	local drain = drains[name]
	if drain then
		drain.connection:Disconnect()
		clearRegistrationState(drain.scope)
		drains[name] = nil
	end
end

-- Claims `name` for a new registration. Definition endpoints fail closed on any
-- duplicate. Legacy Net.OnServer / Net.OnInvoke keep their documented behaviour:
-- a second Net.OnServer warns and both handlers run; a second Net.OnInvoke
-- warns and replaces the first.
local function claimRegistration(name: string, kind: "event" | "function", api: "legacy" | "definition"): RegistrationState
	assert(typeof(name) == "string" and #name > 0, "RPC name must be a non-empty string")
	assert(name ~= HANDSHAKE_NAME, `[NetService] RPC '{HANDSHAKE_NAME}' is reserved`)
	local previous = registrations[name]
	if previous then
		assert(
			previous.api == "legacy" and api == "legacy",
			`[NetService] RPC '{name}' is already registered`
		)
		assert(
			previous.kind == kind,
			`[NetService] RPC '{name}' is already registered as a {previous.kind}; changing remote kind is not supported`
		)
		if kind == "event" then
			warn(
				`[NetService] Net.OnServer('{name}') registered twice: every handler runs for each event. Register each remote once, at the top level of a Script.`
			)
		else
			warn(
				`[NetService] Net.OnInvoke('{name}') registered twice: the new handler replaces the previous one. Register each remote once, at the top level of a Script.`
			)
			deactivateRegistration(name, previous)
		end
	end
	if kind == "event" then
		removeDrain(name)
	end
	local state: RegistrationState = {
		kind = kind,
		api = api,
		active = true,
		scope = newScope(),
		connection = nil,
		remoteFunction = nil,
	}
	registrations[name] = state
	return state
end

local function assertDefinition(name: string, definition: RpcDefinition, kind: "event" | "function"): RegistrationState
	assert(typeof(name) == "string" and #name > 0, "RPC name must be a non-empty string")
	assert(typeof(definition) == "table", "RPC definition must be a table")
	assert(typeof(definition.schema) == "function", `[NetService] RPC '{name}' requires schema`)
	assert(typeof(definition.handler) == "function", `[NetService] RPC '{name}' requires handler`)
	if definition.mutation then
		assert(typeof(definition.validate) == "function", `[NetService] mutation RPC '{name}' requires context validation`)
		assert(definition.concurrency == 1, `[NetService] mutation RPC '{name}' must use concurrency = 1`)
	end
	if definition.allowInstances then
		assert(typeof(definition.validate) == "function", `[NetService] RPC '{name}' with allowInstances requires validate`)
	end
	assert(NetProtocol.IsBudgetName(definition.budget or "small"), `[NetService] RPC '{name}' uses an unknown budget profile`)
	if definition.rate ~= nil then
		assert(isPositiveFinite(definition.rate), `[NetService] RPC '{name}' rate must be positive and finite`)
	end
	if definition.burst ~= nil then
		assert(isPositiveFinite(definition.burst), `[NetService] RPC '{name}' burst must be positive and finite`)
	end
	if definition.concurrency ~= nil then
		assert(
			isPositiveFinite(definition.concurrency) and (definition.concurrency :: number) % 1 == 0,
			`[NetService] RPC '{name}' concurrency must be a positive integer`
		)
	end
	return claimRegistration(name, kind, "definition")
end

local function requestEnvelope(value: any): boolean
	if typeof(value) ~= "table" or not NetProtocol.IsValidRequestId(value.requestId) then
		return false
	end
	for key in pairs(value) do
		if key ~= "requestId" and key ~= "payload" then
			return false
		end
	end
	return true
end

local function definitionOpts(definition: RpcDefinition): RemoteOpts
	return {
		rate = definition.rate,
		burst = definition.burst,
		budget = definition.budget or "small",
		concurrency = definition.concurrency,
		argumentCount = 1,
		allowInstances = definition.allowInstances == true,
		validators = {
			function(value: any): boolean
				return requestEnvelope(value) and definition.schema(value.payload)
			end,
		},
		reject = function(code: string)
			return { ok = false, code = code }
		end,
	}
end

local function requestCacheFor(player: Player, scope: RegistrationScope): any
	local perPlayer = requestCaches[player]
	if not perPlayer then
		perPlayer = {}
		requestCaches[player] = perPlayer
	end
	local cache = perPlayer[scope]
	if not cache then
		cache = NetProtocol.NewRequestCache()
		perPlayer[scope] = cache
	end
	return cache
end

local function contextIsAllowed(definition: RpcDefinition, player: Player, name: string, payload: any): (boolean, RpcContext)
	local context: RpcContext = { player = player, name = name }
	local validate = definition.validate
	if not validate then
		return true, context
	end
	local ok, allowed = xpcall(function()
		return validate(context, payload)
	end, debug.traceback)
	if ok and allowed == true then
		return true, context
	end
	if not ok then
		throttledWarn(`context:{name}`, `[NetService] context validator for '{name}' errored: {tostring(allowed)}`)
	end
	rejectInbound(player, name, "Forbidden", NetProtocol.Code.FORBIDDEN)
	return false, context
end

local function bindWithRollback(name: string, state: RegistrationState, binder: () -> Instance): Instance
	local ok, result = xpcall(binder, debug.traceback)
	if ok then
		return result
	end
	deactivateRegistration(name, state)
	error(result, 0)
end

local function registrationHandle(name: string, state: RegistrationState): RegistrationHandle
	local handle = {}
	function handle.Destroy(_self: RegistrationHandle): ()
		deactivateRegistration(name, state)
	end
	function handle.IsActive(_self: RegistrationHandle): boolean
		return state.active
	end
	return handle :: any
end

-- The key only deters basic inspection. Because it is delivered to client code,
-- it must never be treated as authentication or replace server validation.
if IS_SERVER then
	local folder = getNetFolder()
	local existing = folder:FindFirstChild(HANDSHAKE_NAME)
	assert(not existing or existing:IsA("RemoteFunction"), "[NetService] handshake name collision")
	local handshake = (existing or Instance.new("RemoteFunction")) :: RemoteFunction
	handshake.Name = HANDSHAKE_NAME
	handshake.OnServerInvoke = function(player: Player): number
		return getServerSessionKey(player)
	end
	handshake.Parent = folder
	Players.PlayerRemoving:Connect(function(player: Player)
		sessionKeys[player] = nil
		buckets[player] = nil
		globalBuckets[player] = nil
		replayWindows[player] = nil
		inFlight[player] = nil
		logicalInFlight[player] = nil
		requestCaches[player] = nil
	end)
end

local function getClientSessionKey(): number
	local cached = clientSessionKey
	if cached then
		return cached
	end
	local handshake = getOrCreate("RemoteFunction", HANDSHAKE_NAME) :: RemoteFunction
	local key = handshake:InvokeServer()
	assert(typeof(key) == "number", "[NetService] server returned an invalid session key")
	clientSessionKey = key
	return key
end

-- ── Server → client delivery (batches and unreliable events) ──
-- Every Net message to a client is queued and sent in one remote call per
-- player per frame (Heartbeat), through one shared RemoteEvent. An event
-- declared with { unreliable = true } goes at once through an
-- UnreliableRemoteEvent instead. Messages keep their order within a batch;
-- a game's own remotes fired in the same frame can arrive before them.
local BATCH_NAME: string = "_gxb"
local UNRELIABLE_NAME: string = "_gxu"
local UNRELIABLE_MAX_BYTES: number = 900 -- Roblox drops an unreliable payload over 1,000 bytes
local PENDING_PER_REMOTE: number = 64

-- Names declared unreliable (Net.DeclareEvent opts.unreliable).
local unreliableNames: { [string]: boolean } = {}
local outbox: { [Player]: { NetCodec.BatchRecord } } = {}
local flushConnection: RBXScriptConnection? = nil
local batchRemote: RemoteEvent? = nil
local unreliableRemote: UnreliableRemoteEvent? = nil

-- Sends `player`'s queued messages now, in one remote call.
function flushPlayer(player: Player): ()
	local records = outbox[player]
	if not records then
		return
	end
	outbox[player] = nil
	if player.Parent == Players then
		local packed, refs = NetCodec.PackBatch(records);
		(batchRemote :: RemoteEvent):FireClient(player, packed, refs)
	end
end

local function flushOutbox(): ()
	for player in outbox do
		flushPlayer(player)
	end
end

-- Queues (or, for an unreliable event, sends) one encoded message to `player`.
-- A message that carries Roblox values (an Instance, CFrame, ...) goes out at
-- once with what is queued before it: an Instance the client already has, but
-- the server destroys later in the frame, would otherwise arrive as nil.
function sendToClient(player: Player, id: number, name: string, message: buffer, refs: { any }?): ()
	-- The whole payload counts: batch framing (up to 14 bytes) and the refs
	-- travelling beside the buffer, or Roblox drops it instead of us sending it reliably.
	if unreliableNames[name] and buffer.len(message) + 14 + NetCodec.RefsBytes(refs) <= UNRELIABLE_MAX_BYTES then
		local packed, packedRefs = NetCodec.PackBatch({ { id = id, message = message, refs = refs } });
		(unreliableRemote :: UnreliableRemoteEvent):FireClient(player, packed, packedRefs)
		return
	end
	local records = outbox[player]
	if not records then
		records = {}
		outbox[player] = records
	end
	table.insert(records, { id = id, message = message, refs = refs })
	if refs then
		flushPlayer(player)
	elseif flushConnection == nil then
		flushConnection = RunService.Heartbeat:Connect(flushOutbox)
	end
end

-- Client side: handlers by RPC id, and messages that arrived before a handler.
type ClientHandler = { name: string, handler: (...any) -> () }
type PendingMessage = { message: buffer, refs: { any }? }
local clientHandlers: { [number]: { ClientHandler } } = {}
local pendingMessages: { [number]: { PendingMessage } } = {}
local listening: boolean = false

function deliver(name: string, handler: (...any) -> (), message: buffer, refs: { any }?): ()
	local decoded, args = decodeOutbound(message, refs)
	if decoded and args then
		task.spawn(handler, table.unpack(args, 1, (args :: any).n))
	else
		warn(`[NetService] Dropped malformed server payload for '{name}'`)
	end
end

local function onBatch(packed: any, refs: any): ()
	local ok, records = pcall(NetCodec.UnpackBatch, packed, refs)
	if not ok then
		warn(`[NetService] Dropped a malformed server batch: {tostring(records)}`)
		return
	end
	for _, record in ipairs(records) do
		local list = clientHandlers[record.id]
		if list then
			for _, entry in ipairs(list) do
				deliver(entry.name, entry.handler, record.message, record.refs)
			end
		else
			-- No handler yet (Net.OnClient not called): keep the latest few per remote.
			local queued = pendingMessages[record.id]
			if not queued then
				queued = {}
				pendingMessages[record.id] = queued
			end
			if #queued >= PENDING_PER_REMOTE then
				table.remove(queued, 1)
			end
			table.insert(queued, { message = record.message, refs = record.refs })
		end
	end
end

-- Client: connects the shared batch and unreliable remotes once.
function listenForBatches(): ()
	if listening then
		return
	end
	listening = true
	local folder = getNetFolder()
	local batch = folder:WaitForChild(BATCH_NAME) :: RemoteEvent
	batch.OnClientEvent:Connect(onBatch)
	local unreliable = folder:WaitForChild(UNRELIABLE_NAME) :: UnreliableRemoteEvent
	unreliable.OnClientEvent:Connect(onBatch)
end

if IS_SERVER then
	local folder = getNetFolder()
	local function sharedRemote(className: string, remoteName: string): Instance
		local existing = folder:FindFirstChild(remoteName)
		assert(not existing or existing.ClassName == className, `[NetService] '{remoteName}' name collision`)
		local remote = existing or Instance.new(className)
		remote.Name = remoteName
		remote.Parent = folder
		return remote
	end
	batchRemote = sharedRemote("RemoteEvent", BATCH_NAME) :: RemoteEvent
	unreliableRemote = sharedRemote("UnreliableRemoteEvent", UNRELIABLE_NAME) :: UnreliableRemoteEvent
	-- Clients never fire these: drop it (rate-limited) and report it as client evidence.
	local wrongWay = newScope()
	local function onWrongDirection(player: Player): ()
		if consume(player, wrongWay, nil) then
			reportViolation(player, `RemoteWrongDirection:{BATCH_NAME}`, "soft")
		end
	end
	(batchRemote :: RemoteEvent).OnServerEvent:Connect(onWrongDirection);
	(unreliableRemote :: UnreliableRemoteEvent).OnServerEvent:Connect(onWrongDirection)
	Players.PlayerRemoving:Connect(function(player: Player)
		outbox[player] = nil
	end)
end

-- Server: route remote violations to `handler` as (player, reason, severity,
-- "client"). Rate limits, malformed / oversized / replayed requests, busy
-- endpoints and failed context checks are "soft"; argument validators use
-- opts.validationSeverity (default "soft"). The AntiCheat orchestrator installs
-- this in its Init.
function Net.SetViolationHandler(handler: ViolationHandler?): ()
	assert(IS_SERVER, "Net.SetViolationHandler is server-only")
	violationHandler = handler
end

-- ── Server API ──

local function bindServerEvent(
	name: string,
	handler: (player: Player, ...any) -> (),
	opts: RemoteOpts?,
	state: RegistrationState,
	label: string
): RemoteEvent
	local re = getOrCreate("RemoteEvent", name, opts ~= nil and opts.allowInstances == true) :: RemoteEvent
	state.connection = re.OnServerEvent:Connect(function(player: Player, data: any, refs: any)
		if not state.active then
			return
		end
		recordReceived(name)
		local args = validateInbound(player, name, state.scope, data, refs, opts)
		if not args then
			return
		end
		if not tryAcquire(player, state.scope, name, opts) then
			rejectInbound(player, name, "Busy", NetProtocol.Code.BUSY)
			return
		end
		recordAccepted(name)
		local startedAt = os.clock()
		local ok, err = xpcall(function()
			handler(player, table.unpack(args, 1, (args :: any).n))
		end, handlerTraceback)
		release(player, state.scope, name)
		recordHandlerResult(name, os.clock() - startedAt, ok)
		if not ok then
			reportHandlerError(err, `error in the {label}('{name}') handler`)
		end
	end)
	return re
end

local function bindServerInvoke(
	name: string,
	handler: (player: Player, ...any) -> ...any,
	opts: RemoteOpts?,
	state: RegistrationState,
	label: string
): RemoteFunction
	local rf = getOrCreate("RemoteFunction", name, opts ~= nil and opts.allowInstances == true) :: RemoteFunction
	state.remoteFunction = rf
	local clientGot = if opts and opts.reject then "an INTERNAL error" else "nil"
	local function answer(player: Player, data: any, refs: any): (buffer, { [string]: any }?)
		if not state.active then
			return encodeReject(name, opts, NetProtocol.Code.FORBIDDEN)
		end
		recordReceived(name)
		local args, rejection = validateInbound(player, name, state.scope, data, refs, opts)
		if not args then
			return encodeReject(name, opts, rejection or NetProtocol.Code.MALFORMED)
		end
		if not tryAcquire(player, state.scope, name, opts) then
			rejectInbound(player, name, "Busy", NetProtocol.Code.BUSY)
			return encodeReject(name, opts, NetProtocol.Code.BUSY)
		end
		recordAccepted(name)
		local startedAt = os.clock()
		local results = table.pack(xpcall(function()
			return handler(player, table.unpack(args, 1, (args :: any).n))
		end, handlerTraceback))
		release(player, state.scope, name)
		recordHandlerResult(name, os.clock() - startedAt, results[1])
		if not results[1] then
			-- Red in Output (this request still answers), instead of an error
			-- re-raised inside the client's InvokeServer.
			reportHandlerError(results[2], `error in the {label}('{name}') handler; the client got {clientGot}`)
			return encodeReject(name, opts, NetProtocol.Code.INTERNAL)
		end
		local encodedOk, message, messageRefs = xpcall(function()
			return encodeOutbound(table.pack(table.unpack(results, 2, results.n)))
		end, debug.traceback)
		if not encodedOk then
			warn(`[NetService] response for '{name}' could not be encoded: {tostring(message)}`)
			return encodeReject(name, opts, NetProtocol.Code.INTERNAL)
		end
		return message, NetCodec.WireRefs(messageRefs)
	end
	rf.OnServerInvoke = function(player: Player, data: any, refs: any)
		local message, messageRefs = answer(player, data, refs)
		-- Messages the handler fired to this player go first, as they did when
		-- FireClient sent at once: the client's handlers run before Invoke returns.
		flushPlayer(player)
		return message, messageRefs
	end
	return rf
end

-- Server: run `handler` for each client FireServer of `name` (rate-limited, validated). Register once per name: a second registration warns and both handlers run. A handler error is red in Output (remote name + traceback).
function Net.OnServer(name: string, handler: (player: Player, ...any) -> (), opts: RemoteOpts?): RemoteEvent
	assert(IS_SERVER, "Net.OnServer is server-only")
	assert(typeof(handler) == "function", "Net.OnServer requires a handler")
	local state = claimRegistration(name, "event", "legacy")
	return bindWithRollback(name, state, function()
		return bindServerEvent(name, handler, opts, state, "Net.OnServer")
	end) :: RemoteEvent
end

-- Server: answer client InvokeServer calls of `name`. If `handler` errors, the error (remote name + traceback) is reported in Output and the client gets nil. A second registration warns and replaces the first.
function Net.OnInvoke(name: string, handler: (player: Player, ...any) -> ...any, opts: RemoteOpts?): RemoteFunction
	assert(IS_SERVER, "Net.OnInvoke is server-only")
	assert(typeof(handler) == "function", "Net.OnInvoke requires a handler")
	local state = claimRegistration(name, "function", "legacy")
	return bindWithRollback(name, state, function()
		return bindServerInvoke(name, handler, opts, state, "Net.OnInvoke")
	end) :: RemoteFunction
end

-- Server: create RemoteEvent `name` without a server handler, for events only the server fires (FireClient / FireAllClients). Clients can then Net.OnClient it at once. Client FireServer calls are drained (rate-limited by `opts`) so they never queue up. A later Net.OnServer for the same name takes over.
function Net.DeclareEvent(name: string, opts: RemoteOpts?): RemoteEvent
	assert(IS_SERVER, "Net.DeclareEvent is server-only")
	local re = getOrCreate("RemoteEvent", name) :: RemoteEvent
	if opts and opts.unreliable == true then
		unreliableNames[name] = true
	else
		unreliableNames[name] = nil
	end
	if registrations[name] == nil and not drains[name] then
		local scope = newScope()
		drains[name] = {
			scope = scope,
			connection = re.OnServerEvent:Connect(function(player: Player)
				local consumed, category = consume(player, scope, opts)
				if not consumed then
					reportViolation(player, `Remote{category or "Rate"}:{name}`, "soft")
				end
			end),
		}
	end
	return re
end

-- Server: fire `name` to one client.
function Net.FireClient(player: Player, name: string, ...: any): ()
	assert(IS_SERVER, "Net.FireClient is server-only")
	getOrCreate("RemoteEvent", name)
	local message, refs = encodeOutbound(table.pack(...))
	sendToClient(player, nameHash(name), name, message, refs)
end

-- Server: fire `name` to every client (encoded once).
function Net.FireAllClients(name: string, ...: any): ()
	assert(IS_SERVER, "Net.FireAllClients is server-only")
	getOrCreate("RemoteEvent", name)
	local message, refs = encodeOutbound(table.pack(...))
	local id = nameHash(name)
	for _, player in ipairs(Players:GetPlayers()) do
		sendToClient(player, id, name, message, refs)
	end
end

-- Server: fire `name` to every client except `exceptPlayer` (encoded once).
function Net.FireOtherClients(exceptPlayer: Player, name: string, ...: any): ()
	assert(IS_SERVER, "Net.FireOtherClients is server-only")
	getOrCreate("RemoteEvent", name)
	local message, refs = encodeOutbound(table.pack(...))
	local id = nameHash(name)
	for _, p in ipairs(Players:GetPlayers()) do
		if p ~= exceptPlayer then
			sendToClient(p, id, name, message, refs)
		end
	end
end

-- Server: per-RPC counters (received, accepted, rejected by code, in-flight,
-- handler errors, idempotent hits, handler time). No request payloads are kept.
-- With `name`, that RPC's counters ({} if none); without, a map of every RPC.
function Net.Server.GetMetrics(name: string?): { [string]: any }
	assert(IS_SERVER, "Net.Server.GetMetrics is server-only")
	local function copy(metrics: RpcMetrics): { [string]: any }
		return {
			received = metrics.received,
			accepted = metrics.accepted,
			rejected = metrics.rejected,
			inFlight = metrics.inFlight,
			handlerErrors = metrics.handlerErrors,
			idempotentHits = metrics.idempotentHits,
			totalHandlerSeconds = metrics.totalHandlerSeconds,
			maxHandlerSeconds = metrics.maxHandlerSeconds,
			reasons = table.clone(metrics.reasons),
		}
	end
	if name then
		local metrics = metricsByName[name]
		return if metrics then copy(metrics) else {}
	end
	local result: { [string]: any } = {}
	for rpcName, metrics in pairs(metricsByName) do
		result[rpcName] = copy(metrics)
	end
	return result
end

-- ── Client API ──

-- Client: true when the server would refuse `args` for a type in them; the caller
-- then sends nothing. Checked here because the server cannot tell a developer's
-- mistake from a forged message: it would drop it and flag an honest player. Says
-- so in red with the stack of the calling script, on its own thread so that script goes on.
local function refusedToSend(remote: Instance, name: string, caller: string, args: { any }): boolean
	local allowInstances = remote:GetAttribute(ALLOW_INSTANCES_ATTRIBUTE) == true
	for index = 1, (args :: any).n do
		local found, path, isKey = NetProtocol.FindUnsupportedType(args[index], allowInstances)
		if found then
			if mayAnnounce(`send:{name}:{found}`) then
				-- The definition API sends { requestId, payload }: name the caller's own table.
				local isDefinition = string.sub(caller, 1, 11) == "Net.Client."
				local where = if isDefinition then string.sub(path, 2) else `argument {index}{path}`
				local fix = if isKey
					then "Use string or number keys."
					elseif found == "Instance"
						then "Only an endpoint registered with Net.Server.RegisterEvent or RegisterFunction and allowInstances = true takes Instances."
					else "Send it as numbers or strings (for a Vector3: v.X, v.Y, v.Z)."
				local message =
					`[NetService] {caller}('{name}') was not sent: {where} has {if isKey then "a table key of the type" else "the type"} {found}, which the server refuses from a client. {fix}`
				task.spawn(error, `{message}\n{debug.traceback("Stack:", 3)}`, 0)
			end
			return true
		end
	end
	return false
end

-- Client: sends an event, unless refusedToSend.
local function sendEvent(name: string, caller: string, args: { any }): ()
	local re = getOrCreate("RemoteEvent", name) :: RemoteEvent
	local message, refs = encodeInbound(getClientSessionKey(), name, args)
	if not refusedToSend(re, name, caller, args) then
		re:FireServer(message, refs)
	end
end

-- Client: sends an invoke and returns the packed answer; nil when refusedToSend.
local function sendInvoke(name: string, caller: string, args: { any }): { any }?
	local rf = getOrCreate("RemoteFunction", name) :: RemoteFunction
	local message, messageRefs = encodeInbound(getClientSessionKey(), name, args)
	if refusedToSend(rf, name, caller, args) then
		return nil
	end
	local data, refs = rf:InvokeServer(message, messageRefs)
	local decoded, answer = decodeOutbound(data, refs)
	if not decoded or not answer then
		error(`[NetService] Server returned a malformed payload for '{name}'`)
	end
	return answer
end

-- Client: run `handler` for each server FireClient / FireAllClients of `name`. Waits (yields) until the server has created the remote; after 5 s it warns once, naming the remote. Messages sent before the handler was connected are delivered to it (the latest 64 per remote).
function Net.OnClient(name: string, handler: (...any) -> ()): RemoteEvent
	assert(not IS_SERVER, "Net.OnClient is client-only")
	local re = waitForClientRemote("RemoteEvent", name, "Net.OnClient") :: RemoteEvent
	listenForBatches()
	local id = nameHash(name)
	local list = clientHandlers[id]
	if not list then
		list = {}
		clientHandlers[id] = list
	end
	table.insert(list, { name = name, handler = handler })
	local queued = pendingMessages[id]
	if queued then
		pendingMessages[id] = nil
		for _, entry in ipairs(queued) do
			deliver(name, handler, entry.message, entry.refs)
		end
	end
	return re
end

-- Client: fire `name` to the server's Net.OnServer handler. Send numbers, strings, booleans, buffers and tables of them (string or number keys): with any other type (Vector3, CFrame, an Instance, ...) nothing is sent and a red error in Output names the remote and the type.
function Net.FireServer(name: string, ...: any): ()
	assert(not IS_SERVER, "Net.FireServer is client-only")
	sendEvent(name, "Net.FireServer", table.pack(...))
end

-- Returns whatever the server's OnInvoke handler returned (all values); nil when the server rejected the request, its handler errored, or nothing was sent because of a type Net.FireServer does not send either.
function Net.InvokeServer(name: string, ...: any): ...any
	assert(not IS_SERVER, "Net.InvokeServer is client-only")
	local answer = sendInvoke(name, "Net.InvokeServer", table.pack(...))
	if not answer then
		return nil
	end
	return table.unpack(answer, 1, (answer :: any).n)
end

-- ── Definition-based API ──
-- New endpoints use this API so service modules never own a Remote connection
-- or receive a raw Remote Instance. The legacy API above stays for existing
-- games. A name registered here cannot also be registered with the legacy API.

-- Server: register client → server event `name`. The payload must pass
-- `definition.schema`, then `definition.validate` (if any), before `handler`
-- runs. Errors on a duplicate name, a missing schema/handler, a mutation
-- endpoint without `validate` / with `concurrency ~= 1`, or `allowInstances`
-- without `validate`.
function Net.Server.RegisterEvent(name: string, definition: RpcDefinition): RegistrationHandle
	assert(IS_SERVER, "Net.Server.RegisterEvent is server-only")
	local state = assertDefinition(name, definition, "event")
	bindWithRollback(name, state, function()
		return bindServerEvent(name, function(player: Player, request: any)
			if not state.active then
				return
			end
			local payload = request.payload
			-- A player must still be connected after decode before any cache or
			-- handler side effect is considered.
			if player.Parent ~= Players then
				return
			end
			if definition.mutation then
				local cache = requestCacheFor(player, state.scope)
				if NetProtocol.GetCached(cache, request.requestId) ~= nil then
					metricsFor(name).idempotentHits += 1
					return
				end
			end
			local allowed, context = contextIsAllowed(definition, player, name, payload)
			if not allowed or not state.active or player.Parent ~= Players then
				return
			end
			if definition.mutation then
				local cache = requestCacheFor(player, state.scope)
				definition.handler(context, payload)
				NetProtocol.PutCached(cache, request.requestId, true)
				return
			end
			definition.handler(context, payload)
		end, definitionOpts(definition), state, "Net.Server.RegisterEvent")
	end)
	return registrationHandle(name, state)
end

-- Server: register client → server function `name`. The client's
-- Net.Client.Invoke gets `{ ok = true, data = handler(...) }`, or
-- `{ ok = false, code = ... }` when a gate rejects or the handler errors.
function Net.Server.RegisterFunction(name: string, definition: RpcDefinition): RegistrationHandle
	assert(IS_SERVER, "Net.Server.RegisterFunction is server-only")
	local state = assertDefinition(name, definition, "function")
	bindWithRollback(name, state, function()
		return bindServerInvoke(name, function(player: Player, request: any): any
			if not state.active then
				return { ok = false, code = NetProtocol.Code.FORBIDDEN }
			end
			local payload = request.payload
			if player.Parent ~= Players then
				return { ok = false, code = NetProtocol.Code.FORBIDDEN }
			end
			local cache = if definition.mutation then requestCacheFor(player, state.scope) else nil
			if cache then
				local cached = NetProtocol.GetCached(cache, request.requestId)
				if cached ~= nil then
					metricsFor(name).idempotentHits += 1
					return cached
				end
			end
			local allowed, context = contextIsAllowed(definition, player, name, payload)
			if not allowed or not state.active or player.Parent ~= Players then
				return { ok = false, code = NetProtocol.Code.FORBIDDEN }
			end
			local response = { ok = true, data = definition.handler(context, payload) }
			if cache then
				NetProtocol.PutCached(cache, request.requestId, response)
			end
			return response
		end, definitionOpts(definition), state, "Net.Server.RegisterFunction")
	end)
	return registrationHandle(name, state)
end

-- Client: a request id unique for this client session ("g3f9a1c_1", "g3f9a1c_2",
-- ...): a random prefix per Luau VM (each Actor has its own copy of this module)
-- plus a counter. The server keeps ids per player, so this is enough and costs
-- a few bytes instead of a 36-character GUID.
local requestPrefix: string = string.format("g%06x_", sessionRng:NextInteger(0, 0xFFFFFF))
local requestCounter: number = 0
local function nextRequestId(): string
	requestCounter += 1
	return requestPrefix .. requestCounter
end

-- Client: fire definition-API event `name` with one payload table. Pass the
-- same `requestId` to retry a mutation without running it twice. The payload
-- takes the types Net.FireServer takes, plus Instances with `allowInstances`.
function Net.Client.Fire(name: string, payload: any, requestId: string?): ()
	assert(not IS_SERVER, "Net.Client.Fire is client-only")
	local id = requestId or nextRequestId()
	assert(NetProtocol.IsValidRequestId(id), "Net.Client.Fire received an invalid request id")
	sendEvent(name, "Net.Client.Fire", table.pack({ requestId = id, payload = payload }))
end

-- Client: invoke definition-API function `name`. Returns `{ ok = true, data = ... }`
-- or `{ ok = false, code = ... }` (never errors on a server rejection). Code
-- "UNSUPPORTED_TYPE": nothing was sent, see Net.Client.Fire for the types.
function Net.Client.Invoke(name: string, payload: any, requestId: string?): RpcResult
	assert(not IS_SERVER, "Net.Client.Invoke is client-only")
	local id = requestId or nextRequestId()
	assert(NetProtocol.IsValidRequestId(id), "Net.Client.Invoke received an invalid request id")
	local answer = sendInvoke(name, "Net.Client.Invoke", table.pack({ requestId = id, payload = payload }))
	if not answer then
		return { ok = false, code = NetProtocol.Code.UNSUPPORTED_TYPE }
	end
	local result: any = answer[1]
	if typeof(result) ~= "table" or typeof(result.ok) ~= "boolean" then
		return { ok = false, code = NetProtocol.Code.INTERNAL }
	end
	return result
end

return Net
