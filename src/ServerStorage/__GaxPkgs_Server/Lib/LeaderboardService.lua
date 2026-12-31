--!strict
-- ─────────────────────────────────────────────────────────────
-- LeaderboardService.lua
-- Location: ServerStorage/__GaxPkgs_Server/Lib/LeaderboardService
-- Purpose : Thin OrderedDataStore wrapper for global top-N
--           leaderboards with name resolution and 60s caching
--           so we don't burn the per-server DataStore budget.
--           Record / GetBoard: a "best ever" board. Record never lowers a score and keeps
--           trying until it is written; GetBoard is the list as one player sees it.
--
-- Lifecycle: Init flushes unwritten records when the server closes; Start tries them again.
-- ─────────────────────────────────────────────────────────────

local DataStoreService = game:GetService("DataStoreService")
local UserService = game:GetService("UserService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

-- ── Dependencies ──
local Shared    = ReplicatedStorage.__GaxPkgs.Shared
local Signal    = require(Shared.Signal)
local Lifecycle = require(script.Parent.ServiceLifecycle)
local Config    = require(script.Parent.Parent.Config)
local EConfig   = require(script.Parent.EffectiveConfig)

-- Config default <- runtime Flag override, read per call.
local function cacheTTL(): number
	return EConfig.Get("Leaderboard.CacheTTL", Config.Leaderboard.CacheTTL or 60)
end

-- OrderedDataStore pages hold 1..100 entries (GetSortedAsync errors outside that).
local MAX_TOP_N: number = 100

-- Clamp a requested entry count to a whole number in 1..MAX_TOP_N.
local function clampCount(n: number): number
	if n ~= n then
		return MAX_TOP_N -- NaN
	end
	return math.clamp(math.floor(n), 1, MAX_TOP_N)
end

local function defaultTopN(): number
	return clampCount(EConfig.Get("Leaderboard.DefaultTopN", Config.Leaderboard.DefaultTopN or MAX_TOP_N))
end

-- ── Types ──
export type LeaderboardEntry = {
	userId: number,
	name: string?,
	value: number,
	rank: number,
}

-- One line of a board as a player sees it (GetBoard).
export type BoardRow = {
	rank: number, -- equal scores share a rank: 1, 2, 2, 4
	userId: number,
	name: string, -- display name; "Player" when Roblox did not tell it
	value: number,
	mine: boolean,
}
export type Board = {
	failed: boolean, -- the list could never be read: say so, do not show an empty board
	rows: { BoardRow },
	value: number?, -- the player's own best, nil for none
	rank: number?, -- nil without a score, or when it is below the 100 best
}
export type BoardOptions = {
	Count: number?, -- rows to return (default 10, at most 100)
	-- The player's best as the game knows it, when that can be newer than the board. nil or 0 = none.
	Own: number?,
	Record: boolean?, -- false: do not write Own to the board when it is missing there (default true)
}

type CachedTop = {
	entries: { LeaderboardEntry },
	expiresAt: number,
}

-- ── Module ──
local LeaderboardService = {}

-- WHY: keep one OrderedDataStore handle per board name to share quota.
local stores: { [string]: OrderedDataStore } = {}
local topCache: { [string]: CachedTop } = {}

-- Record: what is not in the store yet, and what this server has written, by board and user id.
type Unwritten = { value: number, writing: boolean }
local unwritten: { [string]: { [number]: Unwritten } } = {}
local written: { [string]: { [number]: number } } = {}
local writing: number = 0

-- GetBoard: the 100 best of a board, read once for everybody who asks.
type List = { entries: { LeaderboardEntry }?, readAt: number, reading: boolean, waiting: { thread } }
local lists: { [string]: List } = {}
local displayNames: { [number]: string } = {}

local RECORD_WAITS: { number } = { 1, 2 } -- seconds between the three tries of a write
local RECORD_RETRY: number = 30 -- seconds until records that did not get through are tried again
local CLOSE_WAIT: number = 25 -- seconds a closing server waits for them (Roblox gives it 30)
local AFTER_FAIL: number = 10 -- seconds until a list that could not be read is asked for again
local DEFAULT_ROWS: number = 10
local NOBODY: string = "Player"

-- (name, userId, value) after a successful Update write (value is the stored whole number)
LeaderboardService.OnUpdate = Signal.new() :: Signal.Signal<string, number, number>

-- ── Helpers ──

local function getCacheKey(name: string, count: number): string
	return `{name}::{count}`
end

local function invalidateCacheForName(name: string): ()
	-- WHY: a single Update can change any rank, so blow away every cached count for this board.
	for key in pairs(topCache) do
		if string.sub(key, 1, #name + 2) == `{name}::` then
			topCache[key] = nil
		end
	end
end

-- ── Public API ──

function LeaderboardService.GetStore(name: string): OrderedDataStore
	local existing: OrderedDataStore? = stores[name]
	if existing then
		return existing
	end
	local store: OrderedDataStore = DataStoreService:GetOrderedDataStore(name)
	stores[name] = store
	return store
end

-- Write a player's score. OrderedDataStore keeps whole numbers only, so `value` is
-- rounded down (12.7 -> 12). Returns false (with a warning) for a value that is not a
-- finite number, or when the write fails.
function LeaderboardService.Update(name: string, userId: number, value: number): boolean
	if typeof(value) ~= "number" or value ~= value or value == math.huge or value == -math.huge then
		warn(`[LeaderboardService] Update ignored for {name}/{userId}: value must be a finite number, got {value}`)
		return false
	end
	local intValue: number = math.floor(value)
	local store: OrderedDataStore = LeaderboardService.GetStore(name)
	local ok, err = pcall(function()
		store:SetAsync(tostring(userId), intValue)
	end)
	if not ok then
		warn(`[LeaderboardService] Update failed for {name}/{userId}: {err}`)
		return false
	end
	invalidateCacheForName(name)
	LeaderboardService.OnUpdate:Fire(name, userId, intValue)
	return true
end

-- The top `count` entries (default Leaderboard.DefaultTopN), best first. `count` is
-- clamped to 1..100 (an OrderedDataStore page holds at most 100). Cached CacheTTL seconds.
function LeaderboardService.GetTop(name: string, count: number?): { LeaderboardEntry }
	local n: number = if typeof(count) == "number" then clampCount(count) else defaultTopN()
	local cacheKey: string = getCacheKey(name, n)
	local cached: CachedTop? = topCache[cacheKey]
	if cached and cached.expiresAt > os.clock() then
		return cached.entries
	end

	local store: OrderedDataStore = LeaderboardService.GetStore(name)
	local results: { LeaderboardEntry } = {}

	local ok, pages = pcall(function()
		return store:GetSortedAsync(false, n)
	end)
	if not ok or not pages then
		warn(`[LeaderboardService] GetSortedAsync failed for {name}: {pages}`)
		return results
	end

	local ok2, page = pcall(function()
		return pages:GetCurrentPage()
	end)
	if not ok2 or not page then
		warn(`[LeaderboardService] GetCurrentPage failed for {name}: {page}`)
		return results
	end

	local userIds: { number } = {}
	for rank, entry in ipairs(page) do
		local uid: number = tonumber(entry.key) or 0
		table.insert(results, {
			userId = uid,
			name = nil,
			value = entry.value,
			rank = rank,
		})
		if uid > 0 then
			table.insert(userIds, uid)
		end
	end

	-- WHY: name resolution is best-effort; never fail the board because a username lookup tripped.
	if #userIds > 0 then
		local okNames, infos = pcall(function()
			return UserService:GetUserInfosByUserIdsAsync(userIds)
		end)
		if okNames and infos then
			local byId: { [number]: string } = {}
			for _, info in ipairs(infos) do
				byId[info.Id] = info.Username
			end
			for _, row in ipairs(results) do
				row.name = byId[row.userId]
			end
		else
			warn(`[LeaderboardService] Username resolution failed for {name}: {infos}`)
		end
	end

	topCache[cacheKey] = {
		entries = results,
		expiresAt = os.clock() + cacheTTL(),
	}
	return results
end

function LeaderboardService.GetRank(name: string, userId: number): number?
	-- WHY: scan the cached/fetched top list; OrderedDataStore has no direct rank lookup.
	local top: { LeaderboardEntry } = LeaderboardService.GetTop(name, defaultTopN())
	for _, entry in ipairs(top) do
		if entry.userId == userId then
			return entry.rank
		end
	end
	return nil
end

-- ── Best-ever boards: Record and GetBoard ──

-- Writes one record, unless a write of it is under way. What fails stays for the next round.
local function writeRecord(name: string, userId: number): ()
	local byUser = unwritten[name]
	local record = byUser and byUser[userId]
	if byUser == nil or record == nil or record.writing then
		return
	end
	record.writing = true
	writing += 1
	task.spawn(function()
		local value, ok, raised = record.value, false, false
		for try = 1, #RECORD_WAITS + 1 do
			ok = pcall(function()
				LeaderboardService.GetStore(name):UpdateAsync(tostring(userId), function(old: any): any
					raised = type(old) ~= "number" or old < value
					return if raised then value else nil
				end)
			end)
			if ok or RECORD_WAITS[try] == nil then
				break
			end
			task.wait(RECORD_WAITS[try])
		end
		record.writing = false
		writing -= 1
		if ok then
			local done = written[name] or {}
			written[name] = done
			done[userId] = value
			if raised then
				invalidateCacheForName(name)
				LeaderboardService.OnUpdate:Fire(name, userId, value)
			end
		end
		if record.value > value then
			writeRecord(name, userId) -- a better one came meanwhile
		elseif ok then
			byUser[userId] = nil
		else
			warn(`[LeaderboardService] Record of {name}/{userId} did not get through; it is tried again in {RECORD_RETRY} s`)
		end
	end)
end

-- Puts a player's best on a board that only ever goes up: a value that is not better than
-- the stored one changes nothing. Returns at once. A write that fails is tried again while the
-- server runs, also after the player left. `value` is rounded down.
function LeaderboardService.Record(name: string, userId: number, value: number): ()
	if typeof(value) ~= "number" or value ~= value or value == math.huge or value == -math.huge then
		warn(`[LeaderboardService] Record ignored for {name}/{userId}: value must be a finite number, got {value}`)
		return
	end
	local whole = math.floor(value)
	local done = written[name] and written[name][userId]
	if done and whole <= done then
		return
	end
	local byUser = unwritten[name] or {}
	unwritten[name] = byUser
	local record = byUser[userId]
	if record == nil then
		byUser[userId] = { value = whole, writing = false }
	elseif whole > record.value then
		record.value = whole
	end
	writeRecord(name, userId)
end

local function retryRecords(): ()
	for name, byUser in unwritten do
		for userId in table.clone(byUser) do
			writeRecord(name, userId)
		end
	end
end

-- The 100 best of a board, or nil when they could never be read. An older list is better than
-- none. Yields only while the list is being read; everybody who asks meanwhile gets that read.
local function listOf(name: string): { LeaderboardEntry }?
	local known = lists[name]
	local list: List = known or { entries = nil :: { LeaderboardEntry }?, readAt = -math.huge, reading = false, waiting = {} }
	lists[name] = list
	if list.reading then
		table.insert(list.waiting, coroutine.running())
		coroutine.yield()
		return list.entries
	end
	if os.clock() - list.readAt < cacheTTL() then
		return list.entries
	end
	list.reading = true
	local ok, page = pcall(function(): any
		return LeaderboardService.GetStore(name):GetSortedAsync(false, MAX_TOP_N):GetCurrentPage()
	end)
	list.readAt = os.clock()
	if ok then
		local entries: { LeaderboardEntry } = {}
		for rank, item: any in page :: { any } do
			entries[rank] = { userId = tonumber(item.key) or 0, value = item.value, rank = rank }
		end
		list.entries = entries
	else
		list.readAt += AFTER_FAIL - cacheTTL()
		warn(`[LeaderboardService] {name} could not be read: {page}`)
	end
	list.reading = false
	local waiting = list.waiting
	list.waiting = {}
	for _, thread in waiting do
		task.spawn(thread)
	end
	return list.entries
end

local function learnNames(userIds: { number }): ()
	local unknown: { number } = {}
	for _, userId in userIds do
		if userId > 0 and displayNames[userId] == nil then
			table.insert(unknown, userId)
		end
	end
	if #unknown == 0 then
		return
	end
	local ok, infos = pcall(function()
		return UserService:GetUserInfosByUserIdsAsync(unknown)
	end)
	if ok then
		for _, info in infos do
			displayNames[info.Id] = info.DisplayName
		end
	end
end

-- The board as `player` sees it: the best rows, with the player's own score where it belongs even
-- before the list is read again, and the rank it gives. Yields while the list is read (kept
-- Leaderboard.CacheTTL seconds). Use it with Record. Limit how often a client may ask for it.
function LeaderboardService.GetBoard(name: string, player: Player, options: BoardOptions?): Board
	local opts: BoardOptions = options or {}
	local count = clampCount(opts.Count or DEFAULT_ROWS)
	local own: number? = if opts.Own ~= 0 then opts.Own else nil
	local entries = listOf(name)
	if entries == nil then
		return { failed = true, rows = {}, value = own, rank = nil }
	end

	local others: { LeaderboardEntry } = {}
	local stored: number? = nil
	for _, entry in entries do
		if entry.userId == player.UserId then
			stored = entry.value
		else
			table.insert(others, entry)
		end
	end
	-- Scores can be negative (times: the fastest is the highest), so none is nil and not 0.
	local best: number? = if own and stored then math.max(own, stored) else own or stored
	-- Behind the last of a full list nobody can tell the rank.
	if best and (stored or #entries < MAX_TOP_N or best >= entries[#entries].value) then
		local at = 1
		while others[at] and others[at].value > best do
			at += 1
		end
		table.insert(others, at, { userId = player.UserId, value = best, rank = at })
		if opts.Record ~= false and (stored == nil or stored < best) then
			LeaderboardService.Record(name, player.UserId, best) -- an earlier write never got through
		end
	end

	local shown: { number } = {}
	for i = 1, math.min(count, #others) do
		if others[i].userId ~= player.UserId then
			table.insert(shown, others[i].userId)
		end
	end
	learnNames(shown)

	local rows: { BoardRow } = {}
	local rank, mine: number? = 0, nil
	for i, entry in others do
		if i == 1 or entry.value < others[i - 1].value then
			rank = i
		end
		local isMine = entry.userId == player.UserId
		if isMine then
			mine = rank
		end
		if i <= count then
			rows[i] = {
				rank = rank,
				userId = entry.userId,
				name = if isMine then player.DisplayName else displayNames[entry.userId] or NOBODY,
				value = entry.value,
				mine = isMine,
			}
		end
	end
	return { failed = false, rows = rows, value = best, rank = mine }
end

local function hasUnwritten(): boolean
	for _, byUser in unwritten do
		if next(byUser) ~= nil then
			return true
		end
	end
	return false
end

Lifecycle.Define(LeaderboardService, {
	Name = "Leaderboard",
	Needs = {},
	Init = function()
		game:BindToClose(function()
			local deadline = os.clock() + CLOSE_WAIT
			while (writing > 0 or hasUnwritten()) and os.clock() < deadline do
				retryRecords()
				task.wait(1)
			end
		end)
	end,
	Start = function()
		while true do
			task.wait(RECORD_RETRY)
			retryRecords()
		end
	end,
})

return LeaderboardService
