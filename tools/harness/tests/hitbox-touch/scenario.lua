local failed = 0
local function check(what, got, want)
	if got ~= want then
		failed += 1
		harness.runServer(string.format("print(%q)", `[HitboxTouch] FAIL: {what}: got {got}, want {want}`))
	end
end
harness.advance(0.5)
local p = harness.join("Player1")
harness.advance(2)
harness.runClient(p, [[
	local Shared = game:GetService("ReplicatedStorage").__GaxPkgs.Shared
	require(Shared.HitboxChrono).Start()
	require(Shared.NetService).FireServer("Hitbox.Ready")
]])
harness.advance(1)

local function now()
	return harness.runServer("return os.clock()")
end
-- Lets time pass; the client keeps saying its picture is `age` seconds old (nil: says nothing).
local function pass(seconds, age)
	for _ = 1, math.ceil(seconds / 0.25) do
		if age then
			harness.runClient(p, `require(game:GetService("ReplicatedStorage").__GaxPkgs.Shared.NetService).FireServer("Hitbox.Age", {now() - age})`)
		end
		harness.advance(0.25)
	end
end
local function set(name, value)
	harness.runServer(`workspace:SetAttribute("{name}", {value})`)
end
local function touches()
	return harness.runServer([[local n = #_G.touches; table.clear(_G.touches); return n]])
end
-- The saw runs through at `speed`; returns how often it touched, and when, from the moment it was in the middle.
local function run(speed, age)
	pass(1.5, age)
	touches()
	local crossAt = now() + 1
	set("Speed", speed)
	set("CrossAt", crossAt)
	pass(2, age)
	local first = harness.runServer("return _G.touches[1]")
	return touches(), if first then first - crossAt else nil
end
local function near(what, got, want)
	if not got or math.abs(got - want) > 0.1 then
		check(what, got, `about {want}`)
	end
end

pass(3, 0.3)
-- At 30 studs/s the saw reaches the body 0.1 s before it is in the middle.
local count, at = run(30, 0.3)
check("one touch per pass", count, 1)
near("a picture 0.3 s old", at, 0.2)
count, at = run(30, 9)
check("one touch, very old picture", count, 1)
near("a picture 9 s old counts as 0.5 s", at, 0.4)
pass(3)
count, at = run(30)
check("one touch, no reports", count, 1)
near("no reports: the server's own time", at, -0.1)

harness.runServer("_G.trap(Vector3.new(0.5, 6, 6))")
check("a thin saw at 200 studs/s", (run(200, 0.3)), 1)

-- A teleport across the player.
set("Place", -25)
pass(1.5, 0.3)
touches()
set("Place", 25)
pass(1.5, 0.3)
check("a teleport past the player", touches(), 0)
set("Place", 0)
pass(1.5, 0.3)
check("a teleport onto the player", touches(), 1)
pass(1, 0.3)
check("staying inside", touches(), 0)
set("Place", 10)
pass(1, 0.3)
set("Place", 0)
pass(1, 0.3)
check("leaving and coming back", touches(), 1)

-- Put away without being destroyed: it touches nobody, and coming back is not a sweep from the old place.
set("Place", 0)
pass(1, 0.3)
touches()
harness.runServer("_G.saw.Parent = nil")
set("Place", 10)
pass(1, 0.3)
set("Place", 0)
pass(1, 0.3)
check("a saw that was put away", touches(), 0)
check("its own attack", harness.runServer([[return #_G.Hitbox.PlayersIn(_G.saw, CFrame.identity, Vector3.new(9, 9, 9))]]), 0)
harness.runServer("_G.saw.Parent = workspace")
pass(1, 0.3)
check("the saw is back", touches(), 1)

-- An enemy that hurts by touch stops when it dies.
set("Place", 60)
harness.runServer([[
	local enemy = Instance.new("Model")
	enemy.Name = "Biter"
	local root = Instance.new("Part")
	root.Name, root.Anchored, root.CFrame, root.Parent = "HumanoidRootPart", true, CFrame.new(40, 5, 0), enemy
	Instance.new("Humanoid").Parent = enemy
	enemy.PrimaryPart, enemy.Parent = root, workspace
	_G.bites = 0
	_G.Hitbox.Track(enemy, { OnTouch = function() _G.bites += 1 end })
]])
pass(1, 0.3)
harness.runServer("workspace.Biter.Humanoid.Health = 0; workspace.Biter.HumanoidRootPart.CFrame = CFrame.new(5, 5, 0)")
pass(1, 0.3)
harness.runServer("workspace.Biter.HumanoidRootPart.CFrame = CFrame.new(0, 5, 0)")
pass(1, 0.3)
check("a dead enemy", harness.runServer("return _G.bites"), 0)
harness.runServer("workspace.Biter:Destroy()")

-- A dead player is left alone, and so is a respawned one at the place where the old one was.
set("Place", 10)
pass(1, 0.3)
touches()
harness.runServer("game.Players.Player1.Character.Humanoid.Health = 0")
set("Place", 0)
harness.advance(0.7)
check("a dead player", touches(), 0)
set("Place", 60)
pass(8, 0.3)
touches()

-- NPC attack: where the enemy was on the player's screen.
local PLAYERS_IN = [[
	local found = _G.Hitbox.PlayersIn(_G.saw, CFrame.new(0, 0, -3), Vector3.new(5, 5, 6))
	return if found[1] then found[1].Name .. #found else "nobody"
]]
harness.runServer([[workspace:SetAttribute("Place", nil)]])
pass(1, 0.3)
set("Speed", 60)
set("CrossAt", now() + 1)
pass(1, 0.3)
harness.advance(0.3)
check("the enemy was here 0.3 s ago", harness.runServer(PLAYERS_IN), "Player11")
pass(1, 0.3)
check("the enemy is long gone", harness.runServer(PLAYERS_IN), "nobody")
check("PlayersIn on something that isn't tracked", harness.runServer([[return (pcall(_G.Hitbox.PlayersIn, Instance.new("Part"), CFrame.identity, Vector3.one))]]), false)

harness.leave(p)
harness.advance(1)
harness.runServer("_G.untrack()")
harness.advance(0.5)
if failed == 0 then
	harness.runServer([[print("[HitboxTouch] ok")]])
end
