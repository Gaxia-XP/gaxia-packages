-- One player joins; the server script runs every placement step, then the player leaves so the
-- script can check that the state container is gone (PlacementServer.server.lua).
harness.advance(1)
local p1 = harness.join("P1", 9001)
harness.advance(6)
harness.leave(p1)
harness.advance(3)
