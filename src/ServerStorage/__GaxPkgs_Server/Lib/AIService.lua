--!strict
-- ─────────────────────────────────────────────────────────────
-- AIService.lua
-- Location: ServerStorage/__GaxPkgs_Server/Lib/AIService
-- Purpose : NPC locomotion over PathfindingService. The framework had Raycaster
--           but no pathfinding, so every game re-wrote ComputeAsync + waypoint-
--           walking + jump handling + "stop the current move" bookkeeping (raid
--           attackers, roaming mobs, escort NPCs). AIService wraps it: ComputePath
--           for a route, MoveTo to walk it (handles Jump waypoints, cancellable),
--           Roam for wander, Follow to chase a moving target, Stop to halt. A
--           per-model token makes a new command cleanly cancel the previous one.
--
-- Access  : Gaxia.AI  (server)
--   Gaxia.AI.MoveTo(npcModel, Vector3.new(0,5,40))
--   local stop = Gaxia.AI.Roam(npcModel, spawnPos, 30)   ;  stop()
--   Gaxia.AI.Follow(npcModel, player.Character)
-- ─────────────────────────────────────────────────────────────
local PathfindingService = game:GetService("PathfindingService")
local ReplicatedStorage  = game:GetService("ReplicatedStorage")

-- ── Dependencies ──
local Shared    = ReplicatedStorage.__GaxPkgs.Shared
local Signal    = require(Shared.Signal)
local Lifecycle = require(script.Parent.ServiceLifecycle)

-- ── Types ──
-- PathfindingService:CreatePath agent parameters (AgentRadius, AgentHeight,
-- AgentCanJump, AgentCanClimb, WaypointSpacing, Costs, ...), passed through as-is.
export type AgentParams = { [string]: any }

local DEFAULT_AGENT: AgentParams = {
	AgentRadius = 2,
	AgentHeight = 5,
	AgentCanJump = true,
	WaypointSpacing = 4,
}

local AIService = {}

-- (model, target) after MoveTo walks the whole route (not when cancelled), or when Follow
-- gets within StopDistance
AIService.OnReached = Signal.new() :: Signal.Signal<Model, Vector3>

-- One active movement token per model; replacing it cancels the prior walk.
local activeTokens: { [Model]: {} } = setmetatable({}, { __mode = "k" }) :: any
-- Commands are numbered. A path takes time to compute, and the old walk goes on meanwhile:
-- the new path is dropped when a newer command started walking, or Stop came, first.
local commandCount = 0
local lastCommand: { [Model]: number } = setmetatable({}, { __mode = "k" }) :: any

-- Follow computes a new path once the target is this far (studs) from where the current one leads.
local REPATH_DISTANCE: number = 2

-- ── Helpers ──

local function getHumanoid(model: Model): Humanoid?
	return model:FindFirstChildWhichIsA("Humanoid")
end

local function getRoot(model: Model): BasePart?
	return model.PrimaryPart or (model:FindFirstChild("HumanoidRootPart") :: BasePart?)
end

-- ── PathfindingService wrapper ──

-- Returns the waypoint list (or nil) + the PathStatus name. Pure-ish: no model,
-- just geometry — easy to assert on.
function AIService.ComputePath(from: Vector3, to: Vector3, agentParams: AgentParams?): ({ PathWaypoint }?, string)
	local path = PathfindingService:CreatePath(agentParams or DEFAULT_AGENT)
	local ok, err = pcall(function()
		path:ComputeAsync(from, to)
	end)
	if not ok then
		return nil, `error: {tostring(err)}`
	end
	if path.Status ~= Enum.PathStatus.Success then
		return nil, path.Status.Name
	end
	return path:GetWaypoints(), "Success"
end

-- ── Mover ──

-- Roblox gives up on a waypoint after 8 s. A model that got this much closer (studs) in that
-- time is slow and walks on; otherwise it is stuck.
local STUCK_DISTANCE: number = 1

-- Walks `waypoints` until the end (true), or until `token` is replaced or the model is
-- stuck (false).
local function walkRoute(model: Model, hum: Humanoid, target: Vector3, waypoints: { PathWaypoint }, token: {}): boolean
	for i, wp in ipairs(waypoints) do
		if i == 1 and #waypoints > 1 then
			continue -- where the path started: a model that kept walking would turn back
		end
		if activeTokens[model] ~= token then
			return false -- cancelled mid-route
		end
		if wp.Action == Enum.PathWaypointAction.Jump then
			hum:ChangeState(Enum.HumanoidStateType.Jumping)
		end
		while true do
			local root = getRoot(model)
			local before = if root then (wp.Position - root.Position).Magnitude else 0
			hum:MoveTo(wp.Position)
			local reached = hum.MoveToFinished:Wait()
			if activeTokens[model] ~= token then
				return false -- cancelled mid-route
			end
			if reached then
				break
			end
			root = getRoot(model)
			if not root or before - (wp.Position - root.Position).Magnitude < STUCK_DISTANCE then
				activeTokens[model] = nil
				return false
			end
		end
	end

	if activeTokens[model] == token then
		activeTokens[model] = nil
		AIService.OnReached:Fire(model, target)
		return true
	end
	return false
end

-- Computes the path (yields) and replaces the model's current walk with it. Returns
-- walk(), which yields until the route ends (true) or is cancelled (false), and the walk's
-- token; nil when there is no path, or a newer command or Stop came first.
local function startRoute(model: Model, target: Vector3, agentParams: AgentParams?): ((() -> boolean)?, {}?)
	local hum = getHumanoid(model)
	local root = getRoot(model)
	if not hum or not root then
		return nil, nil
	end
	commandCount += 1
	local command = commandCount
	local waypoints = AIService.ComputePath(root.Position, target, agentParams)
	if not waypoints or (lastCommand[model] or 0) > command then
		return nil, nil
	end
	lastCommand[model] = command

	local token = {}
	activeTokens[model] = token
	return function(): boolean
		return walkRoute(model, hum, target, waypoints, token)
	end, token
end

-- Walk `model` to `target`, following the path. Yields until arrival, an 8s
-- per-waypoint Humanoid timeout, or cancellation (Stop / a newer command).
-- Returns true if the route completed.
function AIService.MoveTo(model: Model, target: Vector3, agentParams: AgentParams?): boolean
	local walk = startRoute(model, target, agentParams)
	return walk ~= nil and walk()
end

-- Halt the model's current movement.
function AIService.Stop(model: Model): ()
	activeTokens[model] = nil
	commandCount += 1
	lastCommand[model] = commandCount
	local hum = getHumanoid(model)
	local root = getRoot(model)
	if hum and root then
		hum:MoveTo(root.Position) -- cancel the in-flight MoveTo target
	end
end

function AIService.IsMoving(model: Model): boolean
	return activeTokens[model] ~= nil
end

-- ── Roam: wander within `radius` of `center` ──
function AIService.Roam(model: Model, center: Vector3, radius: number): () -> ()
	local stopped = false
	local rng = Random.new()
	task.spawn(function()
		while not stopped and model.Parent do
			local angle = rng:NextNumber(0, math.pi * 2)
			local dist = rng:NextNumber(0, radius)
			local target = center + Vector3.new(math.cos(angle) * dist, 0, math.sin(angle) * dist)
			AIService.MoveTo(model, target)
			if stopped then
				break
			end
			task.wait(rng:NextNumber(1, 3))
		end
	end)
	return function()
		stopped = true
		AIService.Stop(model)
	end
end

-- ── Follow: chase a moving target part/model ──
-- Every `Interval` seconds (default 0.5) the model gets a new path when the target moved,
-- also while it is still walking the old one. Within `StopDistance` studs (default 6) it
-- stops and OnReached fires; it walks again when the target moves away. Returns stop().
function AIService.Follow(model: Model, target: Instance, opts: { Interval: number?, StopDistance: number? }?): () -> ()
	local stopped = false
	local interval = (opts and opts.Interval) or 0.5
	local stopDist = (opts and opts.StopDistance) or 6
	-- Follow's own current walk (another command may have replaced it) and where it leads.
	local ownToken: {}? = nil
	local pathGoal = Vector3.zero
	task.spawn(function()
		while not stopped and model.Parent do
			local tp: BasePart? = nil
			if target:IsA("Model") then
				tp = target.PrimaryPart or (target:FindFirstChild("HumanoidRootPart") :: BasePart?)
			elseif target:IsA("BasePart") then
				tp = target
			end
			local root = getRoot(model)
			if tp and root then
				local goal = tp.Position
				local moving = ownToken ~= nil and activeTokens[model] == ownToken
				if (goal - root.Position).Magnitude <= stopDist then
					if moving then
						AIService.Stop(model)
						AIService.OnReached:Fire(model, goal)
					end
				elseif not moving or (goal - pathGoal).Magnitude > REPATH_DISTANCE then
					local walk, token = startRoute(model, goal)
					if walk then
						ownToken = token
						pathGoal = goal
						task.spawn(walk)
					end
				end
			end
			task.wait(interval)
		end
	end)
	return function()
		stopped = true
		AIService.Stop(model)
	end
end

-- Pure library: nothing to set up. Registered so Features / IsEnabled know it.
Lifecycle.Define(AIService, {
	Name = "AI",
	Needs = {},
})

return AIService
