--!strict
-- ─────────────────────────────────────────────────────────────
-- Module:   SoftShutdownController
-- Location: ReplicatedStorage/__GaxPkgs/Client/SoftShutdownController
-- Purpose:  The player's half of GaxiaServer.SoftShutdown: tells the game's own screen
--           that the player is being moved for an update, so the short black screen does
--           not look like a crash. It reads an attribute, not a remote: a waiting server
--           starts nothing of the game, so the game's remotes don't exist there.
--
-- Access  : Gaxia.SoftShutdown  (client)
--   Gaxia.SoftShutdown.OnMoving(function(stage) … end)
-- ─────────────────────────────────────────────────────────────
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService        = game:GetService("RunService")

-- "Leaving": this server closes and the player is being moved out. "Waiting": the player is in the
-- waiting server and goes back to the game in a few seconds.
export type Stage = "Leaving" | "Waiting"

export type SoftShutdownControllerType = {
	GetStage : () -> Stage?,
	OnMoving : (fn: (stage: Stage) -> ()) -> () -> (),
}

-- Client-only: the server's half is GaxiaServer.SoftShutdown.
if not RunService:IsClient() then
	return ({} :: any) :: SoftShutdownControllerType
end

local STAGE : string = "GaxiaSoftShutdown" -- the attribute SoftShutdownService sets on ReplicatedStorage
local STAGES : { [string]: Stage } = { Leaving = "Leaving" :: Stage, Waiting = "Waiting" :: Stage }

local SoftShutdownController = {}

-- What is happening now; nil while nobody is being moved.
function SoftShutdownController.GetStage(): Stage?
	return STAGES[tostring(ReplicatedStorage:GetAttribute(STAGE))]
end

-- Runs `fn(stage)` when the moving starts, and at once when it already has. Returns a function
-- that stops listening.
function SoftShutdownController.OnMoving(fn: (stage: Stage) -> ()): () -> ()
	local function tell(): ()
		local stage : Stage? = SoftShutdownController.GetStage()
		if stage then
			fn(stage)
		end
	end
	local connection = ReplicatedStorage:GetAttributeChangedSignal(STAGE):Connect(tell)
	task.spawn(tell)
	return function()
		connection:Disconnect()
	end
end

return SoftShutdownController :: SoftShutdownControllerType
