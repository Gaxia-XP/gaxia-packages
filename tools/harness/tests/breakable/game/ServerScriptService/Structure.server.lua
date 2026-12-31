local GaxiaServer = require(game:GetService("ServerStorage").__GaxPkgs_Server)
local Breakable = GaxiaServer.Breakable
local Players = game:GetService("Players")

local failed: { string } = {}
local function check(ok: boolean, what: string)
	if not ok then
		table.insert(failed, what)
	end
end
local function part(name: string, position: Vector3, size: Vector3?, parent: Instance?): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Size = size or Vector3.new(4, 4, 4)
	p.CFrame = CFrame.new(position)
	p.Anchored = true
	p.Parent = parent or workspace
	return p
end
local floor = part("Floor", Vector3.new(0, -0.5, 0), Vector3.new(200, 1, 200))

-- An arch: two legs of three blocks, a beam of three on top.
--   t1 t2 t3
--   l3    r3
--   l2    r2
--   l1    r1
local function arch(folder: Folder): { [string]: Part }
	local p: { [string]: Part } = {}
	for level = 1, 3 do
		p[`l{level}`] = part(`l{level}`, Vector3.new(-4, level * 4 - 2, 0), nil, folder)
		p[`r{level}`] = part(`r{level}`, Vector3.new(4, level * 4 - 2, 0), nil, folder)
	end
	for index = 1, 3 do
		p[`t{index}`] = part(`t{index}`, Vector3.new(index * 4 - 8, 14, 0), nil, folder)
	end
	return p
end
local function list(p: { [string]: Part }): { BasePart }
	local parts: { BasePart } = {}
	for _, thing in p do
		table.insert(parts, thing)
	end
	return parts
end
local function looseNames(structure: any, p: { [string]: Part }): string
	local names: { string } = {}
	for name, thing in p do
		if structure:IsLoose(thing) then
			table.insert(names, name)
		end
	end
	table.sort(names)
	return table.concat(names, " ")
end
local function folder(): Folder
	local f = Instance.new("Folder")
	f.Name = "Arch"
	f.Parent = workspace
	return f
end

local f = folder()
local p = arch(f)
local built = Breakable.new(list(p), { Holders = { floor }, Strength = 20, Spread = 0, LooseSeconds = 3, LooseGroup = "Default", Cooldown = 2 })
local fell: { string } = {}
local hits = 0
built.Loosened:Connect(function(thing, by)
	table.insert(fell, thing.Name .. (if by then ":" .. by.Name else ""))
end)
built.Hit:Connect(function()
	hits += 1
end)
local standing, all = built:Count()
check(standing == 9 and all == 9 and looseNames(built, p) == "", "everything stands at first")
check(not p.t2.Anchored and floor.Anchored, "the parts must be free, the floor anchored")
check(p.l2:GetAttribute("Home") == p.l2.CFrame and p.l2:GetAttribute("Loose") == false, "attributes")

-- Too weak: a hit, but nothing breaks. Then one leg goes: the beam still hangs on the other.
check(built:HitPart(p.l2, 19) == 0 and hits == 1, "a weak hit broke something")
check(built:HitPart(p.l2, 0 / 0) == 0, "NaN broke something")
check(built:HitPart(p.l2, 25) == 1, "one block out of the left leg")
check(looseNames(built, p) == "l2", `loose: {looseNames(built, p)}`)
check(built:HitPart(p.l2, 100) == 0, "a loose part was hit again")
-- The other leg too: the whole top has nothing left under it.
check(built:HitPart(p.r1, 25) == 7, "what nothing holds must fall")
check(looseNames(built, p) == "l2 l3 r1 r2 r3 t1 t2 t3", `loose: {looseNames(built, p)}`)
check(#fell == 8, `Loosened fired {#fell} times`)
check(p.t2:GetAttribute("Loose") == true and built:Count() == 1, "marked loose")

-- Repairs: only next to something that stands.
local function repair(name: string): string
	local ok, reason = built:Repair(p[name])
	return if ok then "ok" else tostring(reason)
end
check(repair("l1") == "NotLoose", "repaired a standing part")
check(repair("t2") == "NothingToHold", "a part in the air")
p.l2.CFrame = CFrame.new(-2, 1, 3) * CFrame.Angles(1, 1, 1)
p.l2.AssemblyLinearVelocity = Vector3.new(0, -30, 0)
check(repair("l2") == "ok" and p.l2.CFrame == p.l2:GetAttribute("Home") and p.l2.AssemblyLinearVelocity.Magnitude == 0, "put back in its place, at rest")
check(p.l2:GetAttribute("Loose") == false and built:Count() == 2, "stands again")
check(repair("l3") == "ok" and repair("t1") == "ok" and repair("r1") == "ok", "from the ground up")
check(looseNames(built, p) == "r2 r3 t2 t3", `after repairs: {looseNames(built, p)}`)
-- It is joined again: without its leg it falls again.
check(built:HitPart(p.l1, 25) == 4 and built:IsLoose(p.t1), "a repaired part is not joined")

-- Loose parts are removed; what still stands is not.
task.wait(4)
check(#f:GetChildren() == 1 and p.r1.Parent == f, `left: {#f:GetChildren()} parts`)
check(repair("t1") == "NotAPart", "repaired a part that is gone")

-- A part the game destroys: what stood on it falls.
built:Destroy()
f:ClearAllChildren()
p = arch(f)
built = Breakable.new(list(p), { Holders = { floor }, Strength = 20 })
p.l1:Destroy()
p.r1:Destroy()
task.wait(0.5)
check(looseNames(built, p) == "l2 l3 r2 r3 t1 t2 t3", "parts stay in the air when their support is destroyed")

-- Stop freezes; Destroy removes what is loose and lets go of the rest.
built:Destroy()
f:ClearAllChildren()
p = arch(f)
built = Breakable.new(list(p), { Holders = { floor }, Strength = function(thing: BasePart): number
	return if thing.Name == "t2" then 50 else 10
end, Spread = 0 })
check(built:HitPart(p.t2, 30) == 1 and built:IsLoose(p.t2), "between two parts the weaker one counts")
built:Stop()
check(p.l1.Anchored and p.t2.Anchored, "Stop must freeze everything")
check(built:HitPart(p.l1, 99) == 0 and select(2, built:Repair(p.t2)) == "Stopped", "goes on after Stop")
built:Destroy()
built:Destroy()
check(p.t2.Parent == nil and p.l1.Parent == f and p.l1.Anchored and p.l1:GetAttribute("Home") == nil, "after Destroy")
check(f:FindFirstChildWhichIsA("WeldConstraint", true) == nil, "joints are left")

-- A ball: nearest first, slowed down, the parts are free before it arrives.
f:ClearAllChildren()
local row: { BasePart } = {}
for index = 1, 3 do
	row[index] = part(`w{index}`, Vector3.new(index * 4, 2, 0), nil, f)
end
local ball = part("Ball", Vector3.new(-1, 2, 0), Vector3.new(4, 4, 4))
ball.Anchored = false
built = Breakable.new(row, { Holders = { floor }, Strength = 30, Spread = 0, Slow = 0.5 })
ball.AssemblyLinearVelocity = Vector3.new(20, 0, 0)
check(built:HitAhead(ball, 1 / 60) == 0 and ball.AssemblyLinearVelocity.X == 20, "a slow ball")
task.wait(0.2)
ball.AssemblyLinearVelocity = Vector3.new(-80, 0, 0)
check(built:HitAhead(ball, 1 / 60) == 0, "a ball that flies away")
ball.AssemblyLinearVelocity = Vector3.new(80, 0, 0)
check(built:HitAhead(ball, 1 / 60) == 1 and built:IsLoose(row[1]), "a fast ball")
check(math.abs(ball.AssemblyLinearVelocity.X - 65) < 1e-3, `slowed down to {ball.AssemblyLinearVelocity.X}`)
ball.CFrame = CFrame.new(-200, 2, 0)
ball.AssemblyLinearVelocity = Vector3.new(30000, 0, 0) -- 1000 studs in two steps: over everything
check(built:HitAhead(ball, 1 / 60) == 2, "a very fast ball jumps over the parts")
built:Destroy()
f:ClearAllChildren()

-- A part that holds covers a weak one behind it, on every frame, but not one beside it.
local front = part("front", Vector3.new(4, 2, 0), Vector3.new(1, 4, 4), f)
local rear = part("rear", Vector3.new(5.1, 2, 0), Vector3.new(1, 4, 4), f)
local beside = part("beside", Vector3.new(4, 2, 4.2), Vector3.new(1, 4, 4), f)
local rest = { { front, 200 }, { rear, 10 }, { beside, 10 } } :: { { any } }
built = Breakable.new({ front, rear, beside }, { Holders = { floor }, Spread = 0, Strength = function(thing: BasePart): number
	for _, entry in rest do
		if entry[1] == thing then
			return entry[2]
		end
	end
	return 0
end })
ball.CFrame = CFrame.new(1, 2, 1)
for _ = 1, 20 do
	ball.AssemblyLinearVelocity = Vector3.new(90, 0, 0)
	built:HitAhead(ball, 1 / 60)
	task.wait(1 / 60)
	ball.CFrame = CFrame.new(1, 2, 1)
end
check(not built:IsLoose(front) and not built:IsLoose(rear), "a ball hits through a part that holds")
check(built:IsLoose(beside), "a part beside one that holds is spared")
built:Destroy()
f:ClearAllChildren()

-- Twenty rounds leave nothing behind.
local before = #workspace:GetDescendants()
for _ = 1, 20 do
	local q = arch(f)
	local round = Breakable.new(list(q), { Holders = { floor }, Strength = 10 })
	round:HitPart(q.l1, 60)
	round:Destroy()
	f:ClearAllChildren()
end
check(#workspace:GetDescendants() == before, "rounds leave instances behind")

-- A player's request.
local player = Players:GetPlayers()[1] or Players.PlayerAdded:Wait()
local character = player.Character or player.CharacterAdded:Wait()
local root = character:WaitForChild("HumanoidRootPart") :: BasePart
p = arch(f)
built = Breakable.new(list(p), { Holders = { floor }, Strength = 20, Spread = 0, LooseSeconds = 60, Cooldown = 2, Reach = 12, MaxDrift = 4 })
built:HitPart(p.l1, 25)
built:HitPart(p.r1, 25)
local function ask(name: string): string
	local ok, reason = built:RepairBy(player, p[name])
	return if ok then "ok" else tostring(reason)
end
root.CFrame = CFrame.new(-4, 3, 40)
check(ask("l1") == "TooFar", "from far away")
root.CFrame = CFrame.new(-4, 3, 6)
p.l1.CFrame = CFrame.new(-4, 2, 5)
check(ask("l1") == "PartTooFar", "a part that rolled away")
p.l1.CFrame = CFrame.new(-4, 2, 2)
check(ask("l2") == "NothingToHold" and ask("l1") == "ok", "a refused try costs no cooldown")
check(ask("l2") == "Cooldown", "no cooldown")
task.wait(2.1)
check(ask("l2") == "ok", "after the cooldown")
local other = Instance.new("Part")
check(select(2, built:RepairBy(player, other)) == "NotAPart", "a part of something else")
built:Destroy()

print(if #failed == 0 then "[Breakable] ok" else "[Breakable] FAIL: " .. table.concat(failed, " | "))
