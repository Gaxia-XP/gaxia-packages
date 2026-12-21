--!strict
-- Config/Round.lua — RoundService tunables
export type RoundConfig = {
	CheckInterval: number, -- seconds between checks of each round's endWhen and phase time
	MaxRounds: number, -- RoundService.new errors when this many rounds are live (a guard against a loop creating rounds)
}

local Round: RoundConfig = {
	CheckInterval = 0.25,
	MaxRounds = 64,
}

return Round
