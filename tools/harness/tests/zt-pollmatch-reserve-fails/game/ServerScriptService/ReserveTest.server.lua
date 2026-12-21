local GaxiaServer = require(game:GetService("ServerStorage").__GaxPkgs_Server)
local Party, Memory, Teleport = GaxiaServer.Party, GaxiaServer.Memory, GaxiaServer.Teleport

local failed: { string } = {}
local function check(ok: boolean, what: string)
	if not ok then
		table.insert(failed, what)
	end
end

local a = Party.Create({ UserId = 1, Name = "Ana" } :: any) :: string
local b = Party.Create({ UserId = 2, Name = "Ben" } :: any) :: string
Party.QueueForMatch(a, "v", 1)
Party.QueueForMatch(b, "v", 1)
local found = 0
Party.OnMatchFound:Connect(function()
	found += 1
end)

local realReserve = Teleport.ReserveServer
Teleport.ReserveServer = function()
	return nil, nil, "HTTP 500 (Internal Server Error)" -- what the wrapper returns when Roblox fails
end
local first = Party.PollMatch("v", 2)
Teleport.ReserveServer = realReserve
task.wait()
check(first == nil and found == 0, "a match without a reserved server was returned")
check(
	#Memory.MapRange("mm2_v", 50, true) == 2,
	"the parties left the pool although no server was reserved"
)

check(
	Party.PollMatch("v", 2) == nil,
	"parties whose server could not be reserved were taken again at once"
)
task.wait(11) -- they wait 10 s, so other parties can match meanwhile
local second = Party.PollMatch("v", 2)
check(
	second ~= nil and typeof(second.accessCode) == "string" and #second.parties == 2,
	"the parties were not matched once ReserveServer worked"
)
check(#Memory.MapRange("mm2_v", 50, true) == 0, "the matched parties stayed in the pool")

-- One group always fails to reserve (a wrong place id): the parties after it still match.
local function queueAt(mode: string, id: string, placeId: number, order: number)
	Memory.MapSet(
		`mm2_{mode}`,
		`s:{id}`,
		{ partyId = id, jobId = "s", memberIds = { order }, size = 1, placeId = placeId },
		120,
		order
	)
end
queueAt("w", "A", 999, 1)
queueAt("w", "B", 999, 2)
queueAt("w", "C", 1, 3)
queueAt("w", "D", 1, 4)
Teleport.ReserveServer = function(placeId: number)
	if placeId == 999 then
		return nil, nil, "Invalid place id"
	end
	return realReserve(placeId)
end
local matchedCD = false
for _ = 1, 3 do
	local m = Party.PollMatch("w", 2)
	if m and m.parties[1].partyId == "C" and m.parties[2].partyId == "D" then
		matchedCD = true
	end
end
Teleport.ReserveServer = realReserve
check(matchedCD, "a group that cannot reserve a server blocks every other party in the pool")

-- A player joins party E while the server is being reserved (it takes time).
local e = Party.Create({ UserId = 5, Name = "Eve" } :: any) :: string
local f = Party.Create({ UserId = 6, Name = "Fay" } :: any) :: string
Party.QueueForMatch(e, "x", 1)
Party.QueueForMatch(f, "x", 1)
Teleport.ReserveServer = function(placeId: number)
	Party.Join({ UserId = 7, Name = "Gil" } :: any, e)
	Party.QueueForMatch(e, "x", 1)
	return realReserve(placeId)
end
local grown = Party.PollMatch("x", 2)
Teleport.ReserveServer = realReserve
local players = 0
for _, entry in (if grown then grown.parties else {}) do
	players += if entry.partyId == e then #Party.GetMembers(e) else #entry.memberIds
end
check(
	grown == nil or players == 2,
	`a party that grew while the server was reserved was matched: {players} players for 2`
)
local still = Memory.MapGet("mm2_x", `{game.JobId}:{e}`)
check(still ~= nil and #still.memberIds == 2, "the party that grew left the queue")

print(if #failed == 0 then "[Reserve] ok" else "[Reserve] FAIL: " .. table.concat(failed, " | "))
