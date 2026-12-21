local GaxiaServer = require(game:GetService("ServerStorage").__GaxPkgs_Server)
local AI = GaxiaServer.AI

local function part(name: string, position: Vector3, parent: Instance): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Position = position
	p.Parent = parent
	return p
end
local npc = Instance.new("Model")
npc.Name = "Npc"
npc.PrimaryPart = part("HumanoidRootPart", Vector3.new(0, 0, 0), npc)
Instance.new("Humanoid").Parent = npc
npc.Parent = workspace
local target = part("Target", Vector3.new(100, 0, 0), workspace)

-- The harness has no navmesh and no physics: a straight route of 20 waypoints, each
-- taking 1 s, that also takes 0.2 s to compute.
local goals: { Vector3 } = {}
AI.ComputePath = function(from: Vector3, to: Vector3)
	table.insert(goals, to)
	task.wait(0.2)
	local waypoints = {}
	for i = 0, 20 do
		table.insert(waypoints, { Position = from:Lerp(to, i / 20), Action = Enum.PathWaypointAction.Walk })
	end
	return waypoints :: any, "Success"
end
local reached = 0
AI.OnReached:Connect(function()
	reached += 1
end)

local failed: { string } = {}
local function check(ok: boolean, what: string)
	if not ok then
		table.insert(failed, what)
	end
end

local stop = AI.Follow(npc, target, { Interval = 0.5, StopDistance = 6 })
for i = 1, 10 do
	task.wait(0.5)
	target.Position = Vector3.new(100, 0, i * 10)
end
task.wait(1.5)
check(#goals >= 6, `{#goals} paths in 6 s while the target moved`)
check(goals[#goals] == target.Position, "the last path does not lead to the target")

-- A target that stands still needs no new path.
local before = #goals
task.wait(3)
check(#goals == before, `{#goals - before} new paths to a target that did not move`)

target.Position = Vector3.new(3, 0, 0)
task.wait(1)
check(not AI.IsMoving(npc), "still walking inside StopDistance")
check(reached == 1, `OnReached fired {reached} times, expected 1`)

target.Position = Vector3.new(100, 0, 0)
repeat
	local n = #goals
	task.wait()
until #goals > n -- a path is being computed now
stop()
task.wait(1)
check(not AI.IsMoving(npc), "walks on after stop()")
-- Another command's walk is not Follow's: in range, Follow leaves it alone.
target.Position = Vector3.new(3, 0, 0)
local reachedBefore = reached
stop = AI.Follow(npc, target, { Interval = 0.5, StopDistance = 6 })
task.wait(1)
local arrived: boolean? = nil
task.spawn(function()
	arrived = AI.MoveTo(npc, Vector3.new(0, 0, 50))
end)
task.wait(5)
check(AI.IsMoving(npc) and reached == reachedBefore, "Follow stopped another command's walk")
task.wait(20)
check(arrived == true, "the other command did not arrive")
stop()
print(if #failed == 0 then "[Follow] ok" else "[Follow] FAIL: " .. table.concat(failed, " | "))
