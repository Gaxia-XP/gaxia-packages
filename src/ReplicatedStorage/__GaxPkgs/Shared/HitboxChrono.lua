--!strict
-- ─────────────────────────────────────────────────────────────
-- Module:   HitboxChrono
-- Location: ReplicatedStorage/__GaxPkgs/Shared/HitboxChrono
-- Purpose:  What the server and client halves of Gaxia.Hitbox share: the one way
--           Chrono is started, which part of a thing carries its box, and how a
--           list of hits travels.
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

-- One message carries this many hits at most: 720 bytes.
HitboxChrono.MAX_HITS = 60
local HIT_BYTES : number = 12 -- id (u32), renderTime (f64)

export type Hit = { id: number, renderTime: number }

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

-- All the hits of one frame in one message: a crowd must not run into the remote rate limits.
function HitboxChrono.PackHits(hits: { Hit }): buffer
	local packed = buffer.create(#hits * HIT_BYTES)
	for i, hit in hits do
		buffer.writeu32(packed, (i - 1) * HIT_BYTES, hit.id)
		buffer.writef64(packed, (i - 1) * HIT_BYTES + 4, hit.renderTime)
	end
	return packed
end

-- The hits in a client's message; nil when it isn't a list of hits.
function HitboxChrono.UnpackHits(packed: any): { Hit }?
	if typeof(packed) ~= "buffer" then
		return nil
	end
	local count = buffer.len(packed) / HIT_BYTES
	if count % 1 ~= 0 or count > HitboxChrono.MAX_HITS then
		return nil
	end
	local hits : { Hit } = {}
	for i = 1, count do
		local renderTime = buffer.readf64(packed, (i - 1) * HIT_BYTES + 4)
		if math.abs(renderTime) < math.huge then -- false for NaN too
			table.insert(hits, { id = buffer.readu32(packed, (i - 1) * HIT_BYTES), renderTime = renderTime })
		end
	end
	return hits
end

return HitboxChrono
