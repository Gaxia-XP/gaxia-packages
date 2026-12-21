local Gaxia = require(game:GetService("ReplicatedStorage").__GaxPkgs)
local jecs = Gaxia.Jecs

local world = jecs.world()
local Health = world:component()
local e1, e2, e3 = world:entity(), world:entity(), world:entity()
world:set(e1, Health, 10)
world:set(e2, Health, 20)
world:set(e3, Health, 30)

local failed: { string } = {}
local function check(ok: boolean, what: string)
	if not ok then
		table.insert(failed, what)
	end
end
check(world:get(e2, Health) == 20, "get e2 = 20")
local count, sum = 0, 0
for _, hp in world:query(Health) do
	count += 1
	sum += hp
end
check(count == 3, "query count = 3 (got " .. count .. ")")
check(sum == 60, "query sum = 60 (got " .. sum .. ")")

if #failed > 0 then
	error("[Jecs] client failed: " .. table.concat(failed, ", "))
end
print("[Jecs] client ok")
