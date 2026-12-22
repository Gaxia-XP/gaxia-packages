harness.badWords({ "rude", "Wolves" })
harness.advance(2)
local a = harness.join("Ann", 7001)
harness.join("Bob", 7002)
harness.join("Cat", 7003)
harness.advance(5)
local function run(code)
	harness.runServer(code)
	harness.advance(1)
end

-- creating: refused when the filter changes the name or tag, or gives no answer
run([[_G.create("Ann", "rude cats", "CATS", "name not allowed")]])
run([[_G.create("Ann", "Cats", "rude", "tag not allowed")]])
harness.textFilter("fail")
run([[_G.create("Ann", "Cats", "CATS", "text filter unavailable")]])
harness.textFilter("ok")
run([[_G.create("Ann", "Cats", "CATS", "created")]])

-- the description is saved filtered; the next one must wait
run([[_G.describe("Ann", "we are rude", "saved")]])
run([[_G.shown("Ann", "Cats", "CATS", "we are ####")]])
run([[_G.saved("Ann", "Cats", "we are ####")]])
run([[_G.describe("Ann", "hello", "wait 57 seconds")]])
harness.advance(60)
harness.textFilter("fail")
run([[_G.describe("Ann", "hello", "text filter unavailable")]])
harness.textFilter("ok")
run([[_G.describe("Ann", "hello", "saved")]]) -- the failed one did not start a new wait
run([[_G.shown("Ann", "Cats", "CATS", "hello")]])

-- no name shouting by creating and disbanding
harness.advance(60)
run([[_G.disband("Ann")]])
run([[_G.create("Ann", "Dogs", "DOGS", "created")]])
run([[_G.disband("Ann")]])
run([[_G.create("Ann", "Dogs2", "DOGS", "wait 58 seconds")]])

-- a guild saved unfiltered by an older version: hidden while the filter is down, then filtered
run([[_G.oldGuild("Bob", "old1", "Wolves clan")]])
harness.textFilter("fail")
run([[_G.shown("Bob", "###", "###", "###")]])
harness.textFilter("ok")
harness.advance(31)
run([[_G.shown("Bob", "###### clan", "OLD", "very ####")]])
local before = harness.filterCalls()
run([[_G.shown("Bob", "###### clan", "OLD", "very ####")]])
assert(harness.filterCalls() == before, "a known text was filtered again")
-- a change to the guild keeps the saved name
run([[_G.describe("Bob", "", "saved")]])
run([[_G.saved("Bob", "Wolves clan", "")]])
run([[_G.invite("Bob", 7003)]])
run([[_G.invitedTo("Cat", "###### clan")]])

-- an invite another server queued unfiltered
run([[_G.queueInvite(7004, "rude clan")]])
harness.join("Dan", 7004)
harness.advance(3)
run([[_G.invitedTo("Dan", "#### clan")]])

run([[_G.copyIsSafe("Bob")]])

-- invites made, queued and received while the filter is down get their name back later
harness.join("Eve", 7005)
harness.advance(3)
run([[_G.disband("Bob")]])
run([[_G.oldGuild("Bob", "old2", "Nice clan")]])
run([[_G.queueInvite(7006, "Far clan")]])
harness.textFilter("fail")
harness.join("Fay", 7006)
harness.advance(3)
run([[_G.invitedTo("Fay", "###")]])
run([[_G.invite("Bob", 7005)]])
run([[_G.invite("Bob", 7007)]])
run([[_G.invitedTo("Eve", "###")]])
harness.textFilter("ok")
harness.advance(31)
run([[_G.pendingName("Fay", "Far clan")]])
run([[_G.pendingName("Eve", "Nice clan")]])
harness.join("Gus", 7007)
harness.advance(3)
run([[_G.invitedTo("Gus", "Nice clan")]])

-- the owner leaves while their guild's text is being filtered: not an outage for the others
local hal = harness.join("Hal", 7008)
harness.advance(3)
run([[_G.oldGuild("Hal", "old3", "Hal clan")]])
harness.runServer([[task.spawn(_G.nameNow, "old3", "###")]])
harness.leave(hal)
harness.advance(1)
run([[_G.nameNow("old3", "Hal clan")]])

-- what the client's guild panel asks for
local name = harness.runClient("Bob", [[
	local Net = require(game.ReplicatedStorage.__GaxPkgs).Net
	return Net.Client.Invoke("Guild.Get", {}).data.data.Name
]])
assert(name == "Nice clan", "Guild.Get sent " .. tostring(name))
run([[_G.finish()]])
