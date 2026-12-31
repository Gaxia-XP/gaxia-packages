local failed = 0
local function check(what, got, want)
	if got ~= want then
		failed += 1
		harness.runServer(string.format("print(%q)", `[SoftShutdown] FAIL: {what}: got {got}, want {want}`))
	end
end
local ana, ben = harness.join("Ana"), harness.join("Ben")
harness.advance(2)
harness.close()
harness.advance(4) -- two refused reservations, then a refused teleport
check("tries to reserve", harness.runServer("return _G.log.reserves"), 3)
check("the first group teleport was refused", harness.runServer("return #_G.log.groups"), 2)
check("OnMoving ran once", harness.runServer("return _G.log.stage"), "Leaving")
check("both go together", harness.runServer("return _G.log.groups[2].count"), 2)
check("their teleport is marked", harness.runServer("return _G.log.groups[2].marked"), true)
harness.leave(ana) -- Ana's teleport works, Ben's never starts
harness.advance(9)
check("whoever is still here is sent again", harness.runServer("return #_G.log.groups"), 3)
check("alone", harness.runServer("return _G.log.groups[3].first .. _G.log.groups[3].count"), "Ben1")
check("to the same server", harness.runServer("return _G.log.groups[3].code == _G.log.groups[2].code"), true)
harness.advance(20) -- past MaxWait: the server must not hold on for ever
check("gave up", harness.runServer([[
	local before = #_G.log.groups
	task.wait(5)
	return #_G.log.groups == before
]]), true)
harness.leave(ben)
harness.runServer(`print("[SoftShutdown] server {if failed == 0 then "ok" else "failed"}")`)
