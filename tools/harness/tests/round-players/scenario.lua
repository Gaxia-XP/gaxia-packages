-- Six players join one second apart; the server makes a round for each (Plots.server.lua).
local players = {}
for i = 1, 6 do
	players[i] = harness.join("P" .. i)
	harness.advance(1)
end
harness.advance(14.5) -- t = 20.5: the script has checked the waves and is testing names
harness.leave(players[3])
harness.advance(3.5) -- t = 24: P3's round has ended, the name and slot tests are done
for i = 1, 6 do
	if i ~= 3 then
		harness.leave(players[i])
	end
end
harness.advance(8)
