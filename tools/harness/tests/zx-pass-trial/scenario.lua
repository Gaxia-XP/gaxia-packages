harness.advance(2)
local p = harness.join("Buyer", 7001)
harness.advance(5)
local function expect(args)
	harness.runServer("_G.expect(" .. args .. ")")
	harness.advance(1)
end

expect([["before", false, false, 0, 0]])
harness.passTrial(p, 555, true)
harness.advance(10)
expect([["trial running", true, false, 0, 1]])
harness.passTrial(p, 555, false)
expect([["trial over", false, false, 0, 1]])

-- a second trial, and the player buys while it runs; Roblox answers with old data for 3 s
harness.passTrial(p, 555, true)
harness.advance(2)
harness.buyPass(p, 555, 3)
harness.advance(20)
expect([["bought during a trial", true, true, 1, 1]])
harness.passTrial(p, 555, false)
expect([["bought, trial over", true, true, 1, 1]])

-- the trial started in an earlier server: the purchase here must still be reported
harness.passTrial(p, 556, true)
harness.advance(2)
harness.leave(p)
harness.advance(2)
p = harness.join("Buyer", 7001)
harness.advance(5)
harness.buyPass(p, 556, 3)
harness.advance(20)
harness.runServer("_G.expectBought(556)")
harness.advance(1)

-- a test purchase in Studio: Roblox never records it, but the game must still react
harness.buyPass(p, 557, 1000)
harness.advance(20)
harness.runServer("_G.expectBought(557)")
harness.advance(1)

harness.runServer("_G.finish()")
harness.advance(1)
