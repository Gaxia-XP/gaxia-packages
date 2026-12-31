local failures = {}
local function check(what, got, want)
	if got ~= want then
		table.insert(failures, `{what}: got {got}, want {want}`)
	end
end
harness.advance(1)
local p = harness.join("Ana")
harness.advance(2)
check("nothing held, nothing sent", harness.runClient(p, "return #_G.sent"), 0)
harness.clickButton(p, "Swing")
harness.runClient(p, "_G.controls:Swing()")
harness.advance(1)
check("one message per swing", harness.runClient(p, "return table.concat(_G.sent, ',')"), "0 0 true,0 0 true")
check("OnUsed", harness.runClient(p, "return table.concat(_G.used, ',')"), "Swing,Swing")
harness.runClient(p, "_G.controls:Destroy() _G.controls:Destroy() _G.controls:Swing()")
harness.clickButton(p, "Swing")
harness.advance(1)
check("after Destroy", harness.runClient(p, "return #_G.sent"), 2)
harness.runServer(string.format("print(%q)", if #failures == 0 then "[Controls] ok" else "[Controls] FAIL: " .. table.concat(failures, " | ")))
