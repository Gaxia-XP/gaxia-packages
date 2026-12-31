--!strict
-- ─────────────────────────────────────────────────────────────
-- RoleQueue.lua
-- Location: ReplicatedStorage/__GaxPkgs/Shared/RoleQueue
-- Purpose : Fair turns for a special role (the seeker, the boss, the driver): nobody gets a
--           second turn before everybody in the queue had one. Leaving and coming back
--           gives no second turn. Bots or other stand-ins fill only the places left over.
--           Pure bookkeeping: no services, no connections. The game decides on the server.
--
-- Access  : Gaxia.RoleQueue
--   local queue = Gaxia.RoleQueue.new({ Needed = 1 })
--   queue:Add(player) ; queue:Remove(player)
--   local seekers = queue:Pick() -- once per round
-- ─────────────────────────────────────────────────────────────

export type Options<T> = {
	Needed: (number | (() -> number))?, -- how many get the role each time (default 1); a function is asked at every Pick
	-- (missing, chosen) the places no member of the queue takes, for example bots. Default: they stay empty.
	Fill: ((missing: number, chosen: { T }) -> { T })?,
	-- One member alone in the queue gets the role every Nth Pick. Default 2 with Fill, so that they
	-- play the other side too; 1 without Fill, since nobody else could take the role.
	SoloEvery: number?,
	-- What stays the same when a member leaves and comes back. Default: UserId of a Player, else the member itself.
	Key: ((member: T) -> any)?,
}

export type RoleQueue<T> = {
	Add: (self: RoleQueue<T>, member: T) -> (),
	Remove: (self: RoleQueue<T>, member: T) -> (),
	Pick: (self: RoleQueue<T>) -> { T },
	Preview: (self: RoleQueue<T>) -> { T },
	GetMembers: (self: RoleQueue<T>) -> { T },
}

type State = { members: { any }, hadTurn: { [any]: boolean }, soloPicks: number }

local function defaultKey(member: any): any
	if typeof(member) == "Instance" then
		local instance : Instance = member
		if instance:IsA("Player") then
			return instance.UserId
		end
	end
	return member
end

-- Takes `needed` members off the front of those without a turn; when they run out, a new cycle
-- starts and everybody who is not chosen yet may be next. Changes `state`.
local function take(state: State, needed: number, soloEvery: number, key: (any) -> any): { any }
	local chosen : { any } = {}
	local members = state.members
	if #members == 1 then
		state.soloPicks += 1
		if needed > 0 and state.soloPicks % soloEvery == 0 then
			chosen[1] = members[1]
			state.hadTurn[key(members[1])] = true -- whoever joins now is next
		end
		return chosen
	end
	state.soloPicks = 0
	for _ = 1, math.min(needed, #members) do
		local at : number? = nil
		for index, member in members do
			if not state.hadTurn[key(member)] then
				at = index
				break
			end
		end
		if at == nil then
			table.clear(state.hadTurn)
			for index, member in members do
				if not table.find(chosen, member) then
					at = index
					break
				end
			end
		end
		local member = table.remove(members, at :: number)
		table.insert(members, member)
		table.insert(chosen, member)
		state.hadTurn[key(member)] = true
	end
	return chosen
end

local RoleQueue = {}

-- A new, empty queue. Make one per role.
function RoleQueue.new<T>(options: Options<T>?): RoleQueue<T>
	local o : Options<T> = options or {}
	local fill = o.Fill
	local key : (any) -> any = o.Key or defaultKey
	local soloEvery = math.max(1, o.SoloEvery or (if fill then 2 else 1))
	local state : State = { members = {}, hadTurn = {}, soloPicks = 0 }

	local function needed(): number
		local value = o.Needed
		local count = if type(value) == "function" then value() else (value or 1) :: number
		return math.max(0, math.floor(count))
	end

	local self = {}

	-- Somebody new gets a random place among those still waiting for a turn. Whoever had a turn,
	-- left and came back goes to the end.
	function self.Add(_self: any, member: T): ()
		if table.find(state.members, member) then
			return
		end
		if state.hadTurn[key(member)] then
			table.insert(state.members, member)
			return
		end
		local waiting = 0
		for _, other in state.members do
			if state.hadTurn[key(other)] then
				break -- members who had a turn stand behind all who wait
			end
			waiting += 1
		end
		table.insert(state.members, math.random(1, waiting + 1), member)
	end

	function self.Remove(_self: any, member: T): ()
		local at = table.find(state.members, member)
		if at then
			table.remove(state.members, at)
		end
	end

	-- Chooses who gets the role now and counts it as their turn. Call it once per round. Fill's
	-- stand-ins come after the members of the queue.
	function self.Pick(_self: any): { T }
		local count = needed()
		local chosen : { T } = take(state, count, soloEvery, key)
		if fill and #chosen < count then
			for _, standIn in fill(count - #chosen, table.clone(chosen)) do
				if #chosen < count then
					table.insert(chosen, standIn)
				end
			end
		end
		return chosen
	end

	-- The members the next Pick would choose if nobody joins or leaves, for a "you are next" sign.
	-- Changes nothing; stand-ins are not in it.
	function self.Preview(_self: any): { T }
		local copy : State = { members = table.clone(state.members), hadTurn = table.clone(state.hadTurn), soloPicks = state.soloPicks }
		return take(copy, needed(), soloEvery, key)
	end

	-- Everybody in the queue, the next one first.
	function self.GetMembers(_self: any): { T }
		return table.clone(state.members)
	end

	return (self :: any) :: RoleQueue<T>
end

return RoleQueue
