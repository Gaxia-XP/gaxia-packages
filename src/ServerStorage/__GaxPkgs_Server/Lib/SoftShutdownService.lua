--!strict
-- ─────────────────────────────────────────────────────────────
-- SoftShutdownService.lua
-- Location: ServerStorage/__GaxPkgs_Server/Lib/SoftShutdownService
-- Purpose : Updates without disconnects. When this server closes (Restart servers for
--           an update), its players are moved to one reserved server, which already runs
--           the new version, and from there back to the public game a few seconds later.
--           GaxiaServer.Teleport does the teleports.
--
-- Access  : GaxiaServer.SoftShutdown  (server)
--   GaxiaServer.SoftShutdown.Start()
--   if GaxiaServer.SoftShutdown.IsWaitingServer() then return end -- start no game here
-- Clients read what is happening through Gaxia.SoftShutdown (Client/SoftShutdownController).
--
-- A player who is being moved carries a mark in their teleport data, so other reserved
-- servers of the game (a match, a dungeon) are never taken for a waiting server.
-- ─────────────────────────────────────────────────────────────
local Players           = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService        = game:GetService("RunService")

-- ── Dependencies (static requires only; see playbooks/framework) ──
local Lifecycle = require(script.Parent.ServiceLifecycle)
local Teleport  = require(script.Parent.TeleportService)

-- ── Types ──

-- "Leaving" = this server closes and everybody is being moved out; "Waiting" = this is the
-- waiting server and everybody goes back to the public game.
export type Stage = "Leaving" | "Waiting"

export type Options = {
	HoldSeconds: number?, -- how long the waiting server keeps a player before sending them back (default 5)
	MaxWait: number?, -- a closing server waits this long for its players to leave (default 25; Roblox allows 30)
	RetryAfter: number?, -- pause before another try after a teleport was refused (default 2)
	OnMoving: ((stage: Stage) -> ())?, -- once, when the moving starts: save, stop the round. On its own thread
}

-- What moves the players. Replace it to test in Studio, where Roblox does not teleport.
export type Transport = {
	Reserve: () -> string?, -- the access code of a new reserved server, nil when Roblox gives none
	ToWaiting: (players: { Player }, code: string) -> boolean, -- true once Roblox accepted it
	ToPublic: (player: Player) -> boolean,
}

local SoftShutdownService = {}

-- ── Constants ──
local MARK          : string = "GaxiaSoftShutdown" -- key in the teleport data of a moved player
local STAGE         : string = "GaxiaSoftShutdown" -- attribute on ReplicatedStorage: a remote would have to exist before clients listen
local GROUP_LIMIT   : number = 50 -- players in one TeleportAsync call
local RESEND_LEAVE  : number = 8 -- s after Roblox accepted a teleport: whoever is still here is sent again
local RESEND_RETURN : number = 15
local POLL          : number = 0.25

-- ── State ──
local started = false
local leaving = false
local waitingServer : boolean? = nil -- known once the first player has arrived
local options : Options = {}

local realTransport : Transport = {
	Reserve = function(): string?
		local code, _, problem = Teleport.ReserveServer(game.PlaceId)
		if code == nil then
			warn(`[SoftShutdown] Roblox gave no waiting server: {problem}`)
		end
		return code
	end,
	ToWaiting = function(players: { Player }, code: string): boolean
		return (Teleport.ToPrivate(players, game.PlaceId, code, { Data = { [MARK] = true } }))
	end,
	ToPublic = function(player: Player): boolean
		return (Teleport.To(player, game.PlaceId))
	end,
}
local transport : Transport = realTransport

-- ── Helpers ──

local function setStage(stage: Stage): ()
	if ReplicatedStorage:GetAttribute(STAGE) == stage then
		return
	end
	ReplicatedStorage:SetAttribute(STAGE, stage)
	local onMoving = options.OnMoving
	if onMoving then
		task.spawn(onMoving, stage)
	end
end

local function wasMoved(player: Player): boolean
	local data = Teleport.GetArrivingData(player)
	return typeof(data) == "table" and data[MARK] == true
end

-- ── Public API ──

-- True in a reserved server that nobody owns: a waiting server, or one the game reserved itself
-- for a match. Never waits, so ServerStorage.GaxiaFeatures can use it.
function SoftShutdownService.IsReservedServer(): boolean
	return game.PrivateServerId ~= "" and game.PrivateServerOwnerId == 0
end

-- True when this server only holds players until they go back to the public game: start no round
-- and load no player data in it. In a reserved server it waits (yields) for the first player, who
-- brings the answer; everywhere else it answers false at once.
function SoftShutdownService.IsWaitingServer(): boolean
	if not SoftShutdownService.IsReservedServer() then
		return false
	end
	if waitingServer == nil then
		local first = Players:GetPlayers()[1] or Players.PlayerAdded:Wait()
		waitingServer = wasMoved(first)
	end
	return waitingServer == true
end

-- Replaces what moves the players (any of the three functions); nil puts Roblox's teleports back.
-- For tests: teleports do nothing in Studio.
function SoftShutdownService.SetTransport(custom: { Reserve: (() -> string?)?, ToWaiting: ((players: { Player }, code: string) -> boolean)?, ToPublic: ((player: Player) -> boolean)? }?): ()
	transport = {
		Reserve = custom and custom.Reserve or realTransport.Reserve,
		ToWaiting = custom and custom.ToWaiting or realTransport.ToWaiting,
		ToPublic = custom and custom.ToPublic or realTransport.ToPublic,
	}
end

-- Moves everybody to one waiting server and yields until they have left, or MaxWait has passed.
-- True when everybody left. Refused teleports are tried again. Start calls it when the server closes.
function SoftShutdownService.MoveOut(): boolean
	if leaving then
		return false
	end
	if #Players:GetPlayers() == 0 then
		return true
	end
	leaving = true
	setStage("Leaving")

	local deadline = os.clock() + (options.MaxWait or 25)
	local retryAfter = options.RetryAfter or 2
	local code : string? = nil
	local reserveAt = 0
	local reserving = false
	local sendAt : { [Player]: number } = {} -- when to send this player (again)

	local function send(group: { Player }, accessCode: string): ()
		for _, player in group do
			sendAt[player] = math.huge -- until Roblox answers
		end
		task.spawn(function()
			local ok, accepted = pcall(transport.ToWaiting, group, accessCode)
			if not ok then
				warn(`[SoftShutdown] moving players failed: {accepted}`)
			end
			local again = os.clock() + (if ok and accepted then RESEND_LEAVE else retryAfter)
			for _, player in group do
				sendAt[player] = again
			end
		end)
	end

	while os.clock() < deadline do
		local players = Players:GetPlayers()
		if #players == 0 then
			break
		end
		if code == nil then
			if not reserving and os.clock() >= reserveAt then
				reserving = true
				task.spawn(function()
					local ok, result = pcall(transport.Reserve)
					code = if ok then result else nil
					reserveAt = os.clock() + retryAfter
					reserving = false
				end)
			end
		end
		if code ~= nil then
			local group : { Player } = {}
			for _, player in players do
				if os.clock() >= (sendAt[player] or 0) then
					table.insert(group, player)
					if #group == GROUP_LIMIT then
						send(group, code)
						group = {}
					end
				end
			end
			if #group > 0 then
				send(group, code)
			end
		end
		task.wait(POLL)
	end
	leaving = false
	return #Players:GetPlayers() == 0
end

-- In a waiting server: holds the player for HoldSeconds, then sends them to the public game, again
-- and again until they are gone. Yields. Start calls it for everybody who was moved.
function SoftShutdownService.ReturnToPublic(player: Player): ()
	setStage("Waiting")
	task.wait(options.HoldSeconds or 5)
	while player.Parent == Players do
		local ok, accepted = pcall(transport.ToPublic, player)
		task.wait(if ok and accepted then RESEND_RETURN else options.RetryAfter or 2)
	end
end

-- Turns it on. Call it once, at the top of the first server Script: from then on a closing server
-- moves its players, and a waiting server sends them back. Does not yield.
function SoftShutdownService.Start(startOptions: Options?): ()
	if started then
		warn("[SoftShutdown] Start was called twice; the second call does nothing")
		return
	end
	started = true
	options = startOptions or {}

	if SoftShutdownService.IsReservedServer() then
		local function onPlayer(player: Player): ()
			if wasMoved(player) then
				waitingServer = true
				SoftShutdownService.ReturnToPublic(player)
			end
		end
		Players.PlayerAdded:Connect(onPlayer)
		for _, player in Players:GetPlayers() do
			task.spawn(onPlayer, player)
		end
	end

	game:BindToClose(function(reason: Enum.CloseReason?)
		if RunService:IsStudio() or reason == Enum.CloseReason.ServerEmpty or waitingServer then
			return
		end
		SoftShutdownService.MoveOut()
	end)
end

-- Pure API: nothing happens before the game calls Start.
Lifecycle.Define(SoftShutdownService, {
	Name = "SoftShutdown",
	Needs = {},
})

return SoftShutdownService
