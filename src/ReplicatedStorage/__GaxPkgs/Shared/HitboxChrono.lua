--!strict
-- ─────────────────────────────────────────────────────────────
-- Module:   HitboxChrono
-- Location: ReplicatedStorage/__GaxPkgs/Shared/HitboxChrono
-- Purpose:  What the server and client halves of Gaxia.Hitbox share: the one way
--           Chrono is started, and which part of a thing carries its box.
--           Internal: games use GaxiaServer.Hitbox and Gaxia.Hitbox.
-- ─────────────────────────────────────────────────────────────
local Chrono = require(script.Parent.Chrono)

local HitboxChrono = {}

-- Chrono entity type of tracked things that belong to the server.
HitboxChrono.TYPE = "GaxiaHitbox"
-- Tag on everything that can be hit, player characters included. Clients read the
-- box from the attributes: HitboxId (number), HitboxSize (Vector3), HitboxOffset (CFrame).
HitboxChrono.TAG = "GaxiaHitbox"
-- Folder in ReplicatedStorage with one Configuration per attack.
HitboxChrono.ATTACKS = "GaxiaHitboxAttacks"

local started = false

-- Chrono moves a model far away when it stops tracking it. True means: leave it alone.
local function keepModel(): boolean
	return true
end

-- Starts Chrono on this side, once.
function HitboxChrono.Start(): ()
	if started then
		return
	end
	started = true
	local Config = Chrono.Config
	Config.SetConfig("CHECK_NEW_VERSION", false) -- it calls the GitHub API from the game server
	Config.SetConfig("PRINT_STARTED", false)
	Config.SetConfig("PLAYER_REPLICATION", "CUSTOM") -- HitboxService registers a player once their client is ready
	Config.SetConfig("REPLICATE_DEATHS", "NONE") -- it sets Health 0, 10, 0, which CombatGuard would flag
	Config.SetConfig("MAX_SNAPSHOT_COUNT", 60) -- 3 s of history at 20 updates a second
	local player = table.clone(Config._EntityConfigs.PLAYER)
	player.DELOAD_FUNCTION = keepModel
	Config.RegisterEntityType("PLAYER", player :: any)
	Config.RegisterEntityType(HitboxChrono.TYPE, {
		TICK_RATE = 1 / 20,
		BUFFER = 0.1,
		STORE_SNAPSHOTS = true,
		FULL_ROTATION = true,
		MODEL_REPLICATION_MODE = "NATIVE",
		DELOAD_FUNCTION = keepModel,
	} :: any)
	Chrono.Start()
end

-- The part a thing's box is measured from: the part itself, a character's
-- HumanoidRootPart, or a model's PrimaryPart.
function HitboxChrono.RootOf(thing: Instance): BasePart?
	if thing:IsA("BasePart") then
		return thing
	end
	local root = if thing:FindFirstChildOfClass("Humanoid") then thing:FindFirstChild("HumanoidRootPart") else nil
	if root and root:IsA("BasePart") then
		return root
	end
	return if thing:IsA("Model") then thing.PrimaryPart else nil
end

return HitboxChrono
