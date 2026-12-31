local Gaxia = require(game:GetService("ReplicatedStorage").__GaxPkgs)

local failed: { string } = {}
local function check(ok: boolean, what: string)
	if not ok then
		table.insert(failed, what)
	end
end

local RunService = game:GetService("RunService")
local Skin = Gaxia.Skin

local function part(at: Vector3, transparency: number?): Part
	local p = Instance.new("Part")
	p.Anchored, p.Position, p.Transparency = true, at, transparency or 0
	p.Parent = workspace
	return p
end
local function model(texture: string): Part
	local m = part(Vector3.new(0, 5, 0))
	local decal = Instance.new("Decal")
	decal.Texture = texture
	decal.Parent = m
	return m
end

local floor, step = part(Vector3.zero), part(Vector3.zero, 0.25)
local told: { boolean } = {}
local undo = Skin.Cover(model("rbxassetid://123"), { floor, step }, function(loaded: boolean)
	table.insert(told, loaded)
end)
check(floor.Transparency == 0, "the stand-in vanished before the model had loaded")
task.wait(1)
check(floor.Transparency == 1 and step.Transparency == 1 and floor.CanCollide, "the stand-ins still show, or lost their collision")
check(#told == 1 and told[1], "onDone was not told of a success")
undo()
check(floor.Transparency == 0 and step.Transparency == 0.25, "undo did not bring the stand-ins back")

local kept = part(Vector3.zero)
Skin.Cover(model("rbxassetid://0"), { kept }, function(loaded: boolean)
	table.insert(told, loaded)
end)
task.wait(1)
check(kept.Transparency == 0, "a stand-in vanished although the model failed to load")
check(#told == 2 and not told[2], "onDone was not told of a failure")

local early = part(Vector3.zero)
Skin.Cover(model("rbxassetid://123"), { early })()
task.wait(1)
check(early.Transparency == 0, "undo before the end of loading was ignored")

-- two models over one part, and a part named twice
local shared = part(Vector3.zero, 0.5)
local undoA = Skin.Cover(model("rbxassetid://123"), { shared, shared })
local undoB = Skin.Cover(model("rbxassetid://123"), { shared })
task.wait(1)
undoA()
undoA()
check(shared.Transparency == 1, "undoing one model shows a part that another still covers")
undoB()
check(shared.Transparency == 0.5, `after both undos the part is at {shared.Transparency}`)

-- no model, no hidden part: destroyed while loading, and later
for _, wait_ in { 0, 1 } do
	local floor2, over = part(Vector3.zero), model("rbxassetid://123")
	Skin.Cover(over, { floor2 })
	task.wait(wait_)
	over:Destroy()
	task.wait(1)
	check(floor2.Transparency == 0, `the model was destroyed after {wait_} s and its floor is invisible`)
end

-- the server's value comes back (streaming): the part stays hidden, and undo gives the newest one
local streamed = part(Vector3.zero)
local undoStreamed = Skin.Cover(model("rbxassetid://123"), { streamed })
task.wait(1)
streamed.Transparency = 0.3
task.wait()
check(streamed.Transparency == 1, "a part whose transparency was set again shows")
undoStreamed()
task.wait()
check(streamed.Transparency == 0.3, `undo gave {streamed.Transparency}, not 0.3`)

-- Follow
local lift, cab = part(Vector3.zero), part(Vector3.new(0, 3, 0))
local stop = Skin.Follow(cab, lift)
lift.CFrame = CFrame.new(10, 0, 0) * CFrame.Angles(0, math.rad(90), 0)
RunService.RenderStepped:Wait()
task.wait()
check((cab.Position - Vector3.new(10, 3, 0)).Magnitude < 1e-3, `the model is at {cab.Position}`)
check(math.abs(cab.CFrame.LookVector:Dot(lift.CFrame.LookVector) - 1) < 1e-3, "the model does not turn with the part")
stop()
lift.Position = Vector3.new(20, 0, 0)
RunService.RenderStepped:Wait()
task.wait()
check(cab.Position.X < 11, "it still follows after stop")

local group = Instance.new("Model")
local piece = part(Vector3.new(1, 1, 1))
piece.Parent = group
group.PrimaryPart = piece
group.Parent = workspace
Skin.Follow(group, lift, CFrame.new(0, 7, 0))
RunService.RenderStepped:Wait()
task.wait()
check((group:GetPivot().Position - Vector3.new(20, 7, 0)).Magnitude < 1e-3, "a Model with its own offset does not follow")
-- streamed out and back in: the same part returns
lift.Parent = nil
RunService.RenderStepped:Wait()
task.wait()
lift.Position = Vector3.new(50, 0, 0)
lift.Parent = workspace
RunService.RenderStepped:Wait()
task.wait()
check(math.abs(group:GetPivot().Position.X - 50) < 1e-3, "it does not follow a part that streamed out and back")
lift:Destroy()
RunService.RenderStepped:Wait()
task.wait()
check(group.Parent == workspace, "a removed part took the model with it")

print(if #failed == 0 then "[SkinTest] ok" else "[SkinTest] FAIL: " .. table.concat(failed, " | "))
