--!strict
-- ─────────────────────────────────────────────────────────────
-- TipsService.lua
-- Location: ServerStorage/__GaxPkgs_Server/Lib/TipsService
-- Purpose : The memory of Gaxia.Tips: which tips a player has seen, in their save file.
--           The tips themselves (text, when, arrow) live on the client.
--
-- Access  : GaxiaServer.Tips  (server)
--   GaxiaServer.Tips.HasSeen(player, "Jump")
--   GaxiaServer.Tips.Reset(player) -- show everything again, for testing
-- The client asks through Tips.Read and Tips.MarkSeen. A client can only mark its own tips.
-- ─────────────────────────────────────────────────────────────
local ReplicatedStorage = game:GetService("ReplicatedStorage")

-- ── Dependencies (static requires only; see playbooks/framework) ──
local Shared      = ReplicatedStorage.__GaxPkgs.Shared
local Net         = require(Shared.NetService)
local DataManager = require(script.Parent.DataManager)
local Lifecycle   = require(script.Parent.ServiceLifecycle)

local TipsService = {}

-- ── Constants ──
local DATA_KEY     : string = "SeenTips" -- Profile.Data.SeenTips = { [tip id]: true }. Never rename: it is in save files
local MAX_ID_BYTES : number = 40
local MAX_IDS      : number = 200 -- per player, so that a cheater cannot fill the save file

-- ── Helpers ──

local function isId(value: any): boolean
	-- Text that is not UTF-8 cannot be saved: it would make every save of this player fail.
	return type(value) == "string" and #value > 0 and #value <= MAX_ID_BYTES and utf8.len(value) ~= nil
end

local function seenOf(player: Player): { [string]: boolean }
	local seen = DataManager.Get(player, DATA_KEY)
	return if type(seen) == "table" then seen else {}
end

-- ── Public API ──

-- True when the player has seen the tip. False while their data is not loaded yet.
function TipsService.HasSeen(player: Player, id: string): boolean
	return DataManager.IsLoaded(player) and seenOf(player)[id] == true
end

-- Remembers that the player has seen the tip. False when their data is not loaded, or the id is not
-- 1 to 40 characters. The client does this by itself.
function TipsService.MarkSeen(player: Player, id: string): boolean
	if not isId(id) or not DataManager.IsLoaded(player) then
		return false
	end
	local seen = table.clone(seenOf(player))
	if seen[id] then
		return true
	end
	local count = 0
	for _ in seen do
		count += 1
	end
	if count >= MAX_IDS then
		return false
	end
	seen[id] = true
	return DataManager.Set(player, DATA_KEY, seen)
end

-- Forgets one tip, or all of them without `id`. The player sees them again from their next join.
function TipsService.Reset(player: Player, id: string?): boolean
	if not DataManager.IsLoaded(player) then
		return false
	end
	local seen = if id then table.clone(seenOf(player)) else {}
	if id then
		seen[id] = nil
	end
	return DataManager.Set(player, DATA_KEY, seen)
end

Lifecycle.Define(TipsService, {
	Name = "Tips",
	Needs = {},
	Init = function()
		-- The ids this player has seen; nil when their data did not load in time (the client asks again).
		Net.Server.RegisterFunction("Tips.Read", {
			schema = function(payload: any): boolean
				return type(payload) == "table" and next(payload) == nil
			end,
			handler = function(context: any): { string }?
				if DataManager.WaitFor(context.player, 20) == nil then
					return nil
				end
				local ids : { string } = {}
				for id in seenOf(context.player) do
					table.insert(ids, id)
				end
				return ids
			end,
			rate = 1,
			burst = 3,
			budget = "tiny",
			concurrency = 1,
		})
		Net.Server.RegisterFunction("Tips.MarkSeen", {
			schema = function(payload: any): boolean
				return type(payload) == "table" and isId(payload.id)
			end,
			handler = function(context: any, payload: any): boolean
				return TipsService.MarkSeen(context.player, payload.id)
			end,
			rate = 4,
			burst = 10,
			budget = "tiny",
			concurrency = 2,
		})
	end,
})

return TipsService
