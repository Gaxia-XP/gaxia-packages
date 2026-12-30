local failed = 0
local function check(what, got, want)
	if got ~= want then
		failed += 1
		harness.runServer(string.format("print(%q)", `[HitboxPackets] FAIL: {what}: got {got}, want {want}`))
	end
end
harness.advance(0.5)
local p = harness.join("Player1")
harness.advance(2)
harness.runClient(p, [[
	local Shared = game:GetService("ReplicatedStorage").__GaxPkgs.Shared
	require(Shared.HitboxChrono).Start()
	require(Shared.NetService).FireServer("Hitbox.Ready")
]])
harness.advance(2)
-- From here on only this test sends positions. One record is id (u16), flags (u8), x, y, z (f32) and one angle, or
-- three when the flags say so; a packet is the client's clock (u32) and its records.
harness.runClient(p, [[
	local Chrono = require(game.ReplicatedStorage.__GaxPkgs.Shared.Chrono)
	Chrono.Holder.GetEntityFromPlayer(game.Players.LocalPlayer).paused = true
	_G.send = function(firstId, id, clock, x, full, length, remote)
		local record = if full then 21 else 17
		local whole = buffer.create(4 + 2 * record)
		buffer.writeu32(whole, 0, clock)
		for i = 0, 1 do
			local at = 4 + i * record
			buffer.writeu16(whole, at, if i == 0 then firstId else id)
			buffer.writeu8(whole, at + 2, if full then 1 else 0)
			buffer.writef32(whole, at + 3, x + i)
			buffer.writef32(whole, at + 7, 5)
		end
		local cut = buffer.create(length)
		buffer.copy(cut, 0, whole, 0, length)
		game.ReplicatedStorage.__GaxPkgs.Shared.Chrono.Shared.Remotes[remote]:FireServer(cut)
	end
]])
harness.advance(0.1)
local entity = [[local e = require(game.ReplicatedStorage.__GaxPkgs.Shared.Chrono).Holder.GetEntityFromPlayer(game.Players.Player1) ]]
local id = harness.runServer(entity .. "return e.id")
local clock = harness.runServer(entity .. "return math.floor((e.lastClientClock or os.clock()) * 10000)")
local startX = harness.runServer("return game.Players.Player1.Character.HumanoidRootPart.Position.X")
local function send(x, full, length, remote, firstId)
	clock += 100
	harness.runClient(p, `_G.send({firstId or id}, {id}, {clock}, {x}, {full}, {length}, "{remote}")`)
	harness.advance(0.02)
end
local function x()
	return math.round((harness.runServer(entity .. "return e.snapshot:GetLatest().value.Position.X") - startX) * 10) / 10
end

for _, remote in { "SafeReplicate", "Replicate" } do
	for _, full in { false, true } do
		local record = if full then 21 else 17
		local name = `{remote}, {if full then "three angles" else "one angle"}`
		send(startX, full, 4 + record, remote)
		check(`{name}: a whole record`, x(), 0)
		for length = 0, 3 + record do
			send(startX + 3, full, length, remote)
		end
		check(`{name}: nothing cut off counts`, x(), 0)
		send(startX + 2, full, 4 + 2 * record - 1, remote)
		check(`{name}: the whole record before a cut-off one`, x(), 2)
		send(startX + 3, full, 4 + 2 * record, remote, 65000) -- the first is of a thing that doesn't exist
		check(`{name}: the second of two whole records`, x(), 4)
	end
end
if failed == 0 then
	harness.runServer([[print("[HitboxPackets] ok")]])
end
