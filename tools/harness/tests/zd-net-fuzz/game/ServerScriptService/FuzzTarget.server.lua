local Gaxia = require(game:GetService("ReplicatedStorage").__GaxPkgs)
local Guard = Gaxia.Guard

local TOTAL, VALID = 10000, 200 -- same as FuzzClient
-- Controls carry id "valid". A random byte change can still form a valid request
-- (id "mutant", or another string): the gateway may accept that, but it must pass
-- the schema, and no control may be lost or run twice.
local handled, controls, mutants = 0, 0, 0

Gaxia.Net.Server.RegisterEvent("FuzzTarget", {
	schema = Guard.strictInterface({ id = Guard.string, qty = Guard.integer }),
	rate = 1000,
	burst = 1000,
	handler = function(_context, payload)
		handled += 1
		if payload.id == "valid" and payload.qty == 3 then
			controls += 1
		else
			mutants += 1
		end
	end,
})

task.spawn(function()
	local metrics
	repeat
		task.wait(1)
		metrics = Gaxia.Net.Server.GetMetrics("FuzzTarget")
	until (metrics.received or 0) >= TOTAL -- no fields before the first request
	task.wait(1)
	metrics = Gaxia.Net.Server.GetMetrics("FuzzTarget")
	local reasons = {}
	for code, count in metrics.reasons do
		table.insert(reasons, code .. "=" .. count)
	end
	table.sort(reasons)
	local rateLimited = (metrics.reasons.GLOBAL_RATE or 0) + (metrics.reasons.RPC_RATE or 0)
	local ok = controls == VALID
		and metrics.inFlight == 0
		and rateLimited == 0
		and metrics.received == TOTAL
		and metrics.rejected == TOTAL - handled
	print(
		`[Fuzz] {if ok then "ok" else "FAIL"}: received {metrics.received}, handled {controls} of {VALID} valid (+{mutants} valid mutants), inFlight {metrics.inFlight}, {table.concat(
			reasons,
			" "
		)}`
	)
end)
