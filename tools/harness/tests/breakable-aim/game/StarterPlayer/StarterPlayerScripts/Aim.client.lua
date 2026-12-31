local Gaxia = require(game:GetService("ReplicatedStorage").__GaxPkgs)
local player = game:GetService("Players").LocalPlayer
local failed: { string } = {}
local function check(ok: boolean, what: string)
	if not ok then
		table.insert(failed, what)
	end
end
local character = player.Character or player.CharacterAdded:Wait()
local root = character:WaitForChild("HumanoidRootPart") :: BasePart
root.CFrame = CFrame.new(0, 3, 0)

local folder = Instance.new("Folder")
folder.Parent = workspace
local function part(name: string, position: Vector3, home: Vector3, loose: boolean): Part
	local p = Instance.new("Part")
	p.Name = name
	p.CFrame = CFrame.new(position)
	p:SetAttribute("Home", CFrame.new(home))
	p:SetAttribute("Loose", loose)
	p.Parent = folder
	return p
end
local near = part("near", Vector3.new(0, 3, -5), Vector3.new(0, 4, -5), true)
local mid = part("mid", Vector3.new(6, 3, -5), Vector3.new(6, 3, -5), true)
part("far", Vector3.new(0, 3, -30), Vector3.new(0, 3, -30), true)
part("drifted", Vector3.new(2, 3, 0), Vector3.new(2, 20, 0), true)
part("standing", Vector3.new(1, 3, 0), Vector3.new(1, 3, 0), false)

local aim = Gaxia.Breakable.StartAim({ Folder = folder, OnPick = function() end, MaxOutlines = 3 })
local function outlined(): number
	local count = 0
	for _, thing in player.PlayerGui:GetChildren() do
		if thing:IsA("Highlight") and thing.Adornee then
			count += 1
		end
	end
	return count
end
task.wait(0.3)
check(#aim:GetInReach() == 0 and outlined() == 0, "aims before it is out")
aim:SetActive(true)
local found = aim:GetInReach()
check(#found == 2 and found[1] == near and found[2] == mid, `{#found} in reach`)
check(outlined() == 2, "outlines")
near:SetAttribute("Loose", false) -- repaired
task.wait(0.3)
check(#aim:GetInReach() == 1 and outlined() == 1, "a repaired part stays outlined")
near:SetAttribute("Loose", true)
task.wait(0.3)

-- The camera looks along -Z from above the player; the harness has no picture, so every point of the
-- screen is its middle.
local camera = workspace.CurrentCamera
camera.CFrame = CFrame.lookAt(Vector3.new(0, 3, 10), Vector3.new(0, 3, -10))
check(aim:Pick(Vector2.zero) == near, "straight at it")
camera.CFrame = CFrame.lookAt(Vector3.new(4, 3, 10), Vector3.new(4, 3, -10))
check(aim:Pick(Vector2.zero) == mid, "beside it, nearer to the other")
camera.CFrame = CFrame.lookAt(Vector3.new(0, 30, 10), Vector3.new(0, 30, -10))
check(aim:Pick(Vector2.zero) == nil, "far beside everything")
aim:SetActive(false)
check(outlined() == 0 and aim:Pick(Vector2.zero) == nil, "still aims when put away")
aim:Destroy()
check(player.PlayerGui:FindFirstChildWhichIsA("Highlight") == nil, "outlines are left")
print(if #failed == 0 then "[Aim] ok" else "[Aim] FAIL: " .. table.concat(failed, " | "))
