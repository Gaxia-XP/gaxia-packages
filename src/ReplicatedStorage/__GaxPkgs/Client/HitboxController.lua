--!strict
-- ─────────────────────────────────────────────────────────────
-- Module:   HitboxController
-- Location: ReplicatedStorage/__GaxPkgs/Client/HitboxController
-- Purpose:  The player's half of GaxiaServer.Hitbox: finds what an attack touches on
--           this player's own screen and tells the server which thing and when. The
--           server checks it and decides. Animation, sound and effects are the game's.
--           Loaded at spawn (Features.lua) where the server runs Hitbox, so that every
--           player's position is shared through Chrono, also of players who never swing.
-- ─────────────────────────────────────────────────────────────

-- ── Services ──
local CollectionService = game:GetService("CollectionService")
local Players           = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService        = game:GetService("RunService")

-- ── Dependencies ──
local Shared       = script.Parent.Parent.Shared
local Chrono       = require(Shared.Chrono)
local HitboxChrono = require(Shared.HitboxChrono)
local HitboxMath   = require(Shared.HitboxMath)
local Net          = require(Shared.NetService)

export type HitboxControllerType = {
	Swing : (name: string) -> boolean,
}

-- Client-only: the server's half is GaxiaServer.Hitbox.
if not RunService:IsClient() then
	return ({} :: any) :: HitboxControllerType
end

-- ── Constants ──
local AGE_INTERVAL : number = 0.5 -- s between two reports of how old this screen's picture is

-- ── State ──
local nextAt : { [string]: number } = {}
local running : RBXScriptConnection? = nil -- the swing that is still looking for hits

local HitboxController = {}

-- ── Helpers ──

-- Where a thing is on this screen, and the render time that tells the server when that was
-- (0 when Roblox, not Chrono, moves it).
local function seen(thing: Instance, root: BasePart): (CFrame, number)
	local entity = Chrono.Holder.GetEntityFromModel(thing :: any)
	if entity and not entity.paused then
		local renderTime = Chrono.Entity.GetTargetRenderTime(entity)
		-- Not the part: Chrono moves parts that are off screen only now and then.
		local pose = if renderTime > 0 then Chrono.Entity.GetAt(entity, renderTime) else nil
		if pose then
			return pose, renderTime
		end
	end
	return root.CFrame, 0
end

-- The moment of the server's clock that this screen shows now; nil with nothing to tell it by.
local function serverRenderTime(): number?
	for _, thing in CollectionService:GetTagged(HitboxChrono.TAG) do
		local entity = Chrono.Holder.GetEntityFromModel(thing :: any)
		if entity and not entity.networkOwner and not entity.paused then
			local renderTime = Chrono.Entity.GetTargetRenderTime(entity)
			if renderTime > 0 then
				return renderTime
			end
		end
	end
	return nil
end

-- ── Public API ──

-- Swings an attack the server defined with GaxiaServer.Hitbox.Define. False when there is no such
-- attack, it is cooling down, or the player has no living character: play the animation only on true.
function HitboxController.Swing(name: string): boolean
	local attacks = ReplicatedStorage:FindFirstChild(HitboxChrono.ATTACKS)
	local attack = attacks and attacks:FindFirstChild(name)
	local character = Players.LocalPlayer.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local myRoot = character and HitboxChrono.RootOf(character)
	local startedAt = os.clock()
	if not attack or not humanoid or humanoid.Health <= 0 or not myRoot or startedAt < (nextAt[name] or 0) then
		return false
	end
	local size = attack:GetAttribute("Size") :: Vector3
	local offset = attack:GetAttribute("Offset") :: CFrame
	local delay = attack:GetAttribute("Delay") :: number
	local lastMoment = delay + attack:GetAttribute("Duration") :: number
	nextAt[name] = startedAt + attack:GetAttribute("Cooldown") :: number
	-- The server times hits by this clock. It moves once a frame, so os.clock() can run ahead of it.
	local swungAt = Chrono.GetClientClock()
	Net.FireServer("Hitbox.Swing", name, swungAt)

	if running then
		running:Disconnect()
	end
	local reported : { [number]: boolean } = {}
	local connection : RBXScriptConnection
	connection = RunService.PostSimulation:Connect(function()
		local clock = Chrono.GetClientClock()
		local elapsed = clock - swungAt
		if elapsed < delay then
			return
		end
		-- The first frame after the delay always looks, however short the attack is.
		if elapsed >= lastMoment or not myRoot.Parent or humanoid.Health <= 0 then
			connection:Disconnect()
		end
		if not myRoot.Parent or humanoid.Health <= 0 then
			return
		end
		local box = myRoot.CFrame * offset
		local hits : { HitboxChrono.Hit } = {}
		for _, thing in CollectionService:GetTagged(HitboxChrono.TAG) do
			local id, itsSize = thing:GetAttribute("HitboxId") :: number?, thing:GetAttribute("HitboxSize") :: Vector3?
			local root = HitboxChrono.RootOf(thing)
			if thing == character or not id or not itsSize or not root or reported[id] then
				continue
			end
			local pose, renderTime = seen(thing, root)
			local itsOffset = (thing:GetAttribute("HitboxOffset") :: CFrame?) or CFrame.identity
			if HitboxMath.BoxesOverlap(box, size, pose * itsOffset, itsSize) then
				reported[id] = true
				table.insert(hits, { id = id, renderTime = renderTime })
				if #hits == HitboxChrono.MAX_HITS then
					Net.FireServer("Hitbox.Hit", HitboxChrono.PackHits(hits), clock)
					hits = {}
				end
			end
		end
		if #hits > 0 then
			Net.FireServer("Hitbox.Hit", HitboxChrono.PackHits(hits), clock)
		end
	end)
	running = connection
	return true
end

-- ── Start ──
HitboxChrono.Start()
-- On its own thread: it waits for the remote, and a module loaded through Gaxia.* must not wait.
task.spawn(function()
	Net.FireServer("Hitbox.Ready")
	-- The server judges traps and NPC attacks by this.
	while true do
		task.wait(AGE_INTERVAL)
		local renderTime = serverRenderTime()
		if renderTime then
			Net.FireServer("Hitbox.Age", renderTime)
		end
	end
end)

return HitboxController :: HitboxControllerType
