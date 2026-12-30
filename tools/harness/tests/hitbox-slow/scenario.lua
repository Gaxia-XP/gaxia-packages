harness.advance(0.5)
local p = harness.join("Player1")
harness.advance(3)
for _ = 1, 20 do
	-- between two frames, like a key press
	harness.runClient(p, [[require(game:GetService("ReplicatedStorage").__GaxPkgs).Hitbox.Swing("Sword")]])
	harness.advance(1)
end
harness.runServer([[
	local text = `{_G.hits} hits, refused: {table.concat(_G.refused, ",")}`
	print(if text == "20 hits, refused: " then "[HitboxSlow] ok" else `[HitboxSlow] FAIL: {text}`)
]])
