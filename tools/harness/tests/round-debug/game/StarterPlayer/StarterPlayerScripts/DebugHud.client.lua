-- (round-debug) Client side: while the server's Debug.Freeze holds "Plot_1", the view's
-- TimeLeft() shows the frozen time left (the server's round:TimeLeft()) and does not move.
-- Prints "[DebugHud] ok", or one "[DebugHud] FAIL: …" line per failed check.
local Gaxia = require(game:GetService("ReplicatedStorage").__GaxPkgs)

local failures: { string } = {}
local function check(ok: boolean, what: string): ()
	if not ok then
		table.insert(failures, what)
	end
end

local view = Gaxia.Round.Watch("Plot_1")
check(view ~= nil, "Watch(\"Plot_1\") returned nil")
if view ~= nil then
	local waited = 0
	while not view:Get().frozen and waited < 8 do
		waited += task.wait()
	end
	check(view:Get().frozen, "the view never showed Frozen")
	task.wait(0.1)
	local serverLeft = workspace:GetAttribute("FrozenLeft")
	local left = view:TimeLeft()
	check(view:Get().endsAt == nil, `endsAt is {tostring(view:Get().endsAt)} while frozen`)
	check(typeof(serverLeft) == "number" and math.abs(left - serverLeft) < 0.01, `TimeLeft is {left} while frozen, the server's is {tostring(serverLeft)}`)
	task.wait(1)
	check(math.abs(view:TimeLeft() - left) < 0.01, `TimeLeft moved from {left} to {view:TimeLeft()} while frozen`)
end
if #failures == 0 then
	print("[DebugHud] ok")
else
	for _, f in failures do
		print(`[DebugHud] FAIL: {f}`)
	end
end
