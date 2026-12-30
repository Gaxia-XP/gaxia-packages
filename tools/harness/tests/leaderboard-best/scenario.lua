harness.advance(2)
local function run(code, seconds)
	harness.runServer(code)
	harness.advance(seconds or 1)
end
local me = harness.join("Me", 1)
harness.advance(3)

-- Never read: say so, with the own best all the same.
harness.dataStore("fail")
run([[_G.board("an outage", "Waves", { Own = 4 }, "failed  =4/nil")]])
harness.dataStore("ok")
run([[_G.fill()]], 12)

-- Equal scores share a rank; the player has none yet.
run([[_G.board("without a score", "Waves", nil, "1:11:30 2:12:20 2:13:20 4:14:10 =nil/nil"); _G.board("0 is no score", "Waves", { Own = 0 }, "1:11:30 2:12:20 2:13:20 4:14:10 =nil/nil")]])
-- The own best shows at once where it belongs, and gets into the store although nobody recorded it.
run([[_G.board("the own best", "Waves", { Own = 20, Count = 3 }, "1:11:30 2:1:20* 2:12:20 =20/2")]], 3)
run([[_G.stored("GetBoard records", 1, 20)]])
run([[_G.board("not recorded", "Waves", { Own = 25, Record = false }, "1:11:30 2:1:25* 3:12:20 3:13:20 5:14:10 =25/2")]], 3)
run([[_G.stored("Record = false", 1, 20)]])

-- Times as negative numbers: the fastest is the highest.
run([[_G.board("a stored time", "Laps", nil, "1:22:-25 2:1:-30* 3:21:-40 =-30/2")]])
run([[_G.board("a better time", "Laps", { Own = -20, Record = false }, "1:1:-20* 2:22:-25 3:21:-40 =-20/1")]])

-- Never lower, whole numbers, and the best of several while a write is under way.
run([[_G.record(12, 5); _G.record(13, 22.9)]], 2)
run([[_G.stored("never lower", 12, 20); _G.stored("rounded down", 13, 22)]])
run([[_G.record(14, 40); _G.record(14, 41); _G.record(14, 39)]], 3)
run([[_G.stored("the best of three", 14, 41)]])

-- An outage that outlasts the tries and the player.
harness.dataStore("fail")
run([[_G.record(1, 50)]], 10)
harness.leave(me)
harness.advance(5)
harness.dataStore("ok")
harness.advance(40)
run([[_G.stored("after the outage", 1, 50)]])

-- Behind the last of a full list nobody can tell the rank.
me = harness.join("Me", 1)
harness.advance(3)
run([[_G.board("behind a full list", "Full", { Own = 50, Count = 1 }, "1:1100:200 =50/nil")]])
run([[_G.board("in a full list", "Full", { Own = 199, Count = 2, Record = false }, "1:1100:200 2:1:199* =199/2")]])
run([[_G.finish()]])
