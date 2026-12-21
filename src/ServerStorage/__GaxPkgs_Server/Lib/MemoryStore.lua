--!strict
-- ─────────────────────────────────────────────────────────────
-- MemoryStore.lua  (Gaxia.Memory)
-- Location: ServerStorage/__GaxPkgs_Server/Lib/MemoryStore
-- Purpose : Cross-server ephemeral storage over MemoryStoreService — a sorted
--           map (matchmaking pools, global leaderboards, global cooldowns) and a
--           priority queue (matchmaking intake). Raw MemoryStore throws without
--           Studio API access and has a fiddly read/remove handshake. This wraps
--           it with one clean API AND a transparent in-memory FALLBACK: when the
--           real service is unreachable (Studio, no API access) every op routes
--           to a local table so code still runs and is testable — single-server,
--           but correct. The real store is tried again 60 s after a failure.
--           Backs global CooldownService (18.4) + PartyService (24.8).
--
-- Access  : Gaxia.Memory  (server)
--   Gaxia.Memory.MapSet("ranks", tostring(uid), {name=n}, 3600, score)
--   local top = Gaxia.Memory.MapRange("ranks", 10, false)  -- highest first
-- ─────────────────────────────────────────────────────────────
local MemoryStoreService = game:GetService("MemoryStoreService")

local Lifecycle = require(script.Parent.ServiceLifecycle)

-- One MapRange result row.
export type MapRangeEntry = { key: string, value: any, sortKey: number }

local Memory = {}

-- ── Availability probe ──
-- The first call probes the real store. When the probe or a live call fails,
-- every op routes to the local fallback for RETRY_AFTER seconds, then the next
-- call probes the real store again (Studio without API access, a MemoryStore
-- outage, a throttled request). Entries written to the fallback stay local: they
-- are not copied to the real store when it comes back, but this server keeps
-- seeing them until their TTL ends (MapGet / MapRange merge them with the real
-- store, QueueRead returns them before reading the real queue), and MapSet /
-- MapRemove on the same key replace or delete the local copy.
local RETRY_AFTER : number = 60

local probed = false
-- The real store answered at least once: this is a live server, not Studio without access.
local realWorked = false
local fallback = false
local fallbackSince = 0

local function useFallback(): ()
	fallback = true
	fallbackSince = os.clock()
end

local function ensureProbe(): ()
	if probed and not (fallback and os.clock() - fallbackSince >= RETRY_AFTER) then
		return
	end
	probed = true
	local ok = pcall(function()
		local m = MemoryStoreService:GetSortedMap("__gaxia_probe")
		m:SetAsync("__probe", 1, 1)
	end)
	if ok then
		fallback = false
		realWorked = true
	else
		useFallback()
	end
end

-- True while calls use the local single-server fallback. After a failure the real
-- store is tried again 60 seconds later (on the next call), so this can turn false again.
function Memory.IsUsingFallback(): boolean
	ensureProbe()
	return fallback
end

-- ─────────────────────────────────────────────────────────────
-- In-memory fallback structures
-- ─────────────────────────────────────────────────────────────
type MapEntry = { value: any, sortKey: number, expireAt: number }
local localMaps: { [string]: { [string]: MapEntry } } = {}
type QueueEntry = { id: number, value: any, priority: number, expireAt: number }
local localQueues: { [string]: { QueueEntry } } = {}
local queueSeq = 0
local readBatches: { [string]: { string } } = {} -- readId → entry ids (stringified)

local function now(): number
	return os.time()
end

local function fbMap(name: string): { [string]: MapEntry }
	local m = localMaps[name]
	if not m then
		m = {}
		localMaps[name] = m
	end
	return m
end

-- A copy of a stored value (tables copied all the way down).
local function deepCopy(value: any): any
	if typeof(value) ~= "table" then
		return value
	end
	local out = {}
	for k, v in pairs(value) do
		out[k] = deepCopy(v)
	end
	return out
end

-- Live (not expired) local entry for key, or nil. Drops an expired one.
local function liveLocal(mapName: string, key: string): MapEntry?
	local m = localMaps[mapName]
	local e = m and m[key]
	if not e then
		return nil
	end
	if e.expireAt < now() then
		(m :: { [string]: MapEntry })[key] = nil
		return nil
	end
	return e
end

-- Forget the local copy of key (the real store now holds the current value).
local function dropLocal(mapName: string, key: string): ()
	local m = localMaps[mapName]
	if m then
		m[key] = nil
		if next(m) == nil then
			localMaps[mapName] = nil
		end
	end
end

-- Live entries of the local queue (expired ones are dropped from it).
local function liveQueue(queueName: string): { QueueEntry }
	local q = localQueues[queueName]
	if not q then
		return {}
	end
	local t = now()
	for i = #q, 1, -1 do
		if q[i].expireAt < t then
			table.remove(q, i)
		end
	end
	if #q == 0 then
		localQueues[queueName] = nil
	end
	return table.clone(q)
end

-- ── Sorted map ──

function Memory.MapSet(mapName: string, key: string, value: any, ttl: number, sortKey: number?): boolean
	ensureProbe()
	if not fallback then
		local ok = pcall(function()
			local m = MemoryStoreService:GetSortedMap(mapName)
			m:SetAsync(key, value, ttl, sortKey)
		end)
		if ok then
			dropLocal(mapName, key)
			return true
		end
		useFallback() -- fall through to local on a live failure
	end
	fbMap(mapName)[key] = { value = value, sortKey = sortKey or 0, expireAt = now() + ttl }
	return true
end

function Memory.MapGet(mapName: string, key: string): any
	ensureProbe()
	if not fallback then
		local ok, v = pcall(function()
			return MemoryStoreService:GetSortedMap(mapName):GetAsync(key)
		end)
		if ok then
			if v ~= nil then
				return v
			end
			-- Not in the real store: a value this server wrote during a fallback.
			local e = liveLocal(mapName, key)
			return if e then e.value else nil
		end
		useFallback()
	end
	local e = liveLocal(mapName, key)
	return if e then e.value else nil
end

function Memory.MapRemove(mapName: string, key: string): boolean
	ensureProbe()
	if not fallback then
		local ok = pcall(function()
			MemoryStoreService:GetSortedMap(mapName):RemoveAsync(key)
		end)
		if ok then
			dropLocal(mapName, key)
			return true
		end
		useFallback()
	end
	dropLocal(mapName, key)
	return true
end

-- Changes one entry atomically: `transform(value, sortKey)` gets the current value (nil
-- when there is none) and returns the new value and sort key, or nil to leave it as it is.
-- MemoryStore may call it more than once, so it must not yield or have side effects.
-- Returns (true, the value written or nil when transform returned nil), or (false, nil)
-- when the real store failed: no local copy is written then, because a change that only
-- this server sees is no use for a cross-server check. It changes the local entry only when
-- the real store never answered (Studio without API access), or when only this server's
-- fallback copy holds the key. After a live error elsewhere it still tries the real store.
function Memory.MapUpdate(
	mapName: string,
	key: string,
	transform: (value: any, sortKey: number?) -> (any, number?),
	ttl: number
): (boolean, any)
	ensureProbe()
	if not fallback or realWorked then
		local sawNothing = false
		local ok, result = pcall(function()
			return MemoryStoreService:GetSortedMap(mapName):UpdateAsync(key, function(value: any, sortKey: number?): (any, number?)
				sawNothing = value == nil
				return transform(value, sortKey)
			end, ttl)
		end)
		if ok then
			if result ~= nil then
				dropLocal(mapName, key)
				return true, result
			end
			if not (sawNothing and liveLocal(mapName, key)) then
				return true, nil
			end
			-- Not in the real store: a value this server wrote during a fallback. Change that.
		else
			warn(`[Memory] MapUpdate('{mapName}', '{key}') failed: {tostring(result)}`)
			return false, nil
		end
	end
	-- Copies in and out, as the real store does: the caller may change what it gets.
	local e = liveLocal(mapName, key)
	local value, sortKey = transform(if e then deepCopy(e.value) else nil, if e then e.sortKey else nil)
	if value == nil then
		return true, nil
	end
	fbMap(mapName)[key] = { value = deepCopy(value), sortKey = sortKey or 0, expireAt = now() + ttl }
	return true, value
end

-- Return up to `count` entries sorted by sortKey. ascending=false → highest first.
-- Entries this server wrote during a fallback (still within their TTL) are included.
function Memory.MapRange(mapName: string, count: number, ascending: boolean?): { MapRangeEntry }
	ensureProbe()
	local asc = ascending ~= false
	local entries: { MapRangeEntry } = {}
	local seen: { [string]: boolean } = {}
	if not fallback then
		local ok, result = pcall(function()
			local dir = if asc then Enum.SortDirection.Ascending else Enum.SortDirection.Descending
			return MemoryStoreService:GetSortedMap(mapName):GetRangeAsync(dir, count)
		end)
		if ok then
			if localMaps[mapName] == nil then
				return result
			end
			for _, row in result do
				table.insert(entries, row)
				seen[row.key] = true
			end
		else
			useFallback()
		end
	end
	local t = now()
	local m = localMaps[mapName]
	if m then
		for key, e in pairs(m) do
			if e.expireAt < t then
				m[key] = nil
			elseif not seen[key] then
				table.insert(entries, { key = key, value = e.value, sortKey = e.sortKey })
			end
		end
		if next(m) == nil then
			localMaps[mapName] = nil
		end
	end
	table.sort(entries, function(a, b)
		local ka, kb = a.sortKey or 0, b.sortKey or 0
		if asc then
			return ka < kb
		end
		return ka > kb
	end)
	local out = {}
	for i = 1, math.min(count, #entries) do
		out[i] = entries[i]
	end
	return out
end

-- ── Priority queue ──

function Memory.QueueAdd(queueName: string, value: any, ttl: number, priority: number?): boolean
	ensureProbe()
	if not fallback then
		local ok = pcall(function()
			MemoryStoreService:GetQueue(queueName):AddAsync(value, ttl, priority or 0)
		end)
		if ok then
			return true
		end
		useFallback()
	end
	local q = localQueues[queueName]
	if not q then
		q = {}
		localQueues[queueName] = q
	end
	queueSeq += 1
	table.insert(q, { id = queueSeq, value = value, priority = priority or 0, expireAt = now() + ttl })
	return true
end

-- Read up to `count` items (highest priority first). Returns (values, readId);
-- pass readId to QueueRemove to delete the read items. Items this server added
-- during a fallback (still within their TTL) are returned first, before the real
-- queue is read.
function Memory.QueueRead(queueName: string, count: number): ({ any }, string?)
	ensureProbe()
	local live = liveQueue(queueName)
	if not fallback and #live == 0 then
		local ok, items, id = pcall(function()
			return MemoryStoreService:GetQueue(queueName):ReadAsync(count, false, 0)
		end)
		if ok then
			return items or {}, id
		end
		useFallback()
	end
	table.sort(live, function(a, b)
		if a.priority ~= b.priority then
			return a.priority > b.priority
		end
		return a.id < b.id
	end)
	local values: { any } = {}
	local ids: { string } = {}
	for i = 1, math.min(count, #live) do
		table.insert(values, live[i].value)
		table.insert(ids, tostring(live[i].id))
	end
	queueSeq += 1
	local readId = `read_{queueSeq}`
	readBatches[readId] = ids
	return values, readId
end

function Memory.QueueRemove(queueName: string, readId: string): boolean
	ensureProbe()
	-- A readId from a fallback read is removed locally, even after the real store is back.
	if not fallback and readBatches[readId] == nil then
		local ok = pcall(function()
			MemoryStoreService:GetQueue(queueName):RemoveAsync(readId)
		end)
		if ok then
			return true
		end
		useFallback()
	end
	local ids = readBatches[readId]
	if not ids then
		return false
	end
	local idSet: { [string]: boolean } = {}
	for _, id in ipairs(ids) do
		idSet[id] = true
	end
	local q = localQueues[queueName]
	if q then
		for i = #q, 1, -1 do
			if idSet[tostring(q[i].id)] then
				table.remove(q, i)
			end
		end
	end
	readBatches[readId] = nil
	return true
end

-- Pure API: nothing to set up (the availability probe runs on the first call,
-- and again on the first call 60 s after a failure; it may yield). Registered so
-- Features / IsEnabled know it.
Lifecycle.Define(Memory, {
	Name = "Memory",
	Needs = {},
})

return Memory
