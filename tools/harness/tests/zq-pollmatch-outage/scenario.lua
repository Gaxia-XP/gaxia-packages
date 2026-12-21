harness.memoryStore("fail")
harness.runServer([[_G.queueDuringOutage()]])
harness.advance(5)
harness.memoryStore("ok")
harness.advance(70) -- Gaxia.Memory tries the real store again after 60 s
harness.runServer([[_G.pollAfterOutage()]])
harness.advance(2)
