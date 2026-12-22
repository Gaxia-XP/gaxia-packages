-- (addxp-and-raid-shield) Prints "[Guards] ok" when every check passed, or one "[Guards] FAIL: …" line per failed check.
local Players = game:GetService("Players")
local GaxiaServer = require(game:GetService("ServerStorage").__GaxPkgs_Server)
local Level, Raid, Protection = GaxiaServer.Level, GaxiaServer.Raid, GaxiaServer.Protection

local failures: { string } = {}
local function check(ok: boolean, what: string): ()
	if not ok then
		table.insert(failures, what)
	end
end

while #Players:GetPlayers() < 2 do
	task.wait(0.1)
end
local a, b = Players:GetPlayers()[1], Players:GetPlayers()[2]
GaxiaServer.Data.WaitFor(a, 30)
GaxiaServer.Data.WaitFor(b, 30)

-- The curve errors after 100 calls in one AddXP, so a runaway loop fails the check instead of hanging.
local calls = 0
Level.SetCurve(function(_level: number): number
	calls += 1
	if calls > 100 then
		error("runaway level loop")
	end
	return 100
end)
local level, xp = Level.GetLevel(a), Level.GetXP(a)
for _, bad in { 0 / 0, math.huge, -math.huge, -5, 0 } do
	calls = 0
	local ok = pcall(Level.AddXP, a, bad)
	check(ok, `AddXP({bad}) looped`)
	check(Level.GetLevel(a) == level and Level.GetXP(a) == xp, `AddXP({bad}) changed level/xp to {Level.GetLevel(a)}/{Level.GetXP(a)}`)
end
calls = 0
Level.AddXP(a, 250)
check(Level.GetLevel(a) == level + 2 and Level.GetXP(a) == 50, "AddXP(250) did not give two levels and 50 XP")

-- Raid shield
local revenge = GaxiaServer.Config.Raid.RevengeProtection
for _, success in { false, true } do
	Protection.Clear(b)
	GaxiaServer.Cooldown.Clear(`Raid:{a.UserId}`)
	local id = Raid.Start(a, b)
	check(id ~= nil, "raid did not start")
	if id then
		Protection.Grant(b, 86400)
		Raid.Resolve(id, success)
		check(Protection.GetRemaining(b) > 86000, `Resolve({success}) cut a 24 h shield to {Protection.GetRemaining(b)}`)
	end
end

-- A shorter shield (or none) still becomes the revenge shield.
Protection.Clear(b)
local c, d = b, a -- b has not raided yet, so there is no cooldown
Protection.Clear(d)
local id = Raid.Start(c, d)
check(id ~= nil, "second raid did not start")
if id then
	Raid.Resolve(id, false)
	check(math.abs(Protection.GetRemaining(d) - revenge) <= 2, `no revenge shield: {Protection.GetRemaining(d)}`)
end

if #failures == 0 then
	print("[Guards] ok")
else
	for _, f in failures do
		print(`[Guards] FAIL: {f}`)
	end
end
