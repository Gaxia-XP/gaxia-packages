local failures = {}
local function check(what, got, want)
	if got ~= want then
		table.insert(failures, `{what}: got {got}, want {want}`)
	end
end
harness.advance(1)
harness.dataStore("fail")
local p = harness.join("Ana", 5001)
harness.advance(6)
check("nothing shows", harness.runClient(p, "return _G.Tips.GetCurrent()"), nil)
harness.dataStore("ok")
harness.advance(30)
check("then it does", harness.runClient(p, "return _G.Tips.GetCurrent()"), "Later")
check("the early one is saved", harness.runServer([[
	return require(game:GetService("ServerStorage").__GaxPkgs_Server).Tips.HasSeen(game.Players.Ana, "Early")
]]), true)
check("the built-in look", harness.runClient(p, [[
	local gui = game.Players.LocalPlayer.PlayerGui.GaxiaTips
	return gui.Tip.Text .. tostring(gui.Tip.Visible) .. tostring(gui.Arrow.Visible)
]]), "ytruefalse")
harness.runServer(string.format("print(%q)", if #failures == 0 then "[Tips] ok" else "[Tips] FAIL: " .. table.concat(failures, " | ")))
