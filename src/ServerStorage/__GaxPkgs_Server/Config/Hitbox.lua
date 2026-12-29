--!strict
-- Config/Hitbox.lua — HitboxService tunables. See playbooks/game/hitboxes.md.
return {
	-- How far back (s) a hit may be judged. Higher helps players on slow networks;
	-- lower means fewer hits on players who already got away.
	MaxRewind = 0.5,
	Tolerance = 1, -- studs added to each side of an attack box on the server
	CharacterSize = Vector3.new(4, 6, 4), -- box of a player or Humanoid, whatever they wear
	-- A player's reported position may be this far from the server's own:
	-- PositionGap studs + speed × PositionLag seconds. Measured on 3G: walking up to 5.5 studs,
	-- falling at 190 studs/s up to 23.
	PositionGap = 6,
	PositionLag = 0.5,
}
