--!strict
-- ============================================================
-- init (ModuleScript)
-- Location : ServerStorage/__GaxPkgs_Server
-- Purpose  : Server entry point. Loads services lazily by key
--            (GaxiaServer.Economy → Lib/EconomyService) and starts them through
--            ServiceLifecycle: the services listed in Config/Features (or the
--            game-owned ServerStorage.GaxiaFeatures) start at Boot; any other
--            service starts the first time it is touched. Re-exports
--            ReplicatedStorage.__GaxPkgs as .Shared.
--
--            Boot runs once, on whichever comes first: the bootstrap Script
--            calling GaxiaServer.Boot(), or any game code touching a service key.
--            ReplicatedStorage.Events (+ Events/Net) exist as soon as this module
--            is required, so game Scripts never depend on Script run order.
-- ============================================================

-- ── Services ─────────────────────────────────────────────────

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService        = game:GetService("RunService")
local ServerStorage     = game:GetService("ServerStorage")

local Types = require(script.Types)

-- ── Type definitions (for IDE auto-complete) ─────────────────
--
-- Same pattern as the shared init: `typeof(require(...))` is type-only,
-- runtime cost is zero, but Studio Script Editor & Luau LSP can now offer
-- full IntelliSense for every server service + AntiCheat detector.
--
-- Consumer usage:
--     local GaxiaServer = require(ServerStorage.__GaxPkgs_Server)
--     GaxiaServer.Data.Get(player, "Coins")  -- ← autocompletes
--     GaxiaServer.Economy.Add(p, "Coins", 100) -- ← autocompletes
--     GaxiaServer.AntiCheat.Flag(p, "Speed", "soft", "server") -- ← autocompletes
--     GaxiaServer.Shared.Signal.new()        -- ← autocompletes (re-export)

export type GaxiaServerPackage = {
	VERSION: string,
	-- ── Shared re-export (full Gaxia shape) ──
	-- Drill into .init explicitly — Roblox runtime require does NOT auto-
	-- resolve `Folder/init` (that is a Rojo build-time convention only).
	Shared: typeof(require(ReplicatedStorage:WaitForChild("__GaxPkgs"))),

	-- ── Lib services (accessed via semantic keys) ──
	Data: typeof(require(script.Lib.DataManager)),
	Player: typeof(require(script.Lib.PlayerService)),
	Item: typeof(require(script.Lib.ItemService)),
	Economy: typeof(require(script.Lib.EconomyService)),
	Tool: typeof(require(script.Lib.ToolService)),
	Zone: typeof(require(script.Lib.ZoneService)),
	Cooldown: typeof(require(script.Lib.CooldownService)),
	ItemDef: typeof(require(script.Lib.ItemDefinitionService)),
	Interaction: typeof(require(script.Lib.InteractionService)),
	Settings: typeof(require(script.Lib.SettingsService)),
	Lifecycle: typeof(require(script.Lib.ServiceLifecycle)),
	Monetization: typeof(require(script.Lib.MonetizationService)),
	Shop: typeof(require(script.Lib.ShopService)),
	Analytics: typeof(require(script.Lib.AnalyticsService)),
	Webhook: typeof(require(script.Lib.WebhookService)),
	Journal: typeof(require(script.Lib.AntiCheatJournal)),
	Ban: typeof(require(script.Lib.BanService)),
	Enforcement: typeof(require(script.Lib.AntiCheatEnforcement)),
	AntiCheatAdmin: typeof(require(script.Lib.AntiCheatAdmin)),

	-- ── Phase 23 genre pack ──
	Codex: typeof(require(script.Lib.CodexService)),
	Refine: typeof(require(script.Lib.RefineService)),
	Vault: typeof(require(script.Lib.VaultService)),
	Placement: typeof(require(script.Lib.PlacementService)),
	Idle: typeof(require(script.Lib.IdleService)),
	Loot: typeof(require(script.Lib.LootService)),
	AI: typeof(require(script.Lib.AIService)),
	Protection: typeof(require(script.Lib.ProtectionService)),
	Raid: typeof(require(script.Lib.RaidService)),

	-- ── Phase 24 retention ──
	DailyReward: typeof(require(script.Lib.DailyRewardService)),
	Mail: typeof(require(script.Lib.MailService)),
	Inventory: typeof(require(script.Lib.InventoryService)),
	Event: typeof(require(script.Lib.EventService)),
	Visit: typeof(require(script.Lib.VisitService)),
	Teleport: typeof(require(script.Lib.TeleportService)),
	Memory: typeof(require(script.Lib.MemoryStore)),
	Trade: typeof(require(script.Lib.TradeService)),
	Party: typeof(require(script.Lib.PartyService)),

	-- ── Phase 25 juice ──
	VFX: typeof(require(script.Lib.VFXService)),
	SFX: typeof(require(script.Lib.SFXService)),
	Anim: typeof(require(script.Lib.AnimationService)),
	Motion3D: typeof(require(script.Lib.Motion3DService)),
	Ragdoll: typeof(require(script.Lib.RagdollService)),

	-- ── Phase 26 · Social ──
	Friend: typeof(require(script.Lib.FriendService)),
	Guild: typeof(require(script.Lib.GuildService)),
	GuildLock: typeof(require(script.Lib.GuildLock)),
	InviteQueue: typeof(require(script.Lib.InviteQueue)),

	-- ── Pet system (stat-boost pets) ──
	Pet: typeof(require(script.Lib.PetService)),

	-- ── Phase 11–14 services ──
	Admin: typeof(require(script.Lib.AdminCommands)),
	Chat: typeof(require(script.Lib.ChatCommandSystem)),
	Quest: typeof(require(script.Lib.QuestSystem)),
	Achievement: typeof(require(script.Lib.AchievementSystem)),
	Level: typeof(require(script.Lib.LevelSystem)),
	Migration: typeof(require(script.Lib.DataMigration)),
	Leaderboard: typeof(require(script.Lib.LeaderboardService)),
	Messages: typeof(require(script.Lib.CrossServerMessaging)),

	Round : typeof(require(script.Lib.RoundService)),

	Hitbox : typeof(require(script.Lib.HitboxService)),

	SoftShutdown : typeof(require(script.Lib.SoftShutdownService)),

	Participants : typeof(require(script.Lib.ParticipantsService)),

	Tips : typeof(require(script.Lib.TipsService)),

	Breakable : typeof(require(script.Lib.BreakableService)),

	WreckingCrane : typeof(require(script.Lib.WreckingCraneService)),

	-- ── AntiCheat orchestrator (the init ModuleScript, not the folder) ──
	AntiCheat: typeof(require(script.AntiCheat)),

	-- ── Config (server-side single config surface) ──
	Config : typeof(require(script.Config)),
	EConfig : typeof(require(script.Lib.EffectiveConfig)),

	-- ── Boot / status ──
	-- Start the boot services (idempotent; also runs on first service access):
	-- ServerStorage.GaxiaFeatures if present, else the picked services plus every
	-- installed package with Boot = true (Packages.lua), else Config/Features.
	Boot : () -> (),
	-- True once the service has started (a boot service after Boot, or any
	-- service after first use). Never loads anything.
	IsEnabled : (name: Types.ServiceName | string) -> boolean,
	-- True when the package is installed in this place: any package name from
	-- Packages.lua ("Economy", "UI.Toast", "Util", "Promise", …). Never loads a service.
	IsInstalled : (name: Types.ServiceName | string) -> boolean,
}

-- ── Guards ───────────────────────────────────────────────────

-- Studio's headless RunScript task reports both client and server capability;
-- permit that dual-context harness while continuing to reject an actual
-- client-only LocalScript require.
if RunService:IsClient() and not RunService:IsServer() then
	error("[__GaxPkgs_Server] Cannot require server package from the client.")
end

-- Edit mode (plugins, command bar): expose the package but never boot services or
-- create instances in the place.
local IS_RUNNING : boolean = RunService:IsRunning()

-- ── Constants ────────────────────────────────────────────────

local TAG_NAME : string = "__GaxPkgs"
-- Attribute on ReplicatedStorage.__GaxPkgs listing started services (comma
-- separated) so the client bootstrap only pre-warms modules whose server side runs.
local FEATURES_ATTRIBUTE : string = "GaxiaServerFeatures"
-- Attribute the installer (Companion picker or tools/packages.mjs) sets on both
-- package roots: the packages that were picked, comma separated. Absent = a full
-- install from before packages could be picked (Config/Features decides).
local PACKAGES_ATTRIBUTE : string = "GaxiaPackages"

-- Maps short server-side keys to their full ModuleScript names under Lib/
local LIB_KEY_MAP : { [string]: string } = {
	Data        = "DataManager",
	Player      = "PlayerService",
	Item        = "ItemService",
	Economy     = "EconomyService",
	Tool        = "ToolService",
	Zone        = "ZoneService",
	Cooldown    = "CooldownService",
	ItemDef     = "ItemDefinitionService",
	Interaction = "InteractionService",
	Settings = "SettingsService",
	Lifecycle = "ServiceLifecycle",
	Monetization = "MonetizationService",
	Shop = "ShopService",
	Analytics = "AnalyticsService",
	Webhook = "WebhookService",
	Journal = "AntiCheatJournal",
	Ban = "BanService",
	Enforcement = "AntiCheatEnforcement",
	AntiCheatAdmin = "AntiCheatAdmin",
	Codex = "CodexService",
	Refine = "RefineService",
	Vault = "VaultService",
	Placement = "PlacementService",
	Idle = "IdleService",
	Loot = "LootService",
	AI = "AIService",
	Protection = "ProtectionService",
	Raid = "RaidService",
	DailyReward = "DailyRewardService",
	Mail = "MailService",
	Inventory = "InventoryService",
	Event = "EventService",
	Visit = "VisitService",
	Teleport = "TeleportService",
	Memory = "MemoryStore",
	Trade = "TradeService",
	Party = "PartyService",
	VFX = "VFXService",
	SFX = "SFXService",
	Anim = "AnimationService",
	Motion3D = "Motion3DService",
	Ragdoll = "RagdollService",
	EConfig = "EffectiveConfig",
	Admin = "AdminCommands",
	Chat = "ChatCommandSystem",
	Quest = "QuestSystem",
	Achievement = "AchievementSystem",
	Level = "LevelSystem",
	Migration = "DataMigration",
	Leaderboard = "LeaderboardService",
	Messages = "CrossServerMessaging",
	Friend = "FriendService",
	Guild = "GuildService",
	GuildLock = "GuildLock",
	InviteQueue = "InviteQueue",
	Pet = "PetService",
	Round       = "RoundService",
	Hitbox      = "HitboxService",
	SoftShutdown = "SoftShutdownService",
	Participants = "ParticipantsService",
	Tips        = "TipsService",
	Breakable   = "BreakableService",
	WreckingCrane = "WreckingCraneService",
}

-- Keys resolved from the package root instead of Lib/.
local ROOT_KEY_MAP : { [string]: string } = {
	AntiCheat = "AntiCheat",
}

-- Framework utilities: loader keys, but not services (never listed as started).
local UTILITY_KEYS : { [string]: boolean } = {
	Lifecycle = true,
	EConfig   = true,
}

-- ── Internal State ───────────────────────────────────────────

local moduleCache : { [string]: any } = {}
local failedKeys  : { [string]: boolean } = {}
local bootStarted = false

-- ── Private Helpers ──────────────────────────────────────────

local function safeRequire(mod: ModuleScript, label: string): any?
	local ok, result = pcall(require, mod)
	if not ok then
		warn(`[__GaxPkgs_Server] Failed to require '{label}': {tostring(result)}`)
		return nil
	end
	return result
end

local function resolveChild(folder: Instance, name: string): ModuleScript?
	-- FindFirstChild, never WaitForChild: this runs inside the __index metamethod,
	-- where Luau forbids yielding. Package children exist once the loader returns.
	local child : Instance? = folder:FindFirstChild(name)
	if child == nil or not child:IsA("ModuleScript") then
		return nil
	end
	return child :: ModuleScript
end

-- ── Auto-tagger ──────────────────────────────────────────────

local function autoTagDescendants(): ()
	-- Under Rojo this `init` IS the __GaxPkgs_Server ModuleScript and the
	-- package's modules are its descendants. (It used to tag script.Parent, which is
	-- the whole ServerStorage — every game asset got the tag.) Tag the package + all
	-- its descendants so consumers can query "everything that belongs to
	-- __GaxPkgs_Server" via CollectionService.
	local packageRoot = script :: Instance
	if not CollectionService:HasTag(packageRoot, TAG_NAME) then
		CollectionService:AddTag(packageRoot, TAG_NAME)
	end
	for _, d in ipairs(packageRoot:GetDescendants()) do
		if not CollectionService:HasTag(d, TAG_NAME) then
			CollectionService:AddTag(d, TAG_NAME)
		end
	end
end

-- ── Module Assembly ──────────────────────────────────────────

local function buildGaxiaServer(): { [string]: any }
	local packageRoot : ModuleScript = script :: ModuleScript
	local libFolder   : Folder = packageRoot:WaitForChild("Lib") :: Folder

	autoTagDescendants()

	-- Re-export ReplicatedStorage.__GaxPkgs as .Shared. It is the __GaxPkgs
	-- ModuleScript itself (Rojo init.lua), with Shared/ and Client/ as its children.
	local sharedRoot : Instance? = ReplicatedStorage:WaitForChild("__GaxPkgs", 10)
	local sharedPackage : { [string]: any } = {}
	if sharedRoot and sharedRoot:IsA("ModuleScript") then
		local loaded = safeRequire(sharedRoot, "__GaxPkgs")
		if loaded then
			sharedPackage = loaded
		end
	else
		warn("[__GaxPkgs_Server] Could not find the ReplicatedStorage.__GaxPkgs ModuleScript")
	end

	-- Config (server-side single config surface). Pure-table body → no yield.
	local configModule: any = {}
	local configInst = packageRoot:FindFirstChild("Config")
	if configInst and configInst:IsA("ModuleScript") then
		local loaded = safeRequire(configInst, "Config")
		if loaded then
			configModule = loaded
		end
	end

	-- Lifecycle is pure (no side effects); needed by Boot and the __index path.
	local lifecycleMod = resolveChild(libFolder, "ServiceLifecycle")
	local Lifecycle : any = if lifecycleMod then safeRequire(lifecycleMod, "Lifecycle") else nil

	-- NetService's server body creates ReplicatedStorage.Events and Events/Net. Do it
	-- now, while the loader is being required, so game Scripts that index
	-- ReplicatedStorage.Events right after requiring the loader work whatever order
	-- Roblox runs Scripts in (the AntiCheat orchestrator used to do this implicitly).
	if IS_RUNNING then
		local _net = sharedPackage.Net
	end

	local GaxiaServer : { [string]: any } = {
		Shared = sharedPackage,
		Config = configModule,
	}

	-- Resolve a key to its module WITHOUT starting it. Caches successes and failures.
	local function loadKey(key: string): any?
		local cached = moduleCache[key]
		if cached ~= nil then
			return cached
		end
		if failedKeys[key] then
			return nil
		end
		local mod: ModuleScript? = nil
		local rootName = ROOT_KEY_MAP[key]
		if rootName then
			mod = resolveChild(packageRoot, rootName)
		else
			local libName = LIB_KEY_MAP[key]
			mod = resolveChild(libFolder, libName or key)
		end
		if mod == nil then
			return nil
		end
		local result = safeRequire(mod, key)
		if result == nil then
			failedKeys[key] = true
			return nil
		end
		moduleCache[key] = result
		return result
	end

	-- A service counts as started when its spec reached "initialized", however it
	-- was started: listed in Features, pulled in as another service's Need, or
	-- first used through a direct require (those never pass through moduleCache).
	-- A module with no lifecycle spec (legacy: its body did the setup when it was
	-- loaded) counts as started once the loader has loaded it.
	local function isStarted(key: string): boolean
		if Lifecycle ~= nil then
			local byName = Lifecycle.GetStateByName(key)
			if byName ~= nil then
				return byName == "initialized"
			end
		end
		local mod = moduleCache[key]
		if mod == nil then
			return false
		end
		if Lifecycle == nil then
			return true
		end
		local state = Lifecycle.GetState(mod)
		return state == nil or state == "initialized"
	end

	local function publishFeatures(): ()
		if not IS_RUNNING or sharedRoot == nil then
			return
		end
		local names: { string } = {}
		for _, map in ipairs({ LIB_KEY_MAP, ROOT_KEY_MAP }) do
			for key in pairs(map) do
				if not UTILITY_KEYS[key] and isStarted(key) then
					table.insert(names, key)
				end
			end
		end
		table.sort(names)
		sharedRoot:SetAttribute(FEATURES_ATTRIBUTE, table.concat(names, ","))
	end

	-- Is the service behind a loader key installed (its module is present)?
	local function isInstalled(key: string): boolean
		local rootName = ROOT_KEY_MAP[key]
		if rootName then
			return resolveChild(packageRoot, rootName) ~= nil
		end
		local libName = LIB_KEY_MAP[key]
		return libName ~= nil and resolveChild(libFolder, libName) ~= nil
	end

	-- The package catalogue (Packages.lua), loaded once on first need.
	local manifestCache: Types.PackageManifest? = nil
	local function loadManifest(): Types.PackageManifest?
		if manifestCache == nil then
			local inst = packageRoot:FindFirstChild("Packages")
			local loaded = if inst and inst:IsA("ModuleScript") then safeRequire(inst, "Packages") else nil
			if type(loaded) == "table" then
				manifestCache = loaded :: Types.PackageManifest
			end
		end
		return manifestCache
	end

	-- A module path ("Lib/DataManager", "Shared/Util") is present: a module, or a
	-- folder that still holds modules (an install keeps empty folders).
	local function hasPath(root: Instance?, path: string): boolean
		local node: Instance? = root
		for _, part in ipairs(string.split(path, "/")) do
			node = if node then node:FindFirstChild(part) else nil
		end
		return node ~= nil and (node:IsA("ModuleScript") or node:FindFirstChildWhichIsA("ModuleScript", true) ~= nil)
	end

	-- Any package name from Packages.lua (server, shared or client package), or a
	-- service loader key: are all of its modules in this place?
	local function isPackageInstalled(name: string): boolean
		if LIB_KEY_MAP[name] or ROOT_KEY_MAP[name] then
			return isInstalled(name)
		end
		local manifest = loadManifest()
		if manifest == nil then
			return false
		end
		for _, spec in ipairs(manifest.Packages) do
			if spec.Name == name then
				for _, p in ipairs(spec.Server or {}) do
					if not hasPath(packageRoot, p) then
						return false
					end
				end
				for _, p in ipairs(spec.Replicated or {}) do
					if not hasPath(sharedRoot, p) then
						return false
					end
				end
				return true
			end
		end
		return false
	end

	-- When packages were picked, the services that start at boot: every picked
	-- service, plus every installed package with Boot = true (it has work to do
	-- before its first call, so it boots even when it was installed only because a
	-- picked package Requires it). nil when nothing was picked (a full install).
	-- Config/Features order first (the order boot used before packages could be
	-- picked), then Packages.lua order.
	local function pickedBootServices(): { string }?
		local picked = packageRoot:GetAttribute(PACKAGES_ATTRIBUTE)
		if type(picked) ~= "string" then
			return nil
		end
		local manifest = loadManifest()
		if manifest == nil then
			warn("[__GaxPkgs_Server] packages were picked but the Packages catalogue is missing — reinstall Gaxia; booting Config/Features")
			return nil
		end
		local wanted: { [string]: boolean } = {}
		for name in string.gmatch(picked, "[^,]+") do
			wanted[(string.gsub(name, "^%s*(.-)%s*$", "%1"))] = true
		end
		local boot: { [string]: boolean } = {}
		for _, spec in ipairs((manifest :: Types.PackageManifest).Packages) do
			local name = spec.Name
			local isService = (LIB_KEY_MAP[name] ~= nil or ROOT_KEY_MAP[name] ~= nil) and not UTILITY_KEYS[name]
			if isService and isInstalled(name) and (wanted[name] or spec.Boot) then
				boot[name] = true
			end
		end
		local ordered: { string } = {}
		local defaults = configModule.Features
		if type(defaults) == "table" and type(defaults.Services) == "table" then
			for _, name in ipairs(defaults.Services :: { string }) do
				if boot[name] then
					table.insert(ordered, name)
					boot[name] = nil
				end
			end
		end
		for _, spec in ipairs((manifest :: Types.PackageManifest).Packages) do
			if boot[spec.Name] then
				table.insert(ordered, spec.Name)
			end
		end
		return ordered
	end

	-- Which services start at boot: the game-owned override, else the picked
	-- packages, else Config/Features. The second result is true when the list was
	-- written by hand (a listed service that is not installed is then warned).
	local function readFeatures(): ({ string }, boolean)
		-- Game-owned override survives Companion reinstalls (outside this package).
		local overrideInst = ServerStorage:FindFirstChild("GaxiaFeatures")
		if overrideInst and overrideInst:IsA("ModuleScript") then
			local override = safeRequire(overrideInst, "ServerStorage.GaxiaFeatures")
			if type(override) == "table" and type(override.Services) == "table" then
				return override.Services, true
			elseif override ~= nil then
				warn("[__GaxPkgs_Server] ServerStorage.GaxiaFeatures must return { Services = { ... } } — ignored")
			end
		end
		local picked = pickedBootServices()
		if picked then
			return picked, false
		end
		local defaults = configModule.Features
		if type(defaults) == "table" and type(defaults.Services) == "table" then
			-- Warn about a listed service that is missing only when nothing was picked
			-- (a full install should have every one).
			return defaults.Services, packageRoot:GetAttribute(PACKAGES_ATTRIBUTE) == nil
		end
		return {}, false
	end

	function GaxiaServer.Boot(): ()
		if bootStarted or not IS_RUNNING then
			return
		end
		bootStarted = true
		local modules: { any } = {}
		local services, handWritten = readFeatures()
		for _, name in ipairs(services) do
			if LIB_KEY_MAP[name] == nil and ROOT_KEY_MAP[name] == nil then
				warn(`[__GaxPkgs_Server] Features: unknown service "{name}" — ignored`)
				continue
			end
			if not isInstalled(name) then
				if handWritten then
					warn(`[__GaxPkgs_Server] Features: "{name}" is not installed — install its package (Gaxia Companion → Install) or remove it from the list`)
				end
				continue
			end
			-- A module whose body errors is warned and skipped; Boot carries on.
			local mod = loadKey(name)
			if mod ~= nil then
				table.insert(modules, mod)
			end
		end
		if Lifecycle then
			Lifecycle.Boot(modules)
			Lifecycle.OnAnyInitialized(function()
				publishFeatures()
			end)
		end
		publishFeatures()
		-- Role-gated behaviour depends on AdminCommands installing its resolvers. Only
		-- when Admin is installed but not running (installing Chat or Ban without
		-- Admin is a valid choice: they then use the default role checks).
		for _, dependent in ipairs({ "Chat", "Ban" }) do
			if isStarted(dependent) and isInstalled("Admin") and not isStarted("Admin") then
				warn(`[__GaxPkgs_Server] {dependent} is running without Admin: role checks fall back to defaults (role-gated chat commands are denied; only the place creator is exempt from auto-bans)`)
			end
		end
	end

	function GaxiaServer.IsEnabled(name: string): boolean
		return isStarted(name)
	end

	function GaxiaServer.IsInstalled(name: string): boolean
		return isPackageInstalled(name)
	end

	-- Lifecycle.Find (soft dependencies between services) loads through the loader.
	if Lifecycle then
		Lifecycle.SetResolver(function(name: string): {}?
			if UTILITY_KEYS[name] or not isInstalled(name) then
				return nil
			end
			return loadKey(name)
		end)
	end

	-- ── Root __index: lazy load + start on first access ──────
	setmetatable(GaxiaServer, {
		__index = function(t: { [string]: any }, key: string): any?
			if not bootStarted and IS_RUNNING and (LIB_KEY_MAP[key] or ROOT_KEY_MAP[key]) then
				-- First service access boots the framework, so game code never sees a
				-- half-started framework whatever order Roblox runs Scripts in.
				GaxiaServer.Boot()
			end
			local result = loadKey(key)
			if result == nil then
				return nil
			end
			if Lifecycle and IS_RUNNING then
				Lifecycle.EnsureAuto(result)
				if Lifecycle.GetState(result) == "failed" then
					if not failedKeys[key] then
						failedKeys[key] = true
						warn(`[__GaxPkgs_Server] '{key}' failed to start — returning nil`)
					end
					moduleCache[key] = nil
					return nil
				end
				publishFeatures()
			end
			rawset(t, key, result)
			return result
		end,
	})

	-- Runtime version stamp (direct field — bypasses the lazy __index proxy).
	GaxiaServer.VERSION = "1.0.0"

	print(`[__GaxPkgs_Server] loaded v{GaxiaServer.VERSION}`)
	return GaxiaServer
end

-- ── Module Return ────────────────────────────────────────────

-- Cast to the exported shape so IDE auto-complete works. Runtime behaviour
-- (lazy proxy lookup, Shared re-export) is unchanged.
return buildGaxiaServer() :: GaxiaServerPackage
