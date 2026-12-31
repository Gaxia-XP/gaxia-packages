local failures = {}
local function check(what, got, want)
	if type(got) == "number" and type(want) == "number" and math.abs(got - want) < 0.6 then
		return
	end
	if got ~= want then
		table.insert(failures, `{what}: got {got}, want {want}`)
	end
end
local function server(source)
	return harness.runServer("local c = _G.crane; local P = game.Players; " .. source)
end
local function angle() return server("return c:GetState().Angle") end
local function length() return server("return c:GetState().RopeLength") end
harness.advance(1)
local ana, ben = harness.join("Ana"), harness.join("Ben")
harness.advance(1)

-- Parked: the arm at ParkAngle (40 degrees to the right of -Z), the ball held under the tip.
check("parked", angle(), 40)
check("where the tip is", server("local t = c:GetState().Tip return math.round(t.X) .. ' ' .. math.round(t.Y) .. ' ' .. math.round(t.Z)"), "19 60 -23")
check("the ball hangs under it", server("return _G.ball.Anchored and (_G.ball.Position - c:GetState().Tip + Vector3.new(0, 10, 0)).Magnitude < 0.01"), true)
check("the hub turned from +X to there", server("local v = _G.hub.CFrame.RightVector return math.round(math.deg(math.atan2(v.X, -v.Z)))"), 40)
check("nothing is hit while parked", server("return _G.steps"), 0)
check("a parked crane takes no input", server("return c:Input(P.Ana, 1, 0, false)"), false)

-- Only its driver, and only real stick values.
server("c:Take(P.Ana)")
check("free", server("return _G.ball.Anchored"), false)
check("somebody else", server("return c:Input(P.Ben, 1, 0, false)"), false)
for _, bad in { "0/0, 0, false", "0, 0/0, false", "1.01, 0, false", "0, -5, false", "math.huge, 0, false", "'1', 0, false", "1, 0, 'yes'", "nil, 0, false", "1, 0" } do
	check(`refuses {bad}`, server(`return c:Input(P.Ana, {bad})`), false)
end
harness.advance(0.5)
check("nothing moved", angle(), 40)
check("a player's crane ignores the server's stick", server("c:Drive(1, 1, true) task.wait(0.3) return c:GetState().Angle"), 40)
check("steps before the engine", server("return _G.steps > 30"), true)

-- Turning: speeds up, stops at the limit; the rope has limits too.
for _ = 1, 4 do
	check("the driver", server("return c:Input(P.Ana, -1, -1, false)"), true)
	harness.advance(0.5)
end
check("turned left for 2 s at up to 20 degrees/s", angle(), 40 - (20 * 2 - 5))
check("the rope got longer", length(), 30)
check("the rope shows it", server("return _G.rope.Length"), length())
for _ = 1, 20 do
	server("c:Input(P.Ana, 1, -1, true)")
	harness.advance(0.5)
end
check("the limit", angle(), 65)
check("the longest rope", length(), 40)

-- No news: hands off after InputTimeout.
server("c:Input(P.Ana, -1, 1, false)")
harness.advance(1.2)
local stopped = angle()
harness.advance(2)
check("comes to rest without news", angle(), stopped - 1.8)
stopped = angle()
harness.advance(2)
check("stands still", angle(), stopped)
check("idle", server("return c:GetIdleTime()"), 5.2)
server("c:Input(P.Ana, 0, 0, false)")
check("an empty message is no activity", server("return c:GetIdleTime() > 5"), true)

-- However hard it is hit, the ball stays under MaxBallSpeed (75).
server("_G.ball.AssemblyLinearVelocity = Vector3.new(500, 0, 0)")
harness.advance(0.05)
check("the fastest ball", server("local v = _G.ball.AssemblyLinearVelocity.Magnitude return v <= 75 and v > 70"), true)
server("_G.ball.AssemblyLinearVelocity = Vector3.zero")

-- The driver leaves in the middle of a turn.
server("c:Input(P.Ana, -1, 0, false)")
harness.advance(0.2)
harness.leave(ana)
harness.advance(1)
stopped = angle()
harness.advance(1)
check("stops when the driver is gone", angle(), stopped)
check("nobody drives", server("return tostring(c:GetDriver()) .. tostring(c:IsServerDriven())"), "nilfalse")
check("the ball still hangs free", server("return _G.ball.Anchored"), false)

-- The server takes over and steers: to the target's side, the ball to its height, never past the limit.
server("c:Take()")
for _ = 1, 100 do
	server("_G.ball.AssemblyLinearVelocity = Vector3.new(10, 0, 0) c:SteerTo(Vector3.new(-20, 35, -20), 1)") -- the ball swings
	harness.advance(0.1)
end
check("steers left of the middle", angle(), -45)
check("brings the ball to its height", math.abs(length() - 25) < 1.5, true)
local before = length()
server("_G.ball.AssemblyLinearVelocity = Vector3.zero") -- it came to rest on something
local shortest = before
for _ = 1, 40 do
	server("c:SteerTo(Vector3.new(-20, 35, -20))")
	harness.advance(0.1)
	shortest = math.min(shortest, length())
end
check("pulls up a ball that rests on something", shortest < before - 8, true)
for _ = 1, 60 do
	server("c:SteerTo(Vector3.new(-20, 35, 50))")
	harness.advance(0.1)
end
check("a target out of reach", angle(), -65)
check("Drive clamps and takes no NaN", server("c:Drive(50, 0/0) task.wait(0.5) return c:GetState().Angle > -65 and c:GetState().Angle < -50"), true)

server("c:Release()")
server("c:Park()")
check("parked again", angle(), 40)
check("with the short rope", length(), 10)
server("c:Destroy() c:Destroy()")
local steps = server("return _G.steps")
server("c:Take(P.Ben)")
harness.advance(0.5)
check("Destroy ends it", server("return _G.steps"), steps)
check("the ball is held", server("return _G.ball.Anchored"), true)

-- All the way round takes the short way.
server("_G.make({ TurnLimit = 360, ParkAngle = 170 })")
server("c:Take()")
for _ = 1, 40 do
	server("c:SteerTo(Vector3.new(-10, 35, 57))") -- at about -170 degrees
	harness.advance(0.1)
end
check("over the back", angle(), -170)
harness.runServer(string.format("print(%q)", if #failures == 0 then "[Crane] ok" else "[Crane] FAIL: " .. table.concat(failures, " | ")))
