local failed = 0
local function check(what, got, want)
	if got ~= want then
		failed += 1
		harness.runServer(string.format("print(%q)", `[SoftShutdown] FAIL: {what}: got {got}, want {want}`))
	end
end
harness.advance(1)
local ana = harness.join("Ana", nil, { GaxiaSoftShutdown = true })
harness.advance(2)
check("held for HoldSeconds", harness.runServer("return #_G.sent"), 0)
harness.advance(4)
check("tried again after a refusal", harness.runServer("return #_G.sent"), 2)
harness.advance(16)
check("sent again while still here", harness.runServer("return #_G.sent"), 3)
harness.leave(ana)
harness.advance(20)
check("not after they left", harness.runServer("return #_G.sent"), 3)
check("no player data", harness.runServer("return _G.dataStarted()"), false)
harness.runServer(`print("[SoftShutdown] waiting {if failed == 0 then "ok" else "failed"}")`)
