--!strict
-- ─────────────────────────────────────────────────────────────
-- Round.lua
-- Location: ReplicatedStorage/__GaxPkgs/Shared/Round
-- Purpose : Client views of the server's rounds (GaxiaServer.Round): phase, wave, time left, players.
--
-- Access  : Gaxia.Round  (client)
--   local view = Gaxia.Round.Watch("Plot_3")
--   print(view:Get().phase, view:TimeLeft())
--
-- Each round is the Gaxia.State container "Round_<name>" in ReplicatedStorage.GaxiaState,
-- written by the server only at boundaries. EndsAt is the server time the phase ends
-- (0 = no limit); while Frozen (a Studio debug freeze) it is the seconds left (-1 = no limit). On the server, Watch returns nil and Mine is empty.
-- The body never waits (it runs inside the Gaxia loader's __index); only Watch does.
-- ─────────────────────────────────────────────────────────────
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Players           = game:GetService("Players")
local RunService        = game:GetService("RunService")

local Signal = require(script.Parent.Signal)

-- ── Types ──

-- A round as the client sees it.
export type RoundState = {
	phase: string,
	wave: number,
	endsAt: number?, -- workspace:GetServerTimeNow() when the phase's time runs out; nil = no limit or frozen
	frozen: boolean,
	players: { number }, -- UserIds, in join order
}

-- A read-only view of one round. When the round ends, Ended fires once and the view is dead.
export type View = {
	name: string,
	Get: (self: View) -> RoundState,
	-- seconds left in the phase (from EndsAt and the server clock); while frozen, the frozen
	-- time left (the same as the server's round:TimeLeft()); math.huge when there is no limit
	TimeLeft: (self: View) -> number,
	-- (state) once per boundary: phase, wave, time limit, players or freeze changed
	Changed: Signal.Signal<RoundState>,
	-- (result) once, when the round ends ("ended" when End was given no result)
	Ended: Signal.Signal<string>,
}

local Round = {}

-- (name) when a round appears on the server, also when a name is used again after its round ended
Round.Added = Signal.new() :: Signal.Signal<string>

-- ── Constants ──
local IS_CLIENT = RunService:IsClient()
local PREFIX = "Round_"
local WATCH_TIMEOUT = 10 -- seconds Watch waits for a round that does not exist yet

-- ── State ──
local container: Folder? = nil -- ReplicatedStorage.GaxiaState, once it exists
local views: { [Folder]: View } = {}
local arrived = Signal.new() :: Signal.Signal<Folder> -- a Round_* container appeared

-- ── Helpers ──

local function isRound(child: Instance): boolean
	return child:IsA("Folder") and string.sub(child.Name, 1, #PREFIX) == PREFIX
end

-- True once the server wrote the round's Result.
local function hasResult(folder: Folder): boolean
	local result = folder:GetAttribute("Result")
	return typeof(result) == "string" and result ~= ""
end

local function readState(folder: Folder): RoundState
	local phase = folder:GetAttribute("Phase")
	local wave = folder:GetAttribute("Wave")
	local endsAt = folder:GetAttribute("EndsAt")
	local frozen = folder:GetAttribute("Frozen") == true
	local list = folder:GetAttribute("Players")
	local players: { number } = {}
	if typeof(list) == "string" then
		for id in string.gmatch(list, "[^,]+") do
			local userId = tonumber(id)
			if userId ~= nil then
				table.insert(players, userId)
			end
		end
	end
	return {
		phase = if typeof(phase) == "string" then phase else "",
		wave = if typeof(wave) == "number" then wave else 1,
		endsAt = if not frozen and typeof(endsAt) == "number" and endsAt > 0 then endsAt else nil,
		frozen = frozen,
		players = players,
	}
end

local function keyOf(state: RoundState): string
	return `{state.phase}|{state.wave}|{state.endsAt}|{state.frozen}|{table.concat(state.players, ",")}`
end

-- The view of a round container (one per container).
local function viewFor(folder: Folder): View
	local existing = views[folder]
	if existing ~= nil then
		return existing
	end
	local changed = Signal.new() :: Signal.Signal<RoundState>
	local ended = Signal.new() :: Signal.Signal<string>
	local view: View = {
		name = string.sub(folder.Name, #PREFIX + 1),
		Get = function(_self: View): RoundState
			return readState(folder)
		end,
		TimeLeft = function(_self: View): number
			if folder:GetAttribute("Frozen") == true then
				-- frozen: EndsAt holds the seconds left (-1 = no limit)
				local left = folder:GetAttribute("EndsAt")
				return if typeof(left) == "number" and left >= 0 then left else math.huge
			end
			local endsAt = readState(folder).endsAt
			if endsAt == nil then
				return math.huge
			end
			return math.max(0, endsAt - workspace:GetServerTimeNow())
		end,
		Changed = changed,
		Ended = ended,
	}
	views[folder] = view

	local last = keyOf(readState(folder))
	local dead = false
	local pending = false
	local connections: { RBXScriptConnection } = {}
	local function finish(result: string): ()
		if dead then
			return
		end
		dead = true
		for _, connection in connections do
			connection:Disconnect()
		end
		if views[folder] == view then
			views[folder] = nil
		end
		ended:Fire(result)
	end
	-- The server writes several keys at one boundary: one Changed for all of them.
	local function flush(): ()
		pending = false
		if dead then
			return
		end
		if hasResult(folder) then
			finish(folder:GetAttribute("Result") :: string)
			return
		end
		local state = readState(folder)
		local key = keyOf(state)
		if key ~= last then
			last = key
			changed:Fire(state)
		end
	end
	table.insert(connections, folder.AttributeChanged:Connect(function()
		if not pending then
			pending = true
			task.defer(flush)
		end
	end))
	-- The container is removed about 2 s after the end (Result "" never shows as a change).
	table.insert(connections, folder.AncestryChanged:Connect(function()
		if folder.Parent == nil then
			local result = folder:GetAttribute("Result")
			finish(if typeof(result) == "string" then result else "")
		end
	end))
	return view
end

-- The live container of the round `name`, or nil.
local function liveFolder(name: string): Folder?
	local root = container
	local child = if root ~= nil then root:FindFirstChild(PREFIX .. name) else nil
	if child ~= nil and child:IsA("Folder") and not hasResult(child) then
		return child
	end
	return nil
end

local function onChild(child: Instance): ()
	if isRound(child) then
		local folder = child :: Folder
		arrived:Fire(folder)
		Round.Added:Fire(string.sub(folder.Name, #PREFIX + 1))
	end
end

local function hook(root: Folder): ()
	container = root
	root.ChildAdded:Connect(onChild)
end

-- Watches GaxiaState for round containers without waiting: the server may create it later.
if IS_CLIENT then
	local existing = ReplicatedStorage:FindFirstChild("GaxiaState")
	if existing ~= nil and existing:IsA("Folder") then
		hook(existing)
	else
		local connection: RBXScriptConnection? = nil
		connection = ReplicatedStorage.ChildAdded:Connect(function(child: Instance)
			if container == nil and child.Name == "GaxiaState" and child:IsA("Folder") then
				if connection ~= nil then
					connection:Disconnect()
				end
				hook(child)
				for _, round in child:GetChildren() do
					onChild(round)
				end
			end
		end)
	end
end

-- ── Public API ──

-- The view of the round `name`. Waits up to 10 s for it to appear; nil when it does not
-- (and always nil on the server). Watching the same round twice returns the same view.
function Round.Watch(name: string): View?
	if not IS_CLIENT then
		return nil
	end
	local folder = liveFolder(name)
	if folder == nil then
		local thread = coroutine.running()
		local resumed = false
		local connection: Signal.Connection? = nil
		connection = arrived:Connect(function(child: Folder)
			if not resumed and child.Name == PREFIX .. name and not hasResult(child) then
				resumed = true
				if connection ~= nil then
					connection:Disconnect()
				end
				task.spawn(thread, child)
			end
		end)
		task.delay(WATCH_TIMEOUT, function()
			if not resumed then
				resumed = true
				if connection ~= nil then
					connection:Disconnect()
				end
				task.spawn(thread, nil)
			end
		end)
		folder = coroutine.yield()
	end
	return if folder ~= nil then viewFor(folder) else nil
end

-- Views of the live rounds whose players include the local player (empty on the server).
function Round.Mine(): { View }
	local out: { View } = {}
	local root = container
	if not IS_CLIENT or root == nil then
		return out
	end
	local userId = Players.LocalPlayer.UserId
	for _, child in root:GetChildren() do
		if isRound(child) and not hasResult(child :: Folder) then
			local folder = child :: Folder
			if table.find(readState(folder).players, userId) ~= nil then
				table.insert(out, viewFor(folder))
			end
		end
	end
	return out
end

return Round
