local CollectionService = game:GetService("CollectionService")
local Gaxia = require(game:GetService("ReplicatedStorage").__GaxPkgs)
local GaxiaServer = require(game:GetService("ServerStorage").__GaxPkgs_Server)
local Guard, Serializer, Promise, AI = Gaxia.Guard, Gaxia.Serializer, Gaxia.Promise, GaxiaServer.AI

local failed: { string } = {}
local function check(ok: boolean, what: string)
	if not ok then
		table.insert(failed, what)
	end
end

-- ── Guard.array ──
local isNames = Guard.array(Guard.string)
check((isNames({})), "Guard.array: an empty table is an array")
check((isNames({ "a", "b" })), "Guard.array: a list is an array")
check(not isNames({ "a", admin = 5 }), "Guard.array accepts a string key")
check(not isNames({ [1] = "a", [3] = 5 }), "Guard.array accepts a value after a gap")
check(not isNames({ [0] = 5 }), "Guard.array accepts key 0")
check(not isNames({ [1.5] = 5 }), "Guard.array accepts a fractional key")
check(not isNames({ "a", 5 }), "Guard.array accepts a wrong element")

-- ── Serializer / State.SetTable ──
local function roundTrip(value: any): any
	return Serializer.Decode(Serializer.Encode(value))
end
local byUser = roundTrip({ [123456789] = { wins = 3 }, [42] = { wins = 1 } })
check(
	byUser[123456789] ~= nil and byUser[123456789].wins == 3 and byUser[42].wins == 1,
	"Serializer loses UserId keys"
)
local mixed = roundTrip({ "first", "second", owner = "Ann" })
check(
	mixed[1] == "first" and mixed[2] == "second" and mixed.owner == "Ann",
	"Serializer loses part of a mixed table"
)
local gapped = roundTrip({ [1] = "a", [3] = "c" })
check(
	gapped[1] == "a" and gapped[2] == nil and gapped[3] == "c",
	"Serializer loses a value after a gap"
)
local plain = Serializer.Encode({ list = { 1, 2, 3 }, name = "x", at = Vector3.new(1, 2, 3) })
check(
	not string.find(plain, "Map", 1, true),
	"Serializer changes the format of plain lists and dictionaries"
)
-- JSON cannot hold these keys: only that entry may go.
local odd = roundTrip({ [Enum.Material.Wood] = 5, [math.huge] = 6, [42] = 1, x = 2 } :: any)
check(odd[42] == 1 and odd.x == 2, "Serializer loses good entries next to an unsupported key")
local tagged = roundTrip({ __t = "Map", name = "Lava" })
check(
	tagged.__t == "Map" and tagged.name == "Lava",
	"Serializer mistakes a table's own __t for its tag"
)
local state = Gaxia.State.Create("FixesState")
state:SetTable("scores", { [99] = Vector3.new(1, 2, 3) })
local scores = state:GetTable("scores")
check(scores[99] == Vector3.new(1, 2, 3), "State.SetTable loses a UserId key")

-- ── Promise.retry ──
local function throwsTwice(): (() -> string, () -> number)
	local calls = 0
	return function()
		calls += 1
		if calls < 3 then
			error("not yet")
		end
		return "done"
	end, function()
		return calls
	end
end
for name, start in
	{
		retry = function(f: any): any
			return (Promise :: any).retry(f, 5)
		end,
		retryWithDelay = function(f: any): any
			return (Promise :: any).retryWithDelay(f, 5, 0.05)
		end,
	} :: { [string]: (any) -> any }
do
	local work, calls = throwsTwice()
	local ran, promise = pcall(start, work)
	check(ran, `Promise.{name}: the callback's error reaches the caller`)
	if ran then
		local ok, value = promise:await()
		check(
			ok and value == "done" and calls() == 3,
			`Promise.{name}: {calls()} calls, expected 3`
		)
	end
end
local ran, rejected = pcall((Promise :: any).retry, function()
	error("always")
end, 2)
check(
	ran and rejected:await() == false,
	"Promise.retry: a callback that always throws does not reject"
)

-- ── Component ──
local Refused = (Gaxia.Component :: any).new({
	Tag = "FixesRefused",
	Ancestors = { workspace },
	Extensions = {
		{
			ShouldConstruct = function()
				return false
			end,
		},
	},
})
local part = Instance.new("Part")
part.Parent = workspace
CollectionService:AddTag(part, "FixesRefused")
task.wait(0.5)
local locked: boolean? = nil
for key, value in pairs(Refused) do
	if tostring(key) == "Symbol(LockConstruct)" then
		locked = value[part] ~= nil
	end
end
check(locked ~= nil, "Component: the construct lock was not found (test needs an update)")
check(locked ~= true, "Component keeps an instance that ShouldConstruct refused")

-- ── AI.MoveTo ──
-- Humanoid.MoveToFinished gives false after Roblox's 8 s timeout.
local walked = 0
local humanoid = {
	MoveTo = function()
		walked += 1
	end,
	MoveToFinished = {
		Wait = function()
			task.wait(0.1)
			return false
		end,
	},
}
local npc: any = {
	PrimaryPart = { Position = Vector3.zero },
	FindFirstChildWhichIsA = function()
		return humanoid
	end,
}
AI.ComputePath = function(_from: Vector3, to: Vector3)
	local waypoints = {}
	for i = 0, 4 do
		table.insert(waypoints, { Position = to * (i / 4), Action = Enum.PathWaypointAction.Walk })
	end
	return waypoints :: any, "Success"
end
local reached = 0
AI.OnReached:Connect(function()
	reached += 1
end)
-- Slow but walking: Roblox's timeout passes, and the model got closer each time.
local slowRoot = { Position = Vector3.zero }
local slowGoal, slowWaits = Vector3.zero, 0
local slowHumanoid = {
	MoveTo = function(_self: any, position: Vector3)
		slowGoal = position
	end,
	MoveToFinished = {
		Wait = function()
			task.wait(0.05)
			slowWaits += 1
			local left = slowGoal - slowRoot.Position
			slowRoot.Position += if left.Magnitude > 10 then left.Unit * 10 else left
			return left.Magnitude <= 10
		end,
	},
}
local slow: any = {
	PrimaryPart = slowRoot,
	FindFirstChildWhichIsA = function()
		return slowHumanoid
	end,
}
check(
	AI.MoveTo(slow, Vector3.new(100, 0, 0)) == true and reached == 1,
	"AI.MoveTo gives up on a slow model that is still walking"
)
check(slowWaits > 4, "the slow model never timed out (test needs an update)")
reached = 0

local arrived = AI.MoveTo(npc, Vector3.new(50, 0, 0))
task.wait(0.1)
check(arrived == false and reached == 0, "AI.MoveTo says a stuck model arrived")
check(walked == 1, `AI.MoveTo walks on after it got stuck ({walked} waypoints)`)
check(not AI.IsMoving(npc), "AI.IsMoving stays true for a stuck model")

print(if #failed == 0 then "[Fixes] ok" else "[Fixes] FAIL: " .. table.concat(failed, " | "))
