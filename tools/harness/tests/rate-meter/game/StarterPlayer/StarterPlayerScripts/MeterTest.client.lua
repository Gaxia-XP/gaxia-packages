local Gaxia = require(game:GetService("ReplicatedStorage").__GaxPkgs)

local failed: { string } = {}
local function check(ok: boolean, what: string)
	if not ok then
		table.insert(failed, what)
	end
end

local RateMeter = Gaxia.RateMeter

local late = RateMeter.new(30)
for _ = 1, 300 do late:Add(60) end
for _ = 1, 300 do late:Add(20) end
check(late.Last == 20 and late.Lowest == 20 and late.SlowSeconds == 300 and late.Seconds == 600, "a late slowdown is hidden")

local ended = RateMeter.new(59)
for i = 1, 600 do ended:Add(if i > 200 and i <= 220 then 40 else 60) end
check(ended.Last == 60 and ended.SlowSeconds == 20 and math.abs(ended.Lowest - (40 * 20 + 60 * 40) / 60) < 1e-6, "a slowdown that ended is hidden")

local hitch = RateMeter.new(59)
for i = 1, 200 do hitch:Add(if i == 100 then 36 else 60) end
check(hitch.Lowest > 59.5 and hitch.SlowSeconds == 1, "one hitch looks like a slowdown")

local short = RateMeter.new(30)
check(short.Last == 0 and short.Lowest == 0, "an empty meter")
short:Add(50, 0.5)
short:Add(60, 2)
check(short.Last == 55 and short.Lowest == 55 and short.Seconds == 2.5, "a short run")

local small = RateMeter.new(30, 2)
for _, rate in { 10, 20, 60, 60 } do small:Add(rate) end
check(small.Lowest == 15 and small.Last == 60, "a window of 2")
check(not pcall(RateMeter.new, 30, 0), "took a window of 0")

print(if #failed == 0 then "[MeterTest] ok" else "[MeterTest] FAIL: " .. table.concat(failed, " | "))
