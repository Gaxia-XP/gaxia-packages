local failures = {}
local function check(what, got, want)
	if got ~= want then
		table.insert(failures, `{what}: got {got}, want {want}`)
	end
end
local function server(source)
	return harness.runServer("local P = _G.Participants; local function by(n) for _, w in P.GetAll() do if w.Name == n then return w end end return nil end " .. source)
end
harness.advance(1)
local ana = harness.join("Ana")
local ben = harness.join("Ben")
harness.advance(1)
check("joining", server("return _G.takeLog()"), "in Ana, in Ben, spawned Ana, spawned Ben")

-- Bots: fill up, no doubles, ids of their own, moved by the server.
server("P.FillTo(5, _G.makeBot)")
harness.advance(0.2)
check("filled", server("local a, b = P.Count() return a .. '+' .. b"), "2+3")
check("bot ids are below Studio's test players", server("for _, w in P.GetAll() do if w.Bot and w.Id > -1000 then return false end end return true"), true)
check("found by model, character and player", server([[
	local me = game.Players.Ana
	return P.Get(me) == P.Get(me.Character) and P.Get(workspace.Bot1).Name == "Robo 1" and P.Get(Instance.new("Model")) == nil
]]), true)
server("P.FillTo(5, _G.makeBot)")
check("filling again changes nothing", server("local a, b = P.Count() return a .. '+' .. b"), "2+3")
server("_G.takeLog()")
server("workspace.Bot1.Humanoid.Health = 0; workspace.Bot2.HumanoidRootPart:Destroy()")
harness.advance(0.1)
check("a bot's death is told", server("return _G.takeLog()"), "died Robo 1")
server("P.FillTo(5, _G.makeBot)")
harness.advance(0.2)
check("a dead and a broken bot are replaced", server("return _G.takeLog()"), "out Robo 1, out Robo 2, in Robo 4, in Robo 5, spawned Robo 4, spawned Robo 5")
check("their models are gone", server("return workspace:FindFirstChild('Bot1') == nil and workspace:FindFirstChild('Bot2') == nil"), true)
server("P.FillTo(1, _G.makeBot)")
check("shrinks, but keeps players", server("local a, b = P.Count() return a .. '+' .. b"), "2+0")

-- A model that takes a while: whoever joins or leaves meanwhile counts too.
server([[
	_G.made = 0
	task.spawn(function()
		P.FillTo(3, function(number)
			_G.made += 1
			local model, name = _G.makeBot(number)
			model.Name = "Slow"
			task.wait(1)
			return model, name
		end)
		_G.filled = true
	end)
]])
harness.advance(0.5)
local cleo = harness.join("Cleo")
harness.advance(1.5)
check("a player joined while a bot was made", server("local a, b = P.Count() return a .. '+' .. b .. ' ' .. tostring(_G.filled)"), "3+0 true")
check("the bot that is not needed is gone", server("return workspace:FindFirstChild('Slow') == nil"), true)
server([[
	_G.filled = false
	task.spawn(function()
		P.FillTo(4, function(number)
			local model, name = _G.makeBot(number)
			task.wait(1)
			return model, name
		end)
		_G.filled = true
	end)
]])
harness.advance(0.5)
harness.leave(cleo)
harness.advance(2.5)
check("a player left while a bot was made", server("local a, b = P.Count() return a .. '+' .. b .. ' ' .. tostring(_G.filled)"), "2+2 true")
server("P.FillTo(2, _G.makeBot)")

-- Roles are attributes that clients can read.
server("P.FillTo(4, _G.makeBot) for _, w in P.GetAll() do P.SetRole(w, 'Builder') end")
check("the client reads the role", harness.runClient(ana, "return game.Players.LocalPlayer:GetAttribute('Role')"), "Builder")
check("all builders", server("return #P.WithRole('Builder')"), 4)

-- Memory does not outlive a round.
server("by('Robo 8').Memory.plan = 'left'; P.ForgetMemory()")
check("Memory emptied", server("return by('Robo 8').Memory.plan"), nil)

-- An idle role holder: warned once, reported once, activity resets it.
server([[
	_G.watch = {}
	_G.stopWatch = P.WatchRole("Driver", {
		WarnAfter = 2, IdleAfter = 5,
		OnWarn = function(who, left) table.insert(_G.watch, `warn {who.Name} {math.round(left)}`) end,
		OnVacant = function(who, reason) table.insert(_G.watch, `{who.Name} {reason}`) end,
	})
	P.SetRole(by("Ana"), "Driver")
	P.SetRole(by("Robo 8"), "Driver")
]])
harness.advance(3)
check("warned", server("return table.concat(_G.watch, ', ')"), "warn Ana 3")
server("P.MarkActive(by('Ana'))")
harness.advance(4)
check("active again, then warned again", server("return table.concat(_G.watch, ', ')"), "warn Ana 3, warn Ana 3")
harness.advance(4)
check("idle, told once; a bot never is", server("return table.concat(_G.watch, ', ')"), "warn Ana 3, warn Ana 3, Ana idle")

-- A role holder who leaves is told; somebody whose role was taken away before is not.
server("_G.watch = {} P.SetRole(by('Ana'), 'Out') P.SetRole(by('Ben'), 'Driver') _G.takeLog()")
harness.leave(ana)
harness.leave(ben)
harness.advance(0.5)
check("left", server("return table.concat(_G.watch, ', ')"), "Ben left")
check("Observe cleaned up", server("return _G.takeLog()"), "out Ana, out Ben")
check("the list", server("local a, b = P.Count() return a .. '+' .. b"), "0+2")

-- A move: out of the seat, standing still, a bot forgets where it was going.
check("MoveTo", server([[
	local bot = by("Robo 8")
	local model, root, humanoid = P.GetBody(bot)
	humanoid.Sit = true
	root.AssemblyLinearVelocity = Vector3.new(50, 0, 0)
	P.MoveTo(bot, CFrame.new(1, 2, 3))
	return model:GetPivot().Position == Vector3.new(1, 2, 3) and not humanoid.Sit and root.AssemblyLinearVelocity.Magnitude == 0
]]), true)

-- Told that a player is idle, and the game does nothing: their leaving is no second report.
server("_G.takeLog()")
local cat = harness.join("Cat")
harness.advance(0.5)
server("_G.watch = {} P.SetRole(by('Cat'), 'Driver')")
harness.advance(6)
harness.leave(cat)
harness.advance(0.5)
check("idle, then leaves", server("return table.concat(_G.watch, ', ')"), "warn Cat 3, Cat idle")
server("_G.stopWatch()")
harness.runServer(string.format("print(%q)", if #failures == 0 then "[Participants] ok" else "[Participants] FAIL: " .. table.concat(failures, " | ")))
