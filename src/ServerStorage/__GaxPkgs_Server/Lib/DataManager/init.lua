--!strict
--[[
	Module : DataManager
	Location: ServerStorage.__GaxPkgs_Server.Lib.DataManager
	Purpose : ProfileStore wrapper exposing simple Get / Set / Save API per player.
	          Loads on PlayerAdded, ends sessions on PlayerRemoving, and fires lifecycle/change Signals.
	          Phase 17.2: resilient safeWrite helper (pcall + exponential backoff + request-budget wait)
	          for any external DataStore write — degrades gracefully when no real DataStore exists (Studio stub).
	          Phase 17.3: game:BindToClose() flushes every loaded profile (Save + EndSession) within the
	          shutdown deadline, as defense-in-depth on top of ProfileStore's own internal BindToClose,
	          and (optionally) writes a disaster-recovery backup — OFF by default.
	          Phase 17.4: DataMigration.Migrate runs on load (after Reconcile) to upgrade old schemas.
	          SetDefaults: game code adds default values for its own saved fields; they are
	          reconciled into every profile on load, right after DEFAULT_PROFILE.
	          AddImport: a game that saved in a DataStore of its own before brings those saves over.
]]

-- ── Services ──
local Players          = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local DataStoreService = game:GetService("DataStoreService")
local RunService       = game:GetService("RunService")

-- ── Dependencies ──
local Shared        = ReplicatedStorage.__GaxPkgs.Shared
local Signal        = require(Shared.Signal)
local Table         = require(Shared.Util.Table)
local Lifecycle     = require(script.Parent.ServiceLifecycle)
local Config        = require(script.Parent.Parent.Config)
local DataMigration = require(script.Parent.DataMigration)
-- ProfileStore (loleris; a server-only Wally dependency that `wally install` puts in
-- ServerStorage.__GaxPkgs_Server.ServerPackages) stays lazily required on the
-- first profile load: its module body probes the DataStore API, connects Heartbeat
-- and registers its own BindToClose, which must not happen just because something
-- required DataManager.

-- ── Settings (from Config.Data, read in Init) ──
-- Read in Init rather than at module load: a place whose Config.Data lacks a
-- section then fails only DataManager's Init (warned; GaxiaServer.Data returns
-- nil) instead of making every module that requires DataManager fail to load.
local PROFILE_STORE_NAME: string = ""
local PROFILE_KEY_PREFIX: string = ""
local WAIT_FOR_DEFAULT_TIMEOUT: number = 120
local SHUTDOWN_FLUSH_DEADLINE: number = 25
local WRITE_MAX_ATTEMPTS: number = 1
local WRITE_BASE_BACKOFF: number = 1
local WRITE_BUDGET_WAIT_STEP: number = 0.5
local WRITE_BUDGET_MAX_WAIT: number = 0
local BACKUP_ENABLED: boolean = false
local BACKUP_STORE_NAME: string = ""

local function readConfig(): ()
	local cfg = Config.Data
	PROFILE_STORE_NAME       = cfg.StoreName
	PROFILE_KEY_PREFIX       = cfg.KeyPrefix
	WAIT_FOR_DEFAULT_TIMEOUT = cfg.WaitForDefaultTimeout
	SHUTDOWN_FLUSH_DEADLINE  = cfg.ShutdownFlushDeadline
	WRITE_MAX_ATTEMPTS       = cfg.Write.MaxAttempts
	WRITE_BASE_BACKOFF       = cfg.Write.BaseBackoff
	WRITE_BUDGET_WAIT_STEP   = cfg.Write.BudgetWaitStep
	WRITE_BUDGET_MAX_WAIT    = cfg.Write.BudgetMaxWait
	BACKUP_ENABLED           = cfg.Backup.Enabled
	BACKUP_STORE_NAME        = cfg.Backup.StoreName
end

-- ── Types ──
export type PlayerData = {
	Coins: number,
	Gems: number,
	Level: number,
	Experience: number,
	Inventory: { [string]: number },
	Settings: { Music: boolean, SFX: boolean },
	PlayTime: number,
	LastLogin: number,
	-- Schema version read/written by DataMigration.Migrate (key: __version).
	-- Baseline = 1: the current DEFAULT_PROFILE shape IS schema v1. Existing
	-- unlabeled saves are normalised to v1 by Reconcile (their shape already
	-- matches); future schema changes bump to v2+ and register N→N+1 migrations.
	__version: number,
}

-- One older store of the game's own, brought into the player's data as it loads (AddImport).
export type ImportSpec = {
	-- Names this import in the saved data, so it runs once per player. Never change it.
	Name: string,
	-- Reads the player's old save. May yield. Return nil when there is none; let a failed
	-- DataStore call error, so that it is tried again.
	Read: (player: Player) -> any,
	-- Puts what Read returned into the player's data (change `data` in place). Must not yield.
	-- Not called when Read returned nil.
	Merge: (data: { [string]: any }, old: any) -> (),
	-- true: read and merge on every join, not only the first. For as long as servers with the
	-- old version of the game may still write the old store. Merge must then be able to run
	-- again: keep the better of the two values, never add them up.
	EveryJoin: boolean?,
}

-- ── Module ──
local DataManager = {}

-- Default profile schema: anything missing in saved data is filled via Reconcile.
DataManager.DEFAULT_PROFILE = {
	Coins      = 0,
	Gems       = 0,
	Level      = 1,
	Experience = 0,
	Inventory  = {} :: { [string]: number },
	Settings   = { Music = true, SFX = true },
	PlayTime   = 0,
	LastLogin  = 0,
	-- Schema baseline (see PlayerData.__version). currentVersion in DataMigration
	-- also defaults to 1, so Migrate is a clean no-op until a game bumps it.
	__version  = 1,
} :: PlayerData

-- SaveAndWait: seconds before the first and (doubling) the later retries, and how long to
-- wait for the last save after a leave.
local SAVE_CONFIRM_RETRY     : number = 10
local SAVE_CONFIRM_RETRY_MAX : number = 120
local SAVE_CONFIRM_LAST_WAIT : number = 30

-- AddImport: seconds before each further try of an old store that does not answer (the last one repeats).
local IMPORT_RETRIES : { number } = { 1, 2, 4, 8, 15, 30 }
-- Saved field that remembers which imports a player had: { [Name] = os.time() }.
local IMPORTS_KEY : string = "__imports"

-- Kick messages the player sees. Neutral on purpose: no internal names; details go to the server log.
local KICK_LOAD_FAILED = "Could not load your data. Please rejoin."
local KICK_SESSION_TAKEN = "Your data was opened on another server. Please rejoin."

-- ── Signals ──
-- (player, data) once the player's profile is loaded, reconciled and migrated
DataManager.OnLoaded      = Signal.new() :: Signal.Signal<Player, PlayerData>
-- (player, data) just before the last save of the player's session: they leave, the server
-- closes, or another server takes the session. Data.Get and Data.Set still work: put in what
-- only you know yet (the score of an unfinished round). A handler must not yield: what it
-- sets later is not saved.
DataManager.OnReleasing   = Signal.new() :: Signal.Signal<Player, PlayerData>
-- (player) after the player's profile session ends (leave or shutdown)
DataManager.OnReleased    = Signal.new() :: Signal.Signal<Player>
-- (player, key, value) after DataManager.Set
DataManager.OnDataChanged = Signal.new() :: Signal.Signal<Player, string, any>

-- ── Internal state ──
-- profileStore is resolved lazily (see the ProfileStore note above) on the first
-- player load. ProfileStore.New is a module constructor called with a dot.
-- Games already save player data with ProfileStore: keep the store name and key
-- prefix (Config.Data) unchanged so their saves keep loading.
local profileStore: any = nil
local function getProfileStoreModule(): any
	local serverPackages = script.Parent.Parent:FindFirstChild("ServerPackages")
	if not (serverPackages and serverPackages:FindFirstChild("ProfileStore")) then
		error("__GaxPkgs_Server.ServerPackages.ProfileStore is missing (run `wally install`)", 0)
	end
	return require(script.Parent.Parent.ServerPackages.ProfileStore)
end
local function getProfileStore(): any
	if profileStore then
		return profileStore
	end
	profileStore = getProfileStoreModule().New(PROFILE_STORE_NAME, DataManager.DEFAULT_PROFILE)
	return profileStore
end
local loadedProfiles: { [number]: any } = {}
-- Profiles whose OnReleasing handlers run right now: out of loadedProfiles already (or about to
-- be), but still open for Get and Set.
local releasingProfiles: { [number]: any } = {}
-- SaveAndWait's next retry per profile, shared by every call that waits on it. ProfileStore
-- runs the saves of one key one at a time: a retry per call would pile up in a slow outage,
-- and the save that frees the session on leave waits behind that pile.
local saveRetries: { [any]: { at: number, delay: number } } = setmetatable({}, { __mode = "k" }) :: any
-- Defaults game code added with DataManager.SetDefaults (deep-merged; reconciled on every load).
local gameDefaults: { [string]: any } = {}
-- Profiles that wait for an import: not loaded yet, but their session is open.
local importingProfiles: { [number]: any } = {}
-- Older stores to bring over (DataManager.AddImport), in the order they were added.
local imports: { ImportSpec } = {}
-- Set once the first profile has been reconciled: SetDefaults after that is late (warned).
local anyProfileLoaded: boolean = false
-- Phase 17.3: set true once BindToClose begins so a late PlayerAdded does not load a doomed profile.
local isClosing: boolean = false
-- Phase 17.2: lazily-fetched backup store handle (nil until first successful GetDataStore, or if disabled).
local backupStore: any = nil

-- ── Phase 17.2 — DataStore resilience ──
-- WHY: DataManager itself never wrote to a raw DataStore before; the ONLY raw write is the
-- optional backup below. safeWrite wraps it in pcall + bounded exponential backoff and waits on
-- the request budget, so an absent DataStore (Studio stub) or a throttled live server degrades to
-- a single warn instead of erroring inside BindToClose.
local function waitForWriteBudget(): ()
	-- Best-effort: if the API is missing (stub) or errors, just proceed — the pcall around
	-- the write itself is the real guard.
	local deadline = os.clock() + WRITE_BUDGET_MAX_WAIT
	while os.clock() < deadline do
		local ok, budget = pcall(function()
			return DataStoreService:GetRequestBudgetForRequestType(
				Enum.DataStoreRequestType.SetIncrementAsync
			)
		end)
		if not ok then
			return -- no budget API (stub) → let the write attempt + pcall decide
		end
		if typeof(budget) == "number" and budget > 0 then
			return
		end
		task.wait(WRITE_BUDGET_WAIT_STEP)
	end
end

-- Returns true on a confirmed write, false after exhausting retries (caller just warns).
local function safeWrite(store: any, key: string, value: any): boolean
	if store == nil then
		return false
	end
	for attempt = 1, WRITE_MAX_ATTEMPTS do
		waitForWriteBudget()
		local ok, err = pcall(function()
			store:SetAsync(key, value)
		end)
		if ok then
			return true
		end
		warn(`[DataManager] safeWrite attempt {attempt}/{WRITE_MAX_ATTEMPTS} failed for {key}: {err}`)
		if attempt < WRITE_MAX_ATTEMPTS then
			task.wait(WRITE_BASE_BACKOFF * (2 ^ (attempt - 1)))
		end
	end
	return false
end

-- Lazily resolve the backup store; returns nil (and never errors) when disabled or unavailable.
local function getBackupStore(): any
	if not BACKUP_ENABLED then
		return nil
	end
	if backupStore ~= nil then
		return backupStore
	end
	local ok, store = pcall(function()
		return DataStoreService:GetDataStore(BACKUP_STORE_NAME)
	end)
	if ok then
		backupStore = store
		return store
	end
	warn(`[DataManager] backup store unavailable (no DataStore API?): {store}`)
	return nil
end

-- Best-effort disaster-recovery snapshot. No-op when BACKUP_ENABLED is false (default / Studio).
local function writeBackup(userId: number, data: { [string]: any }): ()
	local store = getBackupStore()
	if store == nil then
		return
	end
	local key = `{PROFILE_KEY_PREFIX}{userId}`
	if not safeWrite(store, key, data) then
		warn(`[DataManager] backup write gave up for {key}`)
	end
end

-- ── Public API ──

-- The profile that Get and Set work on: the loaded one, or the one that is about to have its last save.
local function openProfile(player: Player): any
	return loadedProfiles[player.UserId] or releasingProfiles[player.UserId]
end

-- Returns Profile.Data[key] when key is given, or the whole data table otherwise.
function DataManager.Get(player: Player, key: string?): any
	local profile = openProfile(player)
	if not profile then return nil end
	if key == nil then
		return profile.Data
	end
	return profile.Data[key]
end

-- Writes a key to Profile.Data and fires OnDataChanged. Returns false if profile is not loaded.
function DataManager.Set(player: Player, key: string, value: any): boolean
	local profile = openProfile(player)
	if not profile then return false end
	profile.Data[key] = value
	DataManager.OnDataChanged:Fire(player, key, value)
	return true
end

-- Yields until the player's data is loaded and returns the data table.
-- Returns nil when the player leaves or `timeout` seconds pass first
-- (default 120 seconds: Config.Data.WaitForDefaultTimeout).
function DataManager.WaitFor(player: Player, timeout: number?): any
	local deadline = os.clock() + (timeout or WAIT_FOR_DEFAULT_TIMEOUT)
	while os.clock() < deadline do
		local profile = loadedProfiles[player.UserId]
		if profile then return profile.Data end
		if player.Parent == nil then return nil end
		task.wait(0.1)
	end
	return nil
end

function DataManager.IsLoaded(player: Player): boolean
	return openProfile(player) ~= nil
end

-- Force-save (ProfileStore persists periodically, this just nudges it).
function DataManager.Save(player: Player): ()
	local profile = loadedProfiles[player.UserId]
	if profile and typeof(profile.Save) == "function" then
		profile:Save()
	end
end

-- Saves now and yields until `isSaved(savedData)` is true for the data that really is in
-- the DataStore; returns true then. `savedData` is the last confirmed save (read-only), so
-- check it for the change you made: `return saved.Quests.Intro == true`. A failed save is
-- retried while the player's session is open (after 10 s, 20 s, 40 s ...). Returns
-- false when the data is not loaded, or when the session ended (the player left) and its
-- last save did not land within SAVE_CONFIRM_LAST_WAIT seconds.
function DataManager.SaveAndWait(player: Player, isSaved: (savedData: { [string]: any }) -> boolean): boolean
	-- Keep the profile itself: after a leave its last save still lands here.
	local profile = loadedProfiles[player.UserId]
	if not profile then
		return false
	end
	if isSaved(profile.LastSavedData) then
		return true
	end
	if profile:IsActive() then
		profile:Save()
	end
	local retry = { at = os.clock() + SAVE_CONFIRM_RETRY, delay = SAVE_CONFIRM_RETRY }
	saveRetries[profile] = retry
	local giveUpAt: number? = nil
	while not isSaved(profile.LastSavedData) do
		local now = os.clock()
		if profile:IsActive() then
			retry = saveRetries[profile] or retry
			if now >= retry.at then
				retry.delay = math.min(retry.delay * 2, SAVE_CONFIRM_RETRY_MAX)
				retry.at = now + retry.delay
				profile:Save()
			end
		elseif giveUpAt == nil then
			giveUpAt = now + SAVE_CONFIRM_LAST_WAIT
		elseif now >= giveUpAt then
			return false
		end
		task.wait(0.1)
	end
	return true
end

-- ── Game defaults (SetDefaults) ──

-- Checks that `value` can be saved in a DataStore (numbers, strings, booleans and
-- tables of them: string keys only, or a list 1..n). Returns an error text, or nil when fine.
local function checkSaveable(value: any, path: string, depth: number): string?
	local kind = typeof(value)
	if kind == "number" then
		if value ~= value or value == math.huge or value == -math.huge then
			return `{path} is not a finite number`
		end
		return nil
	elseif kind == "string" or kind == "boolean" then
		return nil
	elseif kind ~= "table" then
		return `{path} is a {kind}: save numbers, strings, booleans or tables of them`
	end
	if depth > 16 then
		return `{path} is nested too deep`
	end
	local count = 0
	local hasStringKey = false
	local hasNumberKey = false
	local listKeysOk = true
	for k, v in pairs(value) do
		count += 1
		if type(k) == "string" then
			hasStringKey = true
		elseif type(k) == "number" then
			hasNumberKey = true
			if k ~= math.floor(k) or k < 1 then
				listKeysOk = false
			end
		else
			return `{path} has a {typeof(k)} key: use string keys`
		end
		local problem = checkSaveable(v, `{path}.{tostring(k)}`, depth + 1)
		if problem then
			return problem
		end
	end
	-- WHY: a DataStore save fails for a table that mixes string and number keys, and
	-- for number keys that are not exactly 1..n (every save of every player fails).
	if hasStringKey and hasNumberKey then
		return `{path} mixes number and string keys: use string keys only, or a list`
	end
	if hasNumberKey then
		if not listKeysOk then
			return `{path} has number keys that are not a list 1, 2, 3...: use string keys`
		end
		for i = 1, count do
			if value[i] == nil then
				return `{path} has number keys that are not a list 1, 2, 3...: use string keys`
			end
		end
	end
	return nil
end

-- True for a list default (a table with number keys 1..n). Lists are one value:
-- they are copied when the field is missing and never merged element by element.
local function isList(value: any): boolean
	return type(value) == "table" and value[1] ~= nil
end

-- Fills fields of `target` that are nil from `template`. Dictionaries merge key by key;
-- lists and other values are copied only when the field is nil (a saved list is kept as is).
local function reconcileDefaults(target: { [any]: any }, template: { [any]: any }): ()
	for k, v in pairs(template) do
		local current = target[k]
		if current == nil then
			target[k] = if type(v) == "table" then Table.DeepCopy(v) else v
		elseif type(current) == "table" and type(v) == "table" and not isList(v) and not isList(current) then
			reconcileDefaults(current, v)
		end
	end
end

-- Deep-merges `source` into `target`: nested dictionaries merge key by key, lists and
-- other values replace.
local function deepMerge(target: { [any]: any }, source: { [any]: any }): ()
	for k, v in pairs(source) do
		if type(v) == "table" and type(target[k]) == "table" and not isList(v) and not isList(target[k]) then
			deepMerge(target[k], v)
		else
			target[k] = if type(v) == "table" then Table.DeepCopy(v) else v
		end
	end
end

-- Returns the path of the first leaf in `value` that is already a built-in field of
-- `builtIn` (a DEFAULT_PROFILE table), or nil. Built-in leaves are filled first, so a
-- game default for them would never apply.
local function findBuiltInLeaf(value: { [any]: any }, builtIn: { [any]: any }, path: string): string?
	for k, v in pairs(value) do
		local b = builtIn[k]
		if b ~= nil then
			local childPath = `{path}.{tostring(k)}`
			if type(b) == "table" and type(v) == "table" and not isList(b) and not isList(v) then
				local found = findBuiltInLeaf(v, b, childPath)
				if found then
					return found
				end
			else
				return childPath
			end
		end
	end
	return nil
end

-- Adds default values for the game's own saved fields. Every player who does not have a
-- field yet gets it when their data loads (new players, and fields added in an update),
-- before Data.WaitFor / Data.OnLoaded return the data. Nested tables are deep-merged:
-- `{ Settings = { Volume = 1 } }` adds `Settings.Volume` and keeps the built-in settings.
-- A list (`{ "Sword", "Bow" }`) is one value: a player gets it only when the field is
-- missing, and a saved list is never merged with it.
-- Values must be saveable: numbers, strings, booleans, and tables of them that use string
-- keys only or are a list 1, 2, 3... (a table that mixes the two is refused).
-- Built-in fields (Coins, Level, Settings.Music, ...) and names starting with "__" are
-- refused (warned).
-- Call it at the top of a Script, before players load. A late call warns and fills the
-- players already loaded too. Calling it again merges into the earlier defaults.
-- Returns false when any field was refused.
function DataManager.SetDefaults(defaults: { [string]: any }): boolean
	if type(defaults) ~= "table" then
		warn(`[DataManager] SetDefaults expects a table of field = default value, got {typeof(defaults)}`)
		return false
	end
	local accepted: { [string]: any } = {}
	local allOk = true
	for key, value in pairs(defaults) do
		local refused: string? = nil
		if type(key) ~= "string" then
			refused = `key {tostring(key)} is a {typeof(key)}: use string keys`
		elseif string.sub(key, 1, 2) == "__" then
			refused = `"{key}": names starting with "__" are reserved`
		else
			local builtIn = (DataManager.DEFAULT_PROFILE :: any)[key]
			if builtIn ~= nil and (type(builtIn) ~= "table" or type(value) ~= "table") then
				refused = `"{key}" is a built-in field: its default cannot change`
			else
				refused = checkSaveable(value, key, 1)
				if not refused and type(builtIn) == "table" then
					local leaf = findBuiltInLeaf(value, builtIn, key)
					if leaf then
						refused = `"{leaf}" is a built-in field: its default cannot change`
					end
				end
			end
		end
		if refused then
			warn(`[DataManager] SetDefaults: {refused} (ignored)`)
			allOk = false
		else
			accepted[key] = value
		end
	end
	deepMerge(gameDefaults, accepted)

	if anyProfileLoaded then
		warn("[DataManager] SetDefaults was called after player data loaded: call it at the top of a Script, before players join. Filling the players already loaded now.")
		for userId, profile in pairs(loadedProfiles) do
			local data = profile.Data
			if type(data) == "table" then
				local missing: { string } = {}
				for key in pairs(accepted) do
					if data[key] == nil then
						table.insert(missing, key)
					end
				end
				reconcileDefaults(data, accepted)
				local player = Players:GetPlayerByUserId(userId)
				if player then
					for _, key in ipairs(missing) do
						DataManager.OnDataChanged:Fire(player, key, data[key])
					end
				end
			end
		end
	end
	return allOk
end

-- ── Imports (AddImport) ──

-- Brings the saves of a DataStore that the game used before Gaxia into the player's data. For
-- each player it runs once, as their data loads and before Data.WaitFor / Data.OnLoaded return it.
-- When the old store does not answer (Read errors), it is asked again until it does: the player's data counts
-- as not loaded meanwhile, so nobody starts from zero by mistake. The old store is never written.
-- Call it at the top of a Script, before players load: players already loaded get it on their
-- next join (warned). Returns false when the spec is not usable (warned).
function DataManager.AddImport(spec: ImportSpec): boolean
	if type(spec) ~= "table" or type(spec.Name) ~= "string" or spec.Name == "" or type(spec.Read) ~= "function" or type(spec.Merge) ~= "function" then
		warn("[DataManager] AddImport needs { Name = string, Read = function, Merge = function } (ignored)")
		return false
	end
	for _, other in imports do
		if other.Name == spec.Name then
			warn(`[DataManager] AddImport: "{spec.Name}" was added already (ignored)`)
			return false
		end
	end
	table.insert(imports, spec)
	if anyProfileLoaded then
		warn(`[DataManager] AddImport("{spec.Name}") was called after player data loaded: call it at the top of a Script, before players join. Players already here get it on their next join.`)
	end
	return true
end

type ImportOutcome = "ok" | "gone" | "failed"

-- True when there is nobody to import for any more.
local function isGone(player: Player, profile: any): boolean
	return not player.Parent or isClosing or not profile:IsActive()
end

-- Runs one import on `profile`. Yields. "gone": the player left or the session ended meanwhile;
-- "failed": Merge errored for a player who never had this import, so the data must not be used.
local function runImport(player: Player, profile: any, spec: ImportSpec): ImportOutcome
	local done = profile.Data[IMPORTS_KEY]
	local hadIt = type(done) == "table" and done[spec.Name] ~= nil
	if hadIt and not spec.EveryJoin then
		return "ok"
	end
	local old: any = nil
	local try = 0
	while true do
		local ok, result = pcall(spec.Read, player)
		if isGone(player, profile) then
			return "gone"
		end
		if ok then
			old = result
			break
		end
		-- Studio without API access: this session is not saved either, so there is nothing to protect.
		if RunService:IsStudio() and getProfileStoreModule().DataStoreState ~= "Access" then
			warn(`[DataManager] import "{spec.Name}" skipped: Studio has no access to the DataStores ({result})`)
			return "ok"
		end
		try += 1
		if hadIt then
			warn(`[DataManager] import "{spec.Name}" could not be read for {player.Name}: {result}. It was imported before, so the player goes on without it.`)
			return "ok"
		end
		local delay = IMPORT_RETRIES[math.min(try, #IMPORT_RETRIES)]
		warn(`[DataManager] import "{spec.Name}" could not be read for {player.Name} (try {try}, next in {delay} s): {result}`)
		task.wait(delay)
		if isGone(player, profile) then
			return "gone"
		end
	end
	-- On a copy: an error half way through leaves the data as it was.
	local copy = Table.DeepCopy(profile.Data)
	if old ~= nil then
		local ok, err: any = pcall(function(): ()
			spec.Merge(copy, old)
		end)
		local problem = if ok then checkSaveable(copy, "data", 1) else err
		if problem then
			warn(`[DataManager] import "{spec.Name}": Merge failed for {player.Name}: {problem}`)
			return if hadIt then "ok" else "failed"
		end
	end
	local names = if type(copy[IMPORTS_KEY]) == "table" then copy[IMPORTS_KEY] else {}
	names[spec.Name] = names[spec.Name] or os.time()
	copy[IMPORTS_KEY] = names
	profile.Data = copy
	return "ok"
end

-- ── Lifecycle ──
local function onPlayerAdded(player: Player)
	if isClosing then
		-- Server is shutting down; do not start a load we cannot guarantee to flush.
		return
	end
	local key = `{PROFILE_KEY_PREFIX}{player.UserId}`
	local loadOk, loaded = pcall(function()
		return getProfileStore():StartSessionAsync(key, {
			-- Stop retrying once the player left or the server is shutting down.
			Cancel = function(): boolean
				return player.Parent == nil or isClosing
			end,
		})
	end)
	local profile = if loadOk then loaded else nil
	if not profile then
		-- No profile (the player left, server shutting down, or an error):
		-- kick so the player never plays on unsaved data. Details go to the server log only.
		warn(`[DataManager] Could not start profile session {key} for {player.Name}: {if loadOk then "no profile returned (cancelled or shutting down)" else loaded}`)
		if player.Parent then
			player:Kick(KICK_LOAD_FAILED)
		end
		return
	end

	profile:AddUserId(player.UserId)
	profile:Reconcile()
	Table.Reconcile(profile.Data, DataManager.DEFAULT_PROFILE :: any)
	-- Game fields from SetDefaults, right after the built-in template (before migration).
	reconcileDefaults(profile.Data, gameDefaults)
	anyProfileLoaded = true

	-- ── Schema migration (Phase 17.4) ──
	-- WHY here: run AFTER Reconcile (so every template field exists) and BEFORE
	-- loadedProfiles is populated (so no consumer can Get() un-migrated data).
	-- Migrate reads/writes profile.Data.__version and walks single-step
	-- migrations up to DataMigration's currentVersion; no-op when already current.
	DataMigration.Migrate(profile.Data)

	-- ── Older stores of the game (AddImport) ──
	-- WHY here: after the migration (Merge sees the newest shape), before loadedProfiles is
	-- populated (nobody can Get() data that still lacks the old save).
	importingProfiles[player.UserId] = profile
	for _, spec in imports do
		local outcome = runImport(player, profile, spec)
		if outcome ~= "ok" then
			if importingProfiles[player.UserId] == profile then
				importingProfiles[player.UserId] = nil
			end
			if profile:IsActive() then
				profile:EndSession()
			end
			if player.Parent then
				player:Kick(if outcome == "failed" or isClosing then KICK_LOAD_FAILED else KICK_SESSION_TAKEN)
			end
			return
		end
	end
	importingProfiles[player.UserId] = nil

	profile.OnLastSave:Connect(function()
		if loadedProfiles[player.UserId] ~= profile and releasingProfiles[player.UserId] ~= profile then
			return -- it never got as far as OnLoaded
		end
		releasingProfiles[player.UserId] = profile
		DataManager.OnReleasing:Fire(player, profile.Data)
		if releasingProfiles[player.UserId] == profile then
			releasingProfiles[player.UserId] = nil
		end
	end)

	profile.OnSessionEnd:Connect(function()
		-- Our own session ends (PlayerRemoving, shutdown flush) clear the map entry
		-- BEFORE calling EndSession, so only an end we did not start — another server
		-- taking the session — still finds this profile in the map. Kick only in that
		-- case; a normal leave must not kick the departing player.
		if loadedProfiles[player.UserId] ~= profile then
			return
		end
		loadedProfiles[player.UserId] = nil
		if player.Parent then
			warn(`[DataManager] Profile session of {player.Name} was ended by another server; kicked`)
			player:Kick(KICK_SESSION_TAKEN)
		end
	end)

	if player.Parent == nil then
		-- Player left before we finished loading.
		profile:EndSession()
		return
	end

	profile.Data.LastLogin = os.time()
	loadedProfiles[player.UserId] = profile
	DataManager.OnLoaded:Fire(player, profile.Data)
end

local function onPlayerRemoving(player: Player)
	-- Still waiting for an old store: free the session now, or a rejoin finds it taken.
	local importing = importingProfiles[player.UserId]
	if importing then
		importingProfiles[player.UserId] = nil
		importing:EndSession()
	end
	local profile = loadedProfiles[player.UserId]
	if profile then
		-- Claim before ending the session so the OnSessionEnd handler treats this as ours.
		loadedProfiles[player.UserId] = nil
		releasingProfiles[player.UserId] = profile -- OnLastSave fires OnReleasing with it
		profile:EndSession()
		releasingProfiles[player.UserId] = nil
		-- Fire INSIDE the guard so the claim (nil-ing the map) also gates the signal:
		-- prevents a double OnReleased when BindToClose races PlayerRemoving on shutdown.
		DataManager.OnReleased:Fire(player)
	end
end

-- ── Phase 17.3 — shutdown flush (defense-in-depth) ──
-- WHY: ProfileStore registers its OWN game:BindToClose that saves and ends every active
-- session, so the core save guarantee already exists in production. This block is
-- belt-and-suspenders: it (1) makes the Studio in-memory stub flush deterministically, (2) fires
-- our DataManager.OnReleased Signal for every player (loleris does not), and (3) flushes profiles
-- CONCURRENTLY inside the deadline. Double-ending is prevented by nil-ing loadedProfiles[uid]
-- BEFORE ending, so any concurrent onPlayerRemoving / OnSessionEnd becomes a no-op.
local function flushProfileOnClose(userId: number, profile: any): ()
	-- Claim the profile: clearing the map first makes a racing session end a no-op.
	loadedProfiles[userId] = nil
	releasingProfiles[userId] = profile -- OnLastSave fires OnReleasing with it

	-- Optional disaster-recovery snapshot BEFORE ending the session (data is still in hand).
	if typeof(profile.Data) == "table" then
		writeBackup(userId, profile.Data)
	end

	-- Force a final persist, then hand the session back. Both are pcall-guarded: a stub that
	-- lacks Save must not abort the shutdown loop for the other players. (In production this
	-- doubles with ProfileStore's own final save — acceptable for a shutdown-only path; it makes
	-- the Studio stub flush deterministically.) A session that ProfileStore's own BindToClose
	-- already ended is skipped: saving an inactive profile only warns.
	local active = true
	if typeof(profile.IsActive) == "function" then
		local okActive, isActive = pcall(function()
			return profile:IsActive()
		end)
		active = okActive and isActive == true
	end
	if active and typeof(profile.Save) == "function" then
		pcall(function()
			profile:Save()
		end)
	end
	if active and typeof(profile.EndSession) == "function" then
		pcall(function()
			profile:EndSession()
		end)
	end
	releasingProfiles[userId] = nil

	local player = Players:GetPlayerByUserId(userId)
	if player then
		DataManager.OnReleased:Fire(player)
	end
end

local function onClose(): ()
	isClosing = true

	-- Snapshot the keys first: flushProfileOnClose mutates loadedProfiles as it runs.
	local pending: { number } = {}
	for userId in pairs(loadedProfiles) do
		table.insert(pending, userId)
	end
	if #pending == 0 then
		return
	end

	-- Flush every profile concurrently so N async session ends overlap inside the deadline.
	local remaining = #pending
	for _, userId in ipairs(pending) do
		local profile = loadedProfiles[userId]
		if profile then
			task.spawn(function()
				local ok, err = pcall(flushProfileOnClose, userId, profile)
				if not ok then
					warn(`[DataManager] flush on close failed for {userId}: {err}`)
				end
				remaining -= 1
			end)
		else
			remaining -= 1
		end
	end

	-- Block shutdown until all flushes finish OR the self-imposed deadline elapses
	-- (Roblox hard-kills the server at ~30s; we stop at SHUTDOWN_FLUSH_DEADLINE to leave margin).
	local deadline = os.clock() + SHUTDOWN_FLUSH_DEADLINE
	while remaining > 0 and os.clock() < deadline do
		task.wait(0.05)
	end
	if remaining > 0 then
		warn(`[DataManager] BindToClose deadline hit with {remaining} profile(s) unflushed`)
	end
end

-- Test-only seed: install a synthetic profile so MockPlayer calls don't throw
-- "profile not loaded". Real Player profiles still go through ProfileStore.
-- Use ONLY from run_script_in_play_mode tests / repl — never from production code.
function DataManager._SeedForTest(player: any, data: { [string]: any }?): ()
	if loadedProfiles[player.UserId] then
		return -- don't clobber a real profile
	end
	-- Synthesise the minimum profile shape: `.Data` table + a no-op `.Save`.
	-- Reconcile against DEFAULT_PROFILE so existing accessors that read fields
	-- like Coins/XP don't see nil where they expect numbers.
	local seeded = data or {}
	local synthetic = {
		Data = seeded,
		LastSavedData = seeded, -- SaveAndWait: every change counts as saved
		Save = function(_self) end,
		IsActive = function(_self): boolean
			return true
		end,
	}
	Table.Reconcile(synthetic.Data, DataManager.DEFAULT_PROFILE :: any)
	reconcileDefaults(synthetic.Data, gameDefaults)
	loadedProfiles[player.UserId] = synthetic
end

Lifecycle.Define(DataManager, {
	Name = "Data",
	Needs = {},
	Init = function()
		-- Config first: a broken Config.Data fails Init before any hook is connected.
		readConfig()
		-- Hook current + future players (a player may already exist if the service
		-- starts after PlayerAdded fired). Loads yield, so each runs on its own thread.
		for _, player in ipairs(Players:GetPlayers()) do
			task.spawn(onPlayerAdded, player)
		end
		Players.PlayerAdded:Connect(onPlayerAdded)
		Players.PlayerRemoving:Connect(onPlayerRemoving)
		game:BindToClose(onClose)
	end,
})

return DataManager
