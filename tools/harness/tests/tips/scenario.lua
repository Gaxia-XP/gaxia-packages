local failures = {}
local function check(what, got, want)
	if got ~= want then
		table.insert(failures, `{what}: got {got}, want {want}`)
	end
end
harness.advance(1)
local p = harness.join("Ana", 5001)
local function client(source)
	return harness.runClient(p, "local G = _G; local Tips = G.Tips; " .. source)
end
-- Where the tip of the arrow is on the screen (y in steps of 20 px: it bounces 12), worked out from its Position again.
local function arrow()
	return client([[
		local a, holder = G.arrow, G.arrow.Parent
		if not a.Visible then return "hidden" end
		local x = holder.AbsolutePosition.X + a.Position.X.Offset * 0.5
		local y = holder.AbsolutePosition.Y + a.Position.Y.Offset * 0.5
		return `{math.round(x)} {if a.Rotation == 180 then "under" else "over"} {math.floor(y / 20) * 20}`
	]])
end
harness.advance(2)
check("nothing before the server answered", client("return G.beforeAnswer"), nil)
check("the first whose time has come", client("return Tips.GetCurrent()"), "Press")
check("its text", client("return G.label.Text .. tostring(G.label.Visible)"), "Press ittrue")
check("the arrow is over the middle of the button", arrow(), "350 over 280")
client("G.buttons.Low.Visible = false")
harness.advance(0.1)
check("a hidden button has no arrow", arrow(), "hidden")
client("G.buttons.Low.Visible = true; G.buttons.Low.Position = UDim2.fromOffset(300, 5000)")
harness.advance(0.1)

-- A tip whose time comes goes first, and ends by itself.
client("G.now.Watch = true")
harness.advance(1)
check("one at a time, in order", client("return Tips.GetCurrent()"), "Watch")
check("no target, no arrow", arrow(), "hidden")
harness.advance(3)
check("seen after Seconds", client("return tostring(Tips.IsSeen('Watch')) .. Tips.GetCurrent()"), "truePress")
client("Tips.SetPaused(true)")
harness.advance(0.1)
check("paused", client("return tostring(Tips.GetCurrent()) .. tostring(G.label.Visible)"), "nilfalse")
client("Tips.SetPaused(false)")
harness.advance(0.1)

client("Tips.Done('Press'); Tips.Done('Press')")
harness.advance(0.1)
check("the next one", client("return Tips.GetCurrent()"), "Top")
check("no room above: under the button, turned over", arrow(), "350 under 40")
client("Tips.Done('Top')")
harness.advance(1)
check("a place in the world", client("return Tips.GetCurrent() .. tostring(G.arrow.Visible)"), "Placetrue")
check("saved", harness.runServer([[
	local GaxiaServer = require(game:GetService("ServerStorage").__GaxPkgs_Server)
	local me = game.Players.Ana
	return GaxiaServer.Tips.HasSeen(me, "Press") and GaxiaServer.Tips.HasSeen(me, "Top") and not GaxiaServer.Tips.HasSeen(me, "Place")
]]), true)
check("what a cheater sends", client([[
	local Net = require(game:GetService("ReplicatedStorage").__GaxPkgs.Shared.NetService)
	return Net.Client.Invoke("Tips.MarkSeen", { id = string.rep("x", 41) }).ok or Net.Client.Invoke("Tips.MarkSeen", { id = 5 }).ok
		or Net.Client.Invoke("Tips.MarkSeen", { id = "\255\254" }).ok -- not UTF-8: no save would work any more
]]), false)

harness.leave(p)
harness.advance(2)
p = harness.join("Ana", 5001)
harness.advance(3)
check("after a rejoin only the rest shows", client("return table.concat(G.shown, ',')"), "Place")
check("Reset", harness.runServer([[
	local Tips = require(game:GetService("ServerStorage").__GaxPkgs_Server).Tips
	local me = game.Players.Ana
	return Tips.Reset(me, "Press") and not Tips.HasSeen(me, "Press") and Tips.HasSeen(me, "Top") and Tips.Reset(me) and not Tips.HasSeen(me, "Top")
]]), true)
harness.runServer(string.format("print(%q)", if #failures == 0 then "[Tips] ok" else "[Tips] FAIL: " .. table.concat(failures, " | ")))
