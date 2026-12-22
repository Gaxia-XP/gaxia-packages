--!strict
-- Config/Pets.lua — PetService tunables
-- NOTE: the pet roster (which pets exist, weights, coinBonus) lives in
-- PetService.PET_DEFS, not here.
return {
	EggCost       = 100, -- Coins charged per BasicEgg hatch
	MaxEquipSlots = 3,   -- pets equipped at once (equipped coinBonus stacks additively)
	-- Eggs are paid random items: players whom Roblox's policy does not allow to buy those
	-- cannot buy an egg. Set false only when Robux can never buy the eggs' currency, not even
	-- through a developer product or a game pass. RegisterEgg's `paid` overrides it per egg.
	PaidEggs      = true,
}
