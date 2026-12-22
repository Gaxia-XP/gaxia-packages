--!strict
-- ─────────────────────────────────────────────────────────────
-- LootService.lua
-- Location: ServerStorage/__GaxPkgs_Server/Lib/LootService
-- Purpose : Weighted drop tables with PERSISTED pity. Loot boxes / harvest /
--           enemy drops re-roll their own math.random and either have no pity
--           (feels rigged) or pity that resets on rejoin (exploitable). Loot
--           defines weighted tables, rolls server-side, and tracks a per-table
--           miss counter in the profile so a Pity-guaranteed entry is forced
--           within N rolls — surviving rejoins. GetDropRates exposes the honest
--           odds, and every roll feeds Gaxia.Codex.Discover so collection logs
--           stay in sync. PickWeighted is a pure, seed-testable core.
--           A roll the player pays for with Robux, or with a currency Robux can buy,
--           is a "paid random item". Roblox's rules for it: ask CanBuyPaidRandom
--           before taking the payment, and show the chances (DescribeOdds) before
--           the player buys. Roll itself does not know what the game charged.
--
-- Access  : Gaxia.Loot  (server)
--   Gaxia.Loot.DefineTable("Chest", { {Item="Common",Weight=80}, {Item="Epic",Weight=1,Pity=50} })
--   local drop = Gaxia.Loot.Roll(player, "Chest")   -- {Item, viaPity}
--   chestLabel.Text = Gaxia.Loot.DescribeOdds("Chest", player)
--   if not Gaxia.Loot.CanBuyPaidRandom(player) then return end   -- then charge, then Roll
-- ─────────────────────────────────────────────────────────────
local Players           = game:GetService("Players")
local PolicyService     = game:GetService("PolicyService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

-- ── Dependencies ──
local Shared       = ReplicatedStorage.__GaxPkgs.Shared
local Signal       = require(Shared.Signal)
local Lifecycle    = require(script.Parent.ServiceLifecycle)
local DataManager  = require(script.Parent.DataManager)
-- Best-effort auto-discovery on every roll (call-time only, so not a Need).
local CodexService = require(script.Parent.CodexService)

local PITY_KEY : string = "LootPity"

export type LootEntry = { Item: string, Weight: number, Pity: number? }
export type Drop = { Item: string, viaPity: boolean }
-- One possible result of the next roll: Chance 0..1; GuaranteedIn = sure within this many
-- rolls. Only one pity item can drop per roll, so each other one in the table adds 1.
export type Odds = { Item: string, Chance: number, GuaranteedIn: number? }

local LootService = {}

-- (player, tableId, item, viaPity) after every successful Roll
LootService.OnDrop = Signal.new() :: Signal.Signal<Player, string, string, boolean>

local tables: { [string]: { LootEntry } } = {}
local rng = Random.new()

-- ── PURE: pick an index from weights given a roll in [0,1) (seed-testable) ──
function LootService.PickWeighted(weights: { number }, roll01: number): number
	local total = 0
	for _, w in ipairs(weights) do
		total += math.max(0, w)
	end
	if total <= 0 then
		return 1
	end
	local target = roll01 * total
	local acc = 0
	for i, w in ipairs(weights) do
		acc += math.max(0, w)
		if target < acc then
			return i
		end
	end
	return #weights
end

-- ── Table registry ──

function LootService.DefineTable(tableId: string, entries: { LootEntry }): ()
	tables[tableId] = entries
end

function LootService.GetTable(tableId: string): { LootEntry }?
	return tables[tableId]
end

-- Honest base odds (item → probability 0..1) from the weights. Pity is a
-- separate guarantee on top, not folded into these numbers.
function LootService.GetDropRates(tableId: string): { [string]: number }
	local entries = tables[tableId]
	local rates: { [string]: number } = {}
	if not entries then
		return rates
	end
	local total = 0
	for _, e in ipairs(entries) do
		total += math.max(0, e.Weight)
	end
	for _, e in ipairs(entries) do
		rates[e.Item] = if total > 0 then math.max(0, e.Weight) / total else 0
	end
	return rates
end

-- ── Pity persistence ──

local function loadPity(player: Player): { [string]: any }
	local p = DataManager.Get(player, PITY_KEY)
	return (typeof(p) == "table") and p or {}
end

local function savePity(player: Player, p: { [string]: any }): ()
	DataManager.Set(player, PITY_KEY, p)
end

function LootService.GetPity(player: Player, tableId: string, item: string): number
	local tp = loadPity(player)[tableId]
	return (typeof(tp) == "table" and tp[item]) or 0
end

-- ── Paid random items (Roblox policy) ──

-- Every item the next roll can give, in table order, with its real chance. With a
-- `player` their pity counts: GuaranteedIn is what is left, and a roll that is sure to
-- give the pity item has that item at 1 and the rest at 0. Without one: a fresh player.
function LootService.GetOdds(tableId: string, player: Player?): { Odds }
	local entries = tables[tableId]
	if not entries or #entries == 0 then
		return {}
	end
	local total = 0
	for _, e in ipairs(entries) do
		total += math.max(0, e.Weight)
	end
	local out: { Odds } = {}
	local byItem: { [string]: Odds? } = {}
	local forced: Odds? = nil
	local forcedBy = -math.huge
	local pityItems = 0
	for i, e in ipairs(entries) do
		local odds: Odds = byItem[e.Item] or { Item = e.Item, Chance = 0, GuaranteedIn = nil }
		if not byItem[e.Item] then
			byItem[e.Item] = odds
			table.insert(out, odds)
		end
		-- No positive weight at all: PickWeighted gives the first entry.
		odds.Chance += if total > 0 then math.max(0, e.Weight) / total elseif i == 1 then 1 else 0
		if e.Pity then
			local misses = if player then LootService.GetPity(player, tableId, e.Item) else 0
			if not odds.GuaranteedIn then
				pityItems += 1
			end
			odds.GuaranteedIn = math.min(odds.GuaranteedIn or math.huge, math.max(1, math.ceil(e.Pity - misses)))
			-- Same choice as Roll: the pity that is the most overdue on the next roll.
			local overdue = misses + 1 - e.Pity
			if overdue >= 0 and overdue > forcedBy then
				forced, forcedBy = odds, overdue
			end
		end
	end
	for _, odds in ipairs(out) do
		if forced then
			odds.Chance = if odds == forced then 1 else 0
		end
		if odds.GuaranteedIn and odds ~= forced then
			odds.GuaranteedIn += pityItems - 1
		end
	end
	return out
end

-- A chance as a percentage with 4 decimals after its first digit (Roblox's rounding
-- rule for odds), without trailing zeros: 0.0049505 -> "0.49505%".
local function percentText(chance: number): string
	local percent = chance * 100
	if percent <= 0 then
		return "0%"
	end
	local digits = percent
	if percent < 100 then
		-- 99.9999 must not round up to 100: keep the digits of what is missing too.
		digits = math.min(percent, math.max(100 - percent, 1e-6))
	end
	local decimals = math.max(0, 4 - math.floor(math.log10(digits)))
	local text = string.format(`%.{decimals}f`, percent)
	if string.find(text, ".", 1, true) then
		text = (text:gsub("0+$", "")):gsub("%.$", "")
	end
	return text .. "%"
end

-- GetOdds as text to show before the player pays: "Common 98.765%, Epic 1.2346% (sure
-- within 50). Chances are rounded and may not add up to exactly 100%." `nameOf` turns an
-- item id into the name players know. "" for an unknown table.
function LootService.DescribeOdds(tableId: string, player: Player?, nameOf: ((item: string) -> string)?): string
	local parts: { string } = {}
	for _, odds in ipairs(LootService.GetOdds(tableId, player)) do
		local name = if nameOf then nameOf(odds.Item) else odds.Item
		local sure = if odds.GuaranteedIn and odds.Chance < 1 then ` (sure within {odds.GuaranteedIn})` else ""
		table.insert(parts, `{name} {percentText(odds.Chance)}{sure}`)
	end
	if #parts == 0 then
		return ""
	end
	return table.concat(parts, ", ") .. ". Chances are rounded and may not add up to exactly 100%."
end

-- What PolicyService said per player in this server (true = may not buy).
local paidRandomBlocked: { [Player]: boolean } = {}

-- Whether Roblox lets this player buy random items with Robux or with a currency that
-- Robux can buy (some countries, ages and platforms may not). Ask before you take the
-- payment. (false, why) when not, and also when Roblox did not answer. Yields the first
-- time for each player.
function LootService.CanBuyPaidRandom(player: Player): (boolean, string?)
	local blocked = paidRandomBlocked[player]
	if blocked == nil then
		local ok, result = pcall(function(): boolean
			return PolicyService:GetPolicyInfoForPlayerAsync(player).ArePaidRandomItemsRestricted
		end)
		if not ok or typeof(result) ~= "boolean" then
			warn(`[Loot] policy check for {player.Name} failed: {tostring(result)}`)
			return false, "could not check your region, try again"
		end
		blocked = result
		if player.Parent ~= nil then
			paidRandomBlocked[player] = result
		end
	end
	if blocked then
		return false, "not available in your region"
	end
	return true, nil
end

-- True when CanBuyPaidRandom already found that this player may not buy. Never yields
-- (false = allowed, or not asked yet): for hiding a buy button, not for the purchase.
function LootService.IsPaidRandomBlocked(player: Player): boolean
	return paidRandomBlocked[player] == true
end

-- ── Roll ──

function LootService.Roll(player: Player, tableId: string): Drop?
	local entries = tables[tableId]
	if not entries or #entries == 0 then
		return nil
	end

	local pity = loadPity(player)
	local tp = pity[tableId]
	if typeof(tp) ~= "table" then
		tp = {}
		pity[tableId] = tp
	end

	-- Tick every pity item's miss counter once; of those that hit their guarantee, take the
	-- most overdue (the first one on a tie), so none waits behind the others for long.
	local forced: LootEntry? = nil
	local forcedBy = -math.huge
	local ticked: { [string]: boolean } = {}
	for _, e in ipairs(entries) do
		if e.Pity then
			if not ticked[e.Item] then
				ticked[e.Item] = true
				tp[e.Item] = (tp[e.Item] or 0) + 1
			end
			local overdue = tp[e.Item] - e.Pity
			if overdue >= 0 and overdue > forcedBy then
				forced, forcedBy = e, overdue
			end
		end
	end

	local chosen: LootEntry
	local viaPity = false
	if forced then
		chosen = forced
		viaPity = true
	else
		local weights: { number } = {}
		for i, e in ipairs(entries) do
			weights[i] = e.Weight
		end
		chosen = entries[LootService.PickWeighted(weights, rng:NextNumber())]
	end

	-- Drawing a pity entry (forced or lucky) resets its counter.
	if chosen.Pity then
		tp[chosen.Item] = 0
	end
	savePity(player, pity)

	pcall(function()
		CodexService.Discover(player, chosen.Item)
	end)
	LootService.OnDrop:Fire(player, tableId, chosen.Item, viaPity)
	return { Item = chosen.Item, viaPity = viaPity }
end

Lifecycle.Define(LootService, {
	Name = "Loot",
	Needs = {},
	Init = function()
		Players.PlayerRemoving:Connect(function(player: Player)
			paidRandomBlocked[player] = nil
		end)
	end,
})

return LootService
