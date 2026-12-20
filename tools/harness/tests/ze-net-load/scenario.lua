harness.advance(2)
local abuser = harness.join("Abuser", 5001)
local honest = harness.join("Honest", 5002)
harness.advance(40)
harness.leave(abuser) -- its last Slow calls are still running
harness.advance(10)
harness.leave(honest)
harness.advance(2)
