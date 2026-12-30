local failed = 0
local function check(what, got, want)
	if got ~= want then
		failed += 1
		harness.runServer(string.format("print(%q)", `[HitboxPosition] FAIL: {what}: got {got}, want {want}`))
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
harness.advance(2)

-- May this update pass? `x` studs from where the server has the player.
local function claim(x)
	return harness.runServer(`return _G.Hitbox._checkPosition(game.Players.Player1, game.Players.Player1.Character.HumanoidRootPart.CFrame + Vector3.new({x}, 0, 0), os.clock())`)
end
local function shared()
	return harness.runServer(`local e = require(game.ReplicatedStorage.__GaxPkgs.Shared.Chrono).Holder.GetEntityFromPlayer(game.Players.Player1); return e ~= nil`)
end
check("5 studs, standing", claim(5), true)
check("7 studs, standing", claim(7), false)
check("NaN", claim("0/0"), false)

-- Running at 16 studs/s for a second.
for _ = 1, 20 do
	harness.runServer("local root = game.Players.Player1.Character.HumanoidRootPart; root.CFrame += Vector3.new(0.8, 0, 0)")
	harness.advance(0.05)
end
check("13 studs, running", claim(13), true)
check("25 studs, running", claim(25), false)
harness.runServer("game.Players.Player1.Character.HumanoidRootPart.CFrame = CFrame.new(0, 5, 0)")
harness.advance(3)
check("speed is forgotten", claim(13), false)

-- Falling faster than 200 studs/s is not a teleport.
for step = 1, 40 do
	harness.runServer(`local root = game.Players.Player1.Character.HumanoidRootPart; root.CFrame += Vector3.new(0, {-0.35 * step}, 0)`)
	harness.advance(0.05)
end
check("60 studs, falling at 280 studs/s", claim(60), true)
harness.runServer("game.Players.Player1.Character.HumanoidRootPart.CFrame = CFrame.new(0, 5, 0)")
harness.advance(0.15)
check("a teleport is not a speed", claim(160), false)
harness.advance(3)

-- More than 40 updates in a second.
harness.advance(1.1)
local kept = harness.runServer([[
	local root = game.Players.Player1.Character.HumanoidRootPart
	local kept = 0
	for _ = 1, 60 do
		if _G.Hitbox._checkPosition(game.Players.Player1, root.CFrame, os.clock()) then
			kept += 1
		end
	end
	return kept
]])
check("a flood", kept <= 40 and kept > 20, true)
harness.advance(2)
check("judged where they stand", harness.runServer("return _G.here()"), true)
check("not paused", shared(), true)

-- Chrono believes they are 30 studs away (a faked or silent client).
local function fake()
	harness.runServer([[
		local Chrono = require(game.ReplicatedStorage.__GaxPkgs.Shared.Chrono)
		local entity = Chrono.Holder.GetEntityFromPlayer(game.Players.Player1)
		Chrono.Entity.Push(entity, os.clock(), CFrame.new(30, 5, 0))
	]])
end
-- The client stops telling where it is.
harness.runClient(p, [[
	local Chrono = require(game.ReplicatedStorage.__GaxPkgs.Shared.Chrono)
	_G.stop = function()
		Chrono.Holder.GetEntityFromPlayer(game.Players.LocalPlayer).paused = true
	end
	_G.stop()
]])
fake()
harness.advance(0.3)
check("still inside the grace time", shared(), true)
harness.advance(0.5)
check("paused", shared(), false)
check("judged at the server's position", harness.runServer("return _G.here()"), true)
harness.advance(3.5)
check("still paused", shared(), false)
harness.advance(1.4)
check("gets another try", shared(), true)
check("starts from the server's position", harness.runServer("return _G.here()"), true)
harness.runClient(p, "_G.stop()")
fake()
harness.advance(0.8)
check("paused again when it is wrong again", shared(), false)

-- A new character starts clean.
harness.runServer("game.Players.Player1:LoadCharacter()")
harness.advance(1)
check("a new character is not paused", shared(), true)

-- Running, then the client goes silent: judged where Roblox has them within a second.
harness.runServer("game.Players.Player1.Character.HumanoidRootPart.CFrame = CFrame.new(0, 5, 0)")
harness.advance(2)
local function runFor(seconds)
	for _ = 1, seconds * 20 do
		harness.runServer([[
			local root = game.Players.Player1.Character.HumanoidRootPart
			root.CFrame += Vector3.new(0.8, 0, 0)
		]])
		harness.advance(0.05)
	end
end
runFor(1.5)
check("an honest runner", shared(), true)
harness.runClient(p, [[
	local Chrono = require(game.ReplicatedStorage.__GaxPkgs.Shared.Chrono)
	Chrono.Holder.GetEntityFromPlayer(game.Players.LocalPlayer).paused = true
]])
-- Chrono also takes over a CFrame that a server script sets. In a game this one comes from the client's physics,
-- which it doesn't take over.
harness.runServer("require(game.ReplicatedStorage.__GaxPkgs.Shared.Chrono).Entity.SetCFrame = function() end")
runFor(1)
check("a silent runner is judged where they are", harness.runServer([[
	local root = game.Players.Player1.Character.HumanoidRootPart
	return #_G.Hitbox.PlayersIn(workspace.Trap, workspace.Trap.CFrame:ToObjectSpace(root.CFrame), Vector3.new(1, 1, 1)) == 1
]]), true)
runFor(0.3)
check("and paused", shared(), false)
harness.leave(p)
harness.advance(1)
if failed == 0 then
	harness.runServer([[print("[HitboxPosition] ok")]])
end
