--!strict
-- ─────────────────────────────────────────────────────────────
-- MonetizationService.lua
-- Location: ServerStorage/__GaxPkgs_Server/Lib/MonetizationService
-- Purpose : Robux income — GamePasses + Developer Products with an IDEMPOTENT
--           ProcessReceipt. The framework had zero MarketplaceService usage, so
--           it literally couldn't take Robux. ProcessReceipt without idempotency
--           is the classic dupe/loss bug; here each granted PurchaseId is
--           persisted in the player's profile so Roblox's retry can never
--           double-grant.
--
-- Access  : Gaxia.Monetization  (server) — list "Monetization" in Features (or touch
--           it at boot) so ProcessReceipt is set before the first receipt arrives:
--   Gaxia.Monetization.RegisterProduct(123456, function(player, receipt)
--     Gaxia.Economy.Add(player, "Gems", 100)
--   end)
--   Gaxia.Monetization.PromptProduct(player, 123456)
--   if Gaxia.Monetization.OwnsGamePass(player, 9999) then ... end              -- bought or on a free trial
--   if Gaxia.Monetization.HasPurchasedGamePass(player, 9999) then ... end      -- bought: safe for permanent rewards
--   Gaxia.Monetization.OnGamePassPurchased:Connect(function(player, passId) ... end)
--   Gaxia.Monetization.OnGamePassTrialStarted:Connect(function(player, passId) ... end)
--   Gaxia.Monetization.OnGamePassOwned:Connect(function(player, passId, justBought) ... end)
--   Gaxia.Monetization.WatchGamePasses({ 9999, 9998 })                          -- then OnGamePassOwned tells who has them
-- ─────────────────────────────────────────────────────────────
local MarketplaceService = game:GetService("MarketplaceService")
local RunService = game:GetService("RunService")
local Players            = game:GetService("Players")
local ReplicatedStorage  = game:GetService("ReplicatedStorage")

-- ── Dependencies ──
-- DataManager is only called from HandleReceipt (call time): a plain require, not a Need.
local Shared      = ReplicatedStorage.__GaxPkgs.Shared
local Signal      = require(Shared.Signal)
local Lifecycle   = require(script.Parent.ServiceLifecycle)
local DataManager = require(script.Parent.DataManager)

-- ── Types ──
-- The receiptInfo table Roblox passes to MarketplaceService.ProcessReceipt. Roblox
-- always sends every field; the ones HandleReceipt does not read are optional so a
-- hand-made receipt (tests) still type-checks.
export type ReceiptInfo = {
	PlayerId: number,
	PurchaseId: string,
	ProductId: number,
	CurrencySpent: number?,
	CurrencyType: Enum.CurrencyType?,
	PlaceIdWherePurchased: number?,
	[string]: any,
}
-- Grants a Developer Product. Must be deterministic and side-effect-once; once it returned,
-- it is never called again for the same PurchaseId. It must error when it could not give the
-- reward (for example the player left while it yielded): Roblox then sends the receipt again.
export type GrantFn = (player: Player, receipt: ReceiptInfo) -> ()

-- Profile.Data key: { [purchaseId] = order }. `order` counts up per player (1, 2, 3 …) so
-- the oldest records can be pruned; records saved by older versions hold `true` and
-- count as the oldest.
local RECEIPTS_KEY : string = "ProcessedReceipts"
-- How many granted PurchaseIds each player keeps. Roblox only re-sends a receipt that
-- was never acknowledged, so a short recent history is enough to stop a double grant
-- (a crash between the save and the PurchaseGranted reply), and the saved data no
-- longer grows with every purchase.
local MAX_RECEIPT_HISTORY : number = 100

local Monetization = {}

-- (player, productId, receiptInfo) after a product's grant succeeded and was recorded
Monetization.OnPurchase = Signal.new() :: Signal.Signal<Player, number, ReceiptInfo>
-- (player, gamePassId) when a player buys a game pass in this server, after Roblox confirms
-- the purchase (GetPassOwnershipAsync Owned). Starting a free trial does not fire it.
Monetization.OnGamePassPurchased = Signal.new() :: Signal.Signal<Player, number>
-- (player, gamePassId) when a player starts a free trial of a game pass in this server. Give
-- temporary perks only, and check OwnsGamePass again when they are used: a trial ends without
-- any event.
Monetization.OnGamePassTrialStarted = Signal.new() :: Signal.Signal<Player, number>

-- (player, gamePassId, justBought) once for each watched pass (WatchGamePasses) that a player has
-- bought: soon after they join, or in the moment Roblox confirms a purchase made here (justBought).
Monetization.OnGamePassOwned = Signal.new() :: Signal.Signal<Player, number, boolean>

local productGrants : { [number]: GrantFn } = {}
-- PurchaseIds whose grant is running, and those recorded but not confirmed as saved yet.
local granting : { [string]: boolean } = {}
local unconfirmed : { [string]: boolean } = {}
-- Confirmed purchases only. A free trial ends without an event, so access that is not a
-- purchase is asked for again every time.
local gamePassCache : { [Player]: { [number]: boolean } } = setmetatable({}, { __mode = "k" }) :: any
-- What each signal already reported, so one pass is announced once. A later prompt for a pass
-- whose trial was announced is a purchase.
local announced : { [Player]: { [number]: "trial" | "bought" } } = {}
-- Seconds between asks when a finished prompt does not show in the ownership answer yet.
local PASS_CONFIRM_DELAYS : { number } = { 1, 2, 4, 8 }
-- A watched pass is asked about until Roblox knows of the purchase, for as long as the player is
-- here: they may have paid. Seconds between those later asks (the last one repeats).
local WATCHED_CONFIRM_DELAYS : { number } = { 15, 30, 60 }
-- Seconds before each further ask after a join, while Roblox does not answer (the last one repeats).
local WATCH_JOIN_DELAYS : { number } = { 2, 8, 30, 60 }

-- Passes of WatchGamePasses, and which of them each player was reported to own.
local watched : { [number]: boolean } = {}
local reported : { [Player]: { [number]: boolean } } = {}
-- Finished prompts that are being confirmed: one lookup per player and pass. `restart` = the
-- prompt finished once more meanwhile.
type Confirming = { restart: boolean }
local confirming : { [Player]: { [number]: Confirming } } = {}

-- ── Public API ──

-- Register the grant for a Developer Product. grantFn must be deterministic and
-- side-effect-once; idempotency is handled here (it won't be called twice for
-- the same PurchaseId).
function Monetization.RegisterProduct(productId: number, grantFn: GrantFn): ()
	productGrants[productId] = grantFn
end

function Monetization.PromptProduct(player: Player, productId: number): ()
	MarketplaceService:PromptProductPurchase(player, productId)
end

function Monetization.PromptGamePass(player: Player, gamePassId: number): ()
	MarketplaceService:PromptGamePassPurchase(player, gamePassId)
end

-- Ask Roblox about a pass: Owned = bought, Active = bought or on a free trial. nil when the
-- check fails. Yields unless the purchase is already cached.
local function cachePurchase(player: Player, gamePassId: number): ()
	local pc = gamePassCache[player]
	if pc == nil then
		pc = {}
		gamePassCache[player] = pc
	end
	pc[gamePassId] = true
end

local function passOwnership(player: Player, gamePassId: number): (boolean?, boolean?)
	local cached = gamePassCache[player]
	if cached and cached[gamePassId] then
		return true, true
	end
	local ok, info = pcall(function(): any
		return (MarketplaceService :: any):GetPassOwnershipAsync(player, gamePassId)
	end)
	if not ok or typeof(info) ~= "table" then
		return nil, nil
	end
	if info.Owned == true then
		cachePurchase(player, gamePassId)
		return true, true
	end
	return false, info.Active == true
end

-- Can the player use the game pass now (bought, or on a free trial)? Call it every time access
-- matters: a trial ends without any event. Only a purchase is cached; otherwise it yields on
-- GetPassOwnershipAsync. A failed Roblox check returns false. Do not give a permanent reward
-- on this answer: use HasPurchasedGamePass. Refunds or revokes of a purchase are only seen
-- after the player rejoins.
function Monetization.OwnsGamePass(player: Player, gamePassId: number): boolean
	local _, active = passOwnership(player, gamePassId)
	return active == true
end

-- Did the player buy the game pass? False during a free trial. Check this before a permanent
-- reward (saved items, currency). Yields unless the purchase is already cached; a failed
-- Roblox check returns false.
function Monetization.HasPurchasedGamePass(player: Player, gamePassId: number): boolean
	local owned = passOwnership(player, gamePassId)
	return owned == true
end

-- Fires OnGamePassOwned, once per player and pass, for a watched pass.
local function reportOwned(player: Player, gamePassId: number, justBought: boolean): ()
	local seen = reported[player]
	if not watched[gamePassId] or seen == nil or seen[gamePassId] then
		return
	end
	seen[gamePassId] = true
	Monetization.OnGamePassOwned:Fire(player, gamePassId, justBought)
end

-- Looks up one watched pass of a player who has just come. Only a missing answer is asked for again.
local function lookUpWatched(player: Player, gamePassId: number): ()
	local try = 0
	while player.Parent do
		local owned = passOwnership(player, gamePassId)
		if not player.Parent then
			return
		end
		if owned then
			reportOwned(player, gamePassId, false)
		end
		if owned ~= nil then
			return
		end
		try += 1
		task.wait(WATCH_JOIN_DELAYS[math.min(try, #WATCH_JOIN_DELAYS)])
	end
end

local function watchPlayer(player: Player): ()
	if reported[player] then
		return
	end
	reported[player] = {}
	for gamePassId in watched do
		task.spawn(lookUpWatched, player, gamePassId)
	end
end

-- Tells through OnGamePassOwned which players have bought these passes: every player here now or
-- later, and at once whoever buys one here. When Roblox does not answer, or does not know of a
-- purchase yet, it is asked again for as long as the player is here. A free trial does not count.
-- Connect to OnGamePassOwned first, then call this once at the top of a Script. It may be
-- called again with more passes.
function Monetization.WatchGamePasses(gamePassIds: { number }): ()
	for _, gamePassId in gamePassIds do
		if typeof(gamePassId) ~= "number" or gamePassId <= 0 then
			warn(`[Monetization] WatchGamePasses: {gamePassId} is no game pass id (ignored)`)
			continue
		end
		if watched[gamePassId] then
			continue
		end
		watched[gamePassId] = true
		for player in reported do
			task.spawn(lookUpWatched, player, gamePassId)
		end
	end
	for _, player in Players:GetPlayers() do
		watchPlayer(player)
	end
end

-- The prompt also reports success when a free trial starts, so ask what really happened.
local function confirmPurchase(player: Player, gamePassId: number, state: Confirming): ()
	local attempt = 0
	while true do
		attempt += 1
		if state.restart then
			state.restart = false
			attempt = 1
		end
		local owned, active = passOwnership(player, gamePassId)
		if not player.Parent then
			return
		end
		-- Studio's test purchases are never recorded: take the prompt's word there.
		if owned == false and not active and RunService:IsStudio() then
			cachePurchase(player, gamePassId)
			owned = true
		end
		local seen = announced[player]
		if seen == nil then
			seen = {}
			announced[player] = seen
		end
		if owned then
			if seen[gamePassId] ~= "bought" then
				seen[gamePassId] = "bought"
				Monetization.OnGamePassPurchased:Fire(player, gamePassId)
			end
			reportOwned(player, gamePassId, true)
			return
		end
		-- Keep asking after a trial: a purchase made during a trial that started in another
		-- server looks like a trial until Roblox's answer catches up.
		if active and not seen[gamePassId] then
			seen[gamePassId] = "trial"
			Monetization.OnGamePassTrialStarted:Fire(player, gamePassId)
		end
		local delay: number? = PASS_CONFIRM_DELAYS[attempt]
		if delay == nil then
			local late = attempt - #PASS_CONFIRM_DELAYS
			if late == 1 and not seen[gamePassId] then
				warn(`[Monetization] game pass {gamePassId} for {player.Name}: the prompt finished but Roblox does not report a purchase or trial`)
			end
			-- Also after a trial: what was bought during it can take longer to show.
			if watched[gamePassId] then
				delay = WATCHED_CONFIRM_DELAYS[math.min(late, #WATCHED_CONFIRM_DELAYS)]
			elseif not state.restart then
				return
			end
		end
		if delay then
			-- A prompt that finishes meanwhile is looked at right away.
			local waited = 0
			while waited < delay and not state.restart do
				waited += task.wait(math.min(1, delay - waited))
			end
		end
	end
end

local function onGamePassPurchaseFinished(player: Player, gamePassId: number, wasPurchased: boolean): ()
	if not wasPurchased then
		return
	end
	local mine = confirming[player]
	if mine == nil then
		mine = {}
		confirming[player] = mine
	end
	local running = mine[gamePassId]
	if running then
		running.restart = true
		return
	end
	local state: Confirming = { restart = false }
	mine[gamePassId] = state
	confirmPurchase(player, gamePassId, state)
	mine[gamePassId] = nil
end

-- ── ProcessReceipt (idempotent) ──
local Decision = Enum.ProductPurchaseDecision

-- Record `pid` as granted, newest last, and drop the oldest records beyond
-- MAX_RECEIPT_HISTORY. Old `true` records (earlier versions) sort as the oldest. A record
-- that is still waiting for its save stays: without it the receipt would never be confirmed.
type ReceiptRecord = { pid: string, order: number }
local function recordReceipt(processed: { [string]: any }, pid: string): ()
	local entries: { ReceiptRecord } = {}
	local newest = 0
	for key, value in processed do
		local order = if typeof(value) == "number" then value else 0
		newest = math.max(newest, order)
		table.insert(entries, { pid = key, order = order })
	end
	processed[pid] = newest + 1
	local excess = #entries + 1 - MAX_RECEIPT_HISTORY
	if excess <= 0 then
		return
	end
	table.sort(entries, function(a: ReceiptRecord, b: ReceiptRecord): boolean
		if a.order ~= b.order then
			return a.order < b.order
		end
		return a.pid < b.pid
	end)
	for _, entry in ipairs(entries) do
		if excess <= 0 then
			break
		end
		if not unconfirmed[entry.pid] then
			processed[entry.pid] = nil
			excess -= 1
		end
	end
end

-- PurchaseGranted tells Roblox to never send the receipt again, so it waits until the
-- saved data holds the PurchaseId: a crash or a DataStore outage before that would lose a
-- paid item. NotProcessedYet (the player left and the last save failed) is safe: Roblox
-- sends the receipt again and the PurchaseId, if it was saved after all, stops a second grant.
local function confirmSaved(player: Player, pid: string): Enum.ProductPurchaseDecision
	unconfirmed[pid] = true
	local saved = DataManager.SaveAndWait(player, function(savedData: { [string]: any }): boolean
		local receipts = savedData[RECEIPTS_KEY]
		return typeof(receipts) == "table" and receipts[pid] ~= nil
	end)
	unconfirmed[pid] = nil
	return if saved then Decision.PurchaseGranted else Decision.NotProcessedYet
end

-- A local function so Init binds this exact function (Monetization.HandleReceipt is
-- the same function once the service has started).
local function handleReceipt(receiptInfo: ReceiptInfo): Enum.ProductPurchaseDecision
	local player = Players:GetPlayerByUserId(receiptInfo.PlayerId)
	if not player then
		return Decision.NotProcessedYet -- player left; Roblox retries when they return
	end
	if not DataManager.IsLoaded(player) then
		return Decision.NotProcessedYet -- profile not ready (or Data not running); retry
	end

	local processed = DataManager.Get(player, RECEIPTS_KEY)
	if typeof(processed) ~= "table" then
		processed = {}
	end
	local pid = tostring(receiptInfo.PurchaseId)
	if processed[pid] then
		return confirmSaved(player, pid) -- already granted → idempotent, never double-grant
	end

	local grant = productGrants[receiptInfo.ProductId]
	if not grant then
		-- Unknown product (maybe registered after a restart) — do NOT consume; retry later.
		return Decision.NotProcessedYet
	end

	if granting[pid] then
		return Decision.NotProcessedYet -- the same receipt again while its grant still yields
	end
	granting[pid] = true
	local ok, err = pcall(grant :: (Player, ReceiptInfo) -> ...any, player, receiptInfo)
	granting[pid] = nil
	if not ok then
		warn(`[Monetization] grant for product {receiptInfo.ProductId} failed: {err}`)
		return Decision.NotProcessedYet -- grant errored → retry (don't mark processed)
	end

	-- The grant may have yielded while other receipts were recorded or the player left.
	processed = DataManager.Get(player, RECEIPTS_KEY)
	if typeof(processed) ~= "table" then
		processed = {}
	end
	recordReceipt(processed, pid)
	if not DataManager.Set(player, RECEIPTS_KEY, processed) then
		-- The player left while the grant yielded. It did not error, so the reward was given
		-- before that and is in the player's last save: a retry would give it again.
		return Decision.PurchaseGranted
	end
	Monetization.OnPurchase:Fire(player, receiptInfo.ProductId, receiptInfo)
	return confirmSaved(player, pid)
end
Monetization.HandleReceipt = handleReceipt

-- Init installs the single allowed ProcessReceipt callback (last writer wins) and
-- listens to PromptGamePassPurchaseFinished (OnGamePassPurchased / OnGamePassTrialStarted). List
-- "Monetization" in Features when the game sells Developer Products so it is bound at
-- boot; otherwise it binds the first time the game touches Gaxia.Monetization or calls
-- one of its functions (e.g. RegisterProduct) — NOT when the module is merely
-- required, as it used to be. A game that installs its own ProcessReceipt router
-- (delegating to HandleReceipt) must start Monetization first (Features,
-- GaxiaServer.Monetization, or GaxiaServer.Lifecycle.Ensure) and assign its router
-- after, or Init overwrites it.
Lifecycle.Define(Monetization, {
	Name = "Monetization",
	Needs = {},
	Init = function()
		MarketplaceService.ProcessReceipt = handleReceipt
		MarketplaceService.PromptGamePassPurchaseFinished:Connect(onGamePassPurchaseFinished)
		Players.PlayerRemoving:Connect(function(player: Player)
			announced[player] = nil
			confirming[player] = nil
			reported[player] = nil
		end)
		Players.PlayerAdded:Connect(function(player: Player)
			if next(watched) ~= nil then
				watchPlayer(player)
			end
		end)
	end,
})

return Monetization
