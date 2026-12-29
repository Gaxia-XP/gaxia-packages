local failed = 0
local function check(what, got, want)
	if got ~= want then
		failed += 1
		harness.runServer(string.format("print(%q)", `[Hitbox] FAIL: {what}: got {got}, want {want}`))
	end
end

harness.advance(0.5)
local p = harness.join("Player1")
harness.advance(2)

local function client(source)
	return harness.runClient(p, [[
		local Shared = game:GetService("ReplicatedStorage").__GaxPkgs.Shared
		local Net, Chrono = require(Shared.NetService), require(Shared.Chrono)
	]] .. source)
end
local function id(path)
	return harness.runServer(`return {path}:GetAttribute("HitboxId")`)
end
local function now()
	return harness.runServer("return os.clock()")
end
local function swing(name)
	client(`Net.FireServer("Hitbox.Swing", "{name or "Sword"}", Chrono.GetClientClock())`)
end
local function hit(target, renderTime, clockShift)
	client(`Net.FireServer("Hitbox.Hit", require(Shared.HitboxChrono).PackHits(\{ \{ id = {target}, renderTime = {renderTime} \} \}), Chrono.GetClientClock() + ({clockShift or 0}))`)
	harness.advance(0.05)
end
-- Every hit and refusal since the last call, as text.
local function result()
	return harness.runServer([[
		local arena = _G.arena
		local text = table.concat(arena.hits, ",") .. "|" .. table.concat(arena.refused, ",")
		table.clear(arena.hits); table.clear(arena.refused)
		return text
	]])
end

-- Not registered with Chrono until this client says it runs Chrono.
local ENTITY = [[
	local Chrono = require(game:GetService("ReplicatedStorage").__GaxPkgs.Shared.Chrono)
	return Chrono.Holder.GetEntityFromPlayer(game.Players.Player1) ~= nil
]]
check("registered before Ready", harness.runServer(ENTITY), false)
client([[require(Shared.HitboxChrono).Start(); Net.FireServer("Hitbox.Ready")]])
harness.advance(1)
check("registered after Ready", harness.runServer(ENTITY), true)
check("the attack's settings reach clients", client([[return game:GetService("ReplicatedStorage").GaxiaHitboxAttacks.Sword:GetAttribute("Duration")]]), 0.15)
check("the character is tagged", client([[return game.Players.LocalPlayer.Character:HasTag("GaxiaHitbox")]]), true)

local TARGET, ENEMY = id("workspace.Target"), id("workspace.Enemy")
local ME = id("game.Players.Player1.Character")

local function crossed(renderAgo)
	-- the part passes the middle of the sword exactly `0.4` s before the hit is judged
	harness.runServer(`workspace:SetAttribute("CrossAt", {now() + 1})`)
	harness.advance(1 + 0.4 - 0.25)
	swing()
	harness.advance(0.25)
	hit(TARGET, now() - renderAgo)
	harness.advance(0.5)
	return result()
end
check("a hit at the time the player saw", crossed(0.4), "Player1>Target|")
check("the same hit at the current time", crossed(0), "|reach")
harness.runServer(`workspace:SetAttribute("CrossAt", {now() + 1})`)
harness.advance(1 + 0.5 - 0.25)
swing()
harness.advance(0.25)
hit(TARGET, now() - 5)
harness.advance(0.5)
check("a picture 5 s old is judged at 0.5 s", result(), "Player1>Target|")

-- One reason each.
swing("Spoon")
harness.advance(0.1)
check("unknown attack", result(), "|unknown")
swing()
harness.advance(0.1)
swing()
harness.advance(0.1)
check("too soon", result(), "|cooldown")
harness.advance(1)
hit(ENEMY, now())
check("long after the swing", result(), "|late")
swing()
harness.advance(0.02)
hit(ENEMY, now())
check("too early", result(), "|early")
harness.advance(0.15)
hit(ENEMY, now())
hit(ENEMY, now())
hit(ME, now())
hit(id("workspace.Far"), now())
hit(9999, now())
check("hit, then repeat, self, reach, untracked", result(), "Player1>Enemy|repeat,self,reach,untracked")
harness.advance(1)
harness.runServer([[workspace:SetAttribute("Disarmed", true)]])
swing()
harness.advance(0.25)
hit(ENEMY, now())
check("CanUse says no: there is no swing to hit with", result(), "|refused,no-swing")
harness.runServer([[workspace:SetAttribute("Disarmed", nil)]])
swing()
harness.advance(0.25)
harness.runServer([[workspace.Enemy.Humanoid.Health = 0]])
hit(ENEMY, now())
check("a dead target", result(), "|dead")
harness.runServer([[workspace.Enemy.Humanoid.Health = 100]])
harness.advance(1)

-- CanUse must not wait: hits that come meanwhile have no swing, and never count for the one before.
harness.runServer([[workspace:SetAttribute("Slow", true)]])
swing()
harness.advance(0.25)
hit(ENEMY, now())
check("a hit while CanUse waits", result(), "|no-swing")
harness.runServer([[workspace:SetAttribute("Slow", nil)]])
harness.advance(1)

-- 0 = Roblox moves it on that screen: judged where it is now.
harness.runServer(`workspace:SetAttribute("CrossAt", {now() + 1})`)
harness.advance(0.75)
swing()
harness.advance(0.25)
hit(TARGET, 0)
check("a hit without a render time", result(), "Player1>Target|")
harness.advance(1)

-- Out of the world (hidden, or kept for later): not hit.
harness.runServer([[workspace.Enemy.Parent = game.ReplicatedStorage]])
swing()
harness.advance(0.25)
hit(ENEMY, now())
check("an enemy that was put away", result(), "|untracked")
harness.runServer([[game.ReplicatedStorage.Enemy.Parent = workspace]])
harness.advance(1)

-- Numbers a client may not send are refused by Net.
swing()
harness.advance(0.25)
hit(ENEMY, "0/0")
check("NaN render time", result(), "|")
client([[Net.FireServer("Hitbox.Hit", buffer.create(7), Chrono.GetClientClock())]])
client([[Net.FireServer("Hitbox.Hit", 5, Chrono.GetClientClock())]])
harness.advance(0.1)
check("no list of hits", result(), "|")
harness.advance(1)

-- A callback that errors doesn't stop the next hit.
swing()
harness.advance(0.25)
harness.runServer([[workspace:SetAttribute("Boom", true)]])
hit(ENEMY, now())
harness.runServer(`workspace:SetAttribute("CrossAt", {now()})`)
harness.advance(0.05)
harness.advance(1)
swing()
harness.advance(0.25)
hit(ENEMY, now())
check("the hit after an error", result(), "Player1>Enemy|")
harness.advance(1)

-- Letting go keeps the enemy.
harness.runServer([[_G.arena.untrack()]])
harness.advance(0.5)
check("the enemy stays on the server", harness.runServer([[return workspace.Enemy.Parent == workspace]]), true)
check("the enemy stays on the client", client([[
	local enemy = workspace:FindFirstChild("Enemy")
	return enemy ~= nil and enemy.PrimaryPart.Position.Y < 100
]]), true)
check("no tag or id is left", harness.runServer([[return workspace.Enemy:HasTag("GaxiaHitbox") or workspace.Enemy:GetAttribute("HitboxId") ~= nil]]), false)
swing()
harness.advance(0.25)
hit(ENEMY, now())
check("an enemy let go", result(), "|untracked")
harness.runServer([[_G.arena.untrack()]]) -- twice is harmless
harness.advance(1)

-- A destroyed thing lets go by itself.
harness.runServer([[workspace.Target:Destroy()]])
harness.advance(0.2)
swing()
harness.advance(0.25)
hit(TARGET, now())
check("a destroyed target", result(), "|untracked")
harness.advance(1)

-- Respawn in the middle of a swing: the swing is gone, the new character is registered.
swing()
harness.advance(0.05)
harness.runServer([[game.Players.Player1:LoadCharacter()]])
harness.advance(0.25)
check("the new character has an id of its own", id("game.Players.Player1.Character") ~= ME, true)
harness.runServer([[_G.arena.untrack = require(game.ServerStorage.__GaxPkgs_Server).Hitbox.Track(workspace.Enemy)]])
ENEMY = id("workspace.Enemy")
hit(ENEMY, now())
check("a swing from before the respawn", result(), "|no-swing")
harness.advance(1)
check("registered again after a respawn", harness.runServer(ENTITY), true)
check("its character is in the world", harness.runServer([[return game.Players.Player1.Character.Parent == workspace]]), true)
harness.runServer([[_G.arena.refuses("tracking a player's character", function()
	require(game.ServerStorage.__GaxPkgs_Server).Hitbox.Track(game.Players.Player1.Character)
end)]])

swing()
harness.advance(0.1)
harness.leave(p)
harness.advance(1)
check("gone after leaving", harness.runServer([[
	local Chrono = require(game:GetService("ReplicatedStorage").__GaxPkgs.Shared.Chrono)
	return next(Chrono.Holder._playerChars) == nil
]]), true)
if failed == 0 then
	harness.runServer([[print("[Hitbox] ok")]])
end
