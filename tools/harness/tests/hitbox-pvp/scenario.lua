-- Player1 stands and swings; Player2 runs past along X.
local failed = 0
local function check(what, got, want)
	if got ~= want then
		failed += 1
		harness.runServer(string.format("print(%q)", `[HitboxPvp] FAIL: {what}: got {got}, want {want}`))
	end
end
harness.advance(0.5)
local p1, p2 = harness.join("Player1"), harness.join("Player2")
harness.advance(3)
-- Chrono also takes over a CFrame that a server script sets. In a game the server's comes from the client's physics,
-- which it doesn't take over.
harness.runServer("require(game.ReplicatedStorage.__GaxPkgs.Shared.Chrono).Entity.SetCFrame = function() end")

local x = 0
-- Player2 at `to` on their own screen and on the server.
local function place(to)
	x = to
	harness.runClient(p2, `game.Players.LocalPlayer.Character.HumanoidRootPart.CFrame = CFrame.new({x}, 5, -4)`)
	harness.runServer(`game.Players.Player2.Character.HumanoidRootPart.CFrame = CFrame.new({x}, 5, -4)`)
end
local function runFor(seconds, each)
	for _ = 1, math.floor(seconds * 20 + 0.5) do
		place(x + 0.8)
		if each then
			each()
		end
		harness.advance(0.05)
	end
end
local ID = harness.runServer([[return game.Players.Player2.Character:GetAttribute("HitboxId")]])
-- Player2 is in front of Player1 now; 0.3 s and 4.8 studs later the hit arrives.
local function duel(each)
	place(-16)
	harness.advance(1)
	runFor(1, each)
	local seenAt = harness.runClient(p2, "return os.clock()")
	runFor(0.4, each)
	harness.runClient(p1, string.format([[
		local Shared = game:GetService("ReplicatedStorage").__GaxPkgs.Shared
		local Net, clock = require(Shared.NetService), require(Shared.Chrono).GetClientClock()
		Net.FireServer("Hitbox.Swing", "Sword", clock)
		Net.FireServer("Hitbox.Hit", require(Shared.HitboxChrono).PackHits({ { id = %d, renderTime = %.9f } }), clock)
	]], ID, seenAt))
	runFor(0.4, each)
	return harness.runServer([[local text = table.concat(_G.results, ","); table.clear(_G.results); return text]])
end
local function lie(seconds)
	return function()
		harness.runClient(p2, `game:GetService("ReplicatedStorage").__GaxPkgs.Shared.Chrono.Shared.Remotes.ClientHeartbeat:FireServer({seconds})`)
	end
end
check("a runner, where they were seen", duel(), "Player2")
check("says their clock is 0", duel(lie("0")), "Player2")
check("says their clock wrapped", duel(lie("os.clock() + 429496.7296")), "Player2")
check("says their clock is 1e6 s ahead", duel(lie("os.clock() + 1e6")), "Player2")

-- A pause: afterwards Player1's screen shows Player2 where they are, not where the pause began.
harness.runServer("_G.gap = require(game.ServerStorage.__GaxPkgs_Server.Config).Hitbox.PositionGap")
place(0)
harness.advance(1)
harness.runServer("require(game.ServerStorage.__GaxPkgs_Server.Config).Hitbox.PositionGap = -1000") -- every update is refused
runFor(1)
harness.runServer("require(game.ServerStorage.__GaxPkgs_Server.Config).Hitbox.PositionGap = _G.gap")
local shared = [[return require(game.ReplicatedStorage.__GaxPkgs.Shared.Chrono).Holder.GetEntityFromPlayer(game.Players.Player2) ~= nil]]
check("paused", harness.runServer(shared), false)
local worst, resumed = 0, false
runFor(7, function()
	local off = harness.runClient(p1, string.format([[
		local Chrono = require(game.ReplicatedStorage.__GaxPkgs.Shared.Chrono)
		local entity = Chrono.Holder.GetEntityFromPlayer(game.Players.Player2)
		local pose = entity and not entity.paused and Chrono.Entity.GetAt(entity, Chrono.Entity.GetTargetRenderTime(entity))
		return if pose then math.abs(pose.Position.X - (%f)) else -1
	]], x))
	if off >= 0 then
		resumed = true
		worst = math.max(worst, off)
	end
end)
check("shared again", resumed, true)
check("at most 6 studs behind", worst <= 6, true)
if failed == 0 then
	harness.runServer([[print("[HitboxPvp] ok")]])
end
