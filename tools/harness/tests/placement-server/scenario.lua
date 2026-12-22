-- P1 joins; the server script runs every placement step, then P1 leaves so the script can check
-- that the state container is gone. Then R1 saves two placements, leaves, and rejoins: the script
-- assigns R1's plot before the data loads and checks Rebuild writes the container (PlacementServer.server.lua).
harness.advance(1)
local p1 = harness.join("P1", 9001)
harness.advance(6)
harness.leave(p1)
harness.advance(3)
local r1 = harness.join("R1", 9002)
harness.advance(5)
harness.leave(r1)
harness.advance(5)
local r1again = harness.join("R1", 9002)
harness.advance(8)
harness.leave(r1again)
harness.advance(2)
