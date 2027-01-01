harness.advance(2)
local function run(code)
	harness.runServer(code)
	harness.advance(1)
end

-- An old save of both stores is there as soon as the data is, and a new player starts at zero.
local a = harness.join("Old", 1)
harness.advance(5)
run([[_G.expect("first join", 1, { 3, 50, 0 }); _G.expectReads("first join", 1, 1)]])
harness.join("New", 2)
harness.advance(5)
run([[_G.expect("a new player", 2, { 0, 0, 0 })]])

-- The player leaves with a score that only OnReleasing knows. Meanwhile an old server wrote a better save.
run([[_G.finalScore = 77; _G.setOld(1, { won = 5 })]])
harness.leave(a)
harness.advance(3)
run([[_G.finalScore = nil]])
a = harness.join("Old", 1)
harness.advance(5)
run([[_G.expect("second join", 1, { 5, 50, 77 }); _G.expectReads("second join", 3, 2)]])

-- The old store is out: who was imported before goes on, who was not waits and then gets it all.
harness.leave(a)
harness.advance(3)
run([[_G.answers = false; _G.setOld(3, { won = 8 })]])
a = harness.join("Old", 1)
local c = harness.join("Waits", 3)
harness.advance(20)
run([[_G.expect("an outage, imported before", 1, { 5, 50, 77 }); _G.expect("an outage, first time", 3, nil)]])
-- The player gives up and comes back: still nothing marked as done.
harness.leave(c)
harness.advance(3)
c = harness.join("Waits", 3)
harness.advance(5)
run([[_G.expect("an outage, again", 3, nil); _G.answers = true]])
harness.advance(60)
run([[_G.expect("after the outage", 3, { 8, 0, 0 })]])

-- Merge errors: who has no import yet must not play on from zero; who has one keeps it.
harness.join("Broken", 4)
harness.advance(5)
run([[_G.expect("a broken old save", 4, nil); _G.setOld(1, "broken")]])
harness.leave(a)
harness.advance(3)
a = harness.join("Old", 1)
harness.advance(5)
run([[_G.expect("a broken old save, imported before", 1, { 5, 50, 77 })]])
harness.leave(a)
harness.advance(3)
run([[_G.finish()]])
