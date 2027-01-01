local Gaxia = require(game:GetService("ReplicatedStorage").__GaxPkgs)

local failed: { string } = {}
local function check(ok: boolean, what: string)
	if not ok then
		table.insert(failed, what)
	end
end

local CollectionService = game:GetService("CollectionService")
local RunService = game:GetService("RunService")
local SeeThrough = Gaxia.SeeThrough
local camera = workspace.CurrentCamera
camera.CameraType = Enum.CameraType.Scriptable
camera.CFrame = CFrame.lookAt(Vector3.new(0, 20, 30), Vector3.zero)

local function part(at: CFrame, size: Vector3, tagged: boolean, rule: string?): Part
	local p = Instance.new("Part")
	p.Anchored, p.CFrame, p.Size = true, at, size
	if rule then
		p:SetAttribute("SeeThrough", rule)
	end
	if tagged then
		CollectionService:AddTag(p, "SeeThrough")
	end
	p.Parent = workspace
	return p
end
local function wait_(frames: number)
	for _ = 1, frames do
		RunService.RenderStepped:Wait()
	end
	task.wait()
end

local WALL = Vector3.new(12, 9, 2)
local between = part(CFrame.new(0, 4, 5), WALL, true)
local beside = part(CFrame.new(30, 4, 5), WALL, true)
local behind = part(CFrame.new(0, 4, -6), WALL, true)
local plain = part(CFrame.new(0, 4, 5), WALL, false)

check(SeeThrough.IsBetween(between, camera.CFrame.Position, Vector3.zero), "IsBetween misses a wall in the way")
check(not SeeThrough.IsBetween(beside, camera.CFrame.Position, Vector3.zero), "IsBetween takes a wall beside")
check(not SeeThrough.IsBetween(behind, camera.CFrame.Position, Vector3.zero), "IsBetween takes a wall behind")
local turned = part(CFrame.new(8, 4, 5) * CFrame.Angles(0, math.rad(90), 0), Vector3.new(2, 9, 30), false)
check(SeeThrough.IsBetween(turned, camera.CFrame.Position, Vector3.zero), "IsBetween ignores the turn of a part")
check(not SeeThrough.IsBetween(between, Vector3.new(6.5, 4, 30), Vector3.new(6.5, 4, 0)), "a line just past the edge")
check(SeeThrough.IsBetween(between, Vector3.new(5.5, 4, 30), Vector3.new(5.5, 4, 0)), "a line just inside the edge")
check(not SeeThrough.IsBetween(between, Vector3.new(0, 4, 30), Vector3.new(0, 4, 7)), "a point just before the wall")
turned:Destroy()

local picture = Instance.new("Decal")
picture.Parent = between
local points = { Vector3.zero }
local stop = SeeThrough.Start({ Points = function() return points end, Transparency = 0.8 })
wait_(1)
local soon = between.LocalTransparencyModifier
check(soon > 0 and soon < 0.5, `it does not fade in over time: {soon}`)
wait_(90)
check(math.abs(between.LocalTransparencyModifier - 0.8) < 0.01, `the wall in the way is at {between.LocalTransparencyModifier}`)
check(math.abs(picture.LocalTransparencyModifier - 0.8) < 0.01, "the picture on the wall stays solid")
check(beside.LocalTransparencyModifier == 0 and behind.LocalTransparencyModifier == 0, "a wall that hides nothing faded")
check(plain.LocalTransparencyModifier == 0, "a part without the tag faded")

-- a part tagged later counts, one that loses the tag is put back
CollectionService:AddTag(plain, "SeeThrough")
CollectionService:RemoveTag(between, "SeeThrough")
wait_(90)
check(plain.LocalTransparencyModifier > 0.7, "a part tagged later does not fade")
check(picture.LocalTransparencyModifier == 0, "the picture stays faded")
check(between.LocalTransparencyModifier == 0, "a part without its tag stays faded")

-- any one point is enough
points = { Vector3.new(0, 0, 25), Vector3.zero }
wait_(90)
check(plain.LocalTransparencyModifier > 0.7, "one hidden point of two is not enough")
points = {}
wait_(90)
check(plain.LocalTransparencyModifier == 0, `no points: still at {plain.LocalTransparencyModifier}`)

-- "Under": what you stand on stays solid until all of you is below its top
local floor = part(CFrame.new(0, -4, 0), Vector3.new(20, 8, 40), true, "Under")
points = { Vector3.new(0, 1, 0), Vector3.new(0, -5, -15) }
wait_(90)
check(floor.LocalTransparencyModifier == 0, "the floor under a point faded")
points = { Vector3.new(0, -5, -10), Vector3.new(0, -5, -15) }
wait_(90)
check(floor.LocalTransparencyModifier > 0.7, "the floor above all points stays solid")

-- starting again replaces the first; its stop then does nothing
local stopSecond = SeeThrough.Start({ Points = function() return points end })
stop()
wait_(90)
check(math.abs(floor.LocalTransparencyModifier - 0.85) < 0.01, "an old stop ended the new one")
stopSecond()
check(floor.LocalTransparencyModifier == 0, "stop does not put parts back")

-- without Points it looks at the player's own character, and a player without one is no error
local stopDefault = SeeThrough.Start()
wait_(3)
stopDefault()

print(if #failed == 0 then "[SeeThroughTest] ok" else "[SeeThroughTest] FAIL: " .. table.concat(failed, " | "))
