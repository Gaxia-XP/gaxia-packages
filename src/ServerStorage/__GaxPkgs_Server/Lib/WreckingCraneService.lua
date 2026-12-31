--!strict
-- ─────────────────────────────────────────────────────────────
-- WreckingCraneService.lua
-- Location: ServerStorage/__GaxPkgs_Server/Lib/WreckingCraneService
-- Purpose : A crane with a ball on a rope, driven by a player or by the server. The driver
--           turns the arm, pulls the rope in or lets it out, and pushes the ball. The
--           server moves everything; a client only sends the state of its stick, and those
--           numbers are checked. Without news from the driver the crane stops turning.
--
-- Access  : GaxiaServer.WreckingCrane  (server)
--   local crane = GaxiaServer.WreckingCrane.new({ Hub = hub, Tip = tip, Ball = ball, Rope = rope })
--   crane:Take(player) ; crane:Input(player, turn, hoist, swing) ; crane:Release()
--   crane.BeforePhysics:Connect(function(ball, dt) wall:HitAhead(ball, dt) end)
-- The controls are Gaxia.WreckingCrane.StartControls (Client/WreckingCraneController).
-- ─────────────────────────────────────────────────────────────
local Players           = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService        = game:GetService("RunService")

-- ── Dependencies (static requires only; see playbooks/framework) ──
local Shared    = ReplicatedStorage.__GaxPkgs.Shared
local Signal    = require(Shared.Signal)
local Trove     = require(Shared.Trove)
local Lifecycle = require(script.Parent.ServiceLifecycle)

-- ── Types ──

export type Options = {
	-- The parts. Hub is anchored and turns; everything else of the arm is welded to it and not anchored.
	Hub: BasePart,
	Tip: BasePart, -- where the rope hangs, welded to the hub
	Ball: BasePart, -- not welded to anything
	Rope: RopeConstraint, -- from an attachment in Tip to one in Ball
	LookAt: Vector3?, -- the arm points here at angle 0 (default: where it points now)
	Pivot: Vector3?, -- the arm turns around the upright line through here (default: the middle of Hub)

	TurnLimit: number?, -- degrees to each side of angle 0 (default 65; 360 or more = all the way round)
	TurnSpeed: number?, -- degrees per second (default 24)
	TurnAccel: number?, -- degrees per second, per second (default 60)
	ParkAngle: number?, -- where the arm waits without a driver (default 0; positive = to the right)
	RopeMin: number?, -- studs (default 12)
	RopeMax: number?, -- studs (default 56)
	RopeSpeed: number?, -- studs per second (default 10)
	SwingPush: number?, -- studs per second that one swing adds to the ball (default 18)
	SwingCooldown: number?, -- seconds (default 1.5)
	MaxBallSpeed: number?, -- studs per second (default 75)
	AirDrag: number?, -- share of the ball's speed lost per second (default 0.06)
	InputTimeout: number?, -- seconds without input before the stick counts as let go (default 1)
}

export type Crane = {
	-- (ball, dt) in every physics step before the engine moves it, while the ball hangs free: check here what it hits
	BeforePhysics: Signal.Signal<BasePart, number>,
	Take: (self: Crane, driver: Player?) -> (),
	Input: (self: Crane, player: Player, turn: any, hoist: any, swing: any) -> boolean,
	Drive: (self: Crane, turn: number, hoist: number, swing: boolean?) -> (),
	SteerTo: (self: Crane, target: Vector3, eagerness: number?) -> (),
	Release: (self: Crane) -> (),
	Park: (self: Crane) -> (),
	GetDriver: (self: Crane) -> Player?,
	IsServerDriven: (self: Crane) -> boolean,
	GetIdleTime: (self: Crane) -> number,
	GetState: (self: Crane) -> { Angle: number, RopeLength: number, Tip: Vector3 },
	Destroy: (self: Crane) -> (),
}

type Driver = "none" | "player" | "server"

local WreckingCraneService = {}

-- ── Constants ──
local STILL       : number = 5 -- studs/s; a ball slower than this is pushed straight out from the crane
local AIM         : number = 15 -- degrees; SteerTo swings only when the arm points about at the target
local EASE        : number = 12 -- degrees; SteerTo slows the turn down this close to the target
local STUCK_SPEED : number = 4 -- studs/s; SteerTo pulls up a ball that rests on something ...
local STUCK_AFTER : number = 1.5 -- ... for this many seconds ...
local STUCK_HOIST : number = 1.2 -- ... for this long

-- ── Helpers ──

local function isStick(value: any): boolean
	return type(value) == "number" and value >= -1 and value <= 1 -- false for NaN
end

local function clampStick(value: number): number
	return if value ~= value then 0 else math.clamp(value, -1, 1)
end

local function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

-- ── A crane ──

-- Takes over a crane model that stands in the Workspace, and parks it.
function WreckingCraneService.new(options: Options): Crane
	local hub, ball, rope = options.Hub, options.Ball, options.Rope
	assert(hub.Anchored, "[WreckingCrane] Hub must be anchored, and the rest of the arm welded to it")
	assert(not options.Tip.Anchored or options.Tip == hub, "[WreckingCrane] Tip must not be anchored: weld it to Hub")
	local turnLimit = options.TurnLimit or 65
	local turnSpeed = options.TurnSpeed or 24
	local turnAccel = options.TurnAccel or 60
	local parkAngle = options.ParkAngle or 0
	local ropeMin = options.RopeMin or 12
	local ropeMax = math.max(ropeMin, options.RopeMax or 56)
	local ropeSpeed = options.RopeSpeed or 10
	local swingPush = options.SwingPush or 18
	local swingCooldown = options.SwingCooldown or 1.5
	local maxBallSpeed = options.MaxBallSpeed or 75
	local airDrag = options.AirDrag or 0.06
	local inputTimeout = options.InputTimeout or 1
	local allRound = turnLimit >= 360

	-- The arm at angle 0, and the hub and the tip as seen from it. The tip is worked out, not read: a
	-- welded part may follow a moment later.
	local pivot = options.Pivot or hub.Position
	local ahead = flat(if options.LookAt then options.LookAt - pivot else options.Tip.Position - pivot)
	assert(ahead.Magnitude > 0.01, "[WreckingCrane] cannot tell where the arm points: give LookAt")
	local now0 = CFrame.lookAt(pivot, pivot + flat(options.Tip.Position - pivot))
	if flat(options.Tip.Position - pivot).Magnitude < 0.01 then
		now0 = CFrame.lookAt(pivot, pivot + ahead)
	end
	local zero = CFrame.lookAt(pivot, pivot + ahead)
	local hubOffset = now0:ToObjectSpace(hub.CFrame)
	local tipOffset = now0:PointToObjectSpace(options.Tip.Position)

	local trove = Trove.new()
	local driver : Driver = "none"
	local driverPlayer : Player? = nil
	local angle, angleSpeed = parkAngle, 0
	local length = ropeMin
	local stickTurn, stickHoist = 0, 0
	local stickAt, activeAt, swungAt = 0, 0, -math.huge
	local slowSince, hoistUntil = math.huge, 0 -- SteerTo: a ball that rests on something
	local destroyed = false

	local self = {
		BeforePhysics = Signal.new() :: Signal.Signal<BasePart, number>,
	}

	local function armFrame(): CFrame
		return zero * CFrame.Angles(0, -math.rad(angle), 0)
	end
	local function tipPosition(): Vector3
		return (armFrame() * CFrame.new(tipOffset)).Position
	end
	local function applyArm(): ()
		hub.CFrame = armFrame() * hubOffset -- one CFrame per step: only the hub is sent to the clients
	end

	local function setStick(turn: number, hoist: number, swing: boolean): ()
		local now = os.clock()
		stickTurn, stickHoist, stickAt = turn, hoist, now
		if swing and now - swungAt >= swingCooldown and not ball.Anchored then
			swungAt = now
			-- Along the way the ball already moves, or straight out from the crane when it hangs still.
			local way = flat(ball.AssemblyLinearVelocity)
			if way.Magnitude < STILL then
				way = armFrame().LookVector
			end
			ball:ApplyImpulse(way.Unit * swingPush * ball.AssemblyMass)
		end
	end

	-- Gives the crane to a player, or to the server without one (a bot: steer it with Drive or
	-- SteerTo). The ball hangs free from now on.
	function self.Take(_self: any, newDriver: Player?): ()
		if destroyed then
			return
		end
		driver = if newDriver then "player" else "server"
		driverPlayer = newDriver
		stickTurn, stickHoist = 0, 0
		stickAt, activeAt, swungAt = os.clock(), os.clock(), -math.huge
		slowSince, hoistUntil = math.huge, 0
		if ball.Anchored then
			ball.Anchored = false
		end
		if ball:CanSetNetworkOwnership() then
			ball:SetNetworkOwner(nil)
		end
	end

	-- What a client sent: turn and hoist from -1 to 1 (positive = right, up) and whether to swing.
	-- Returns false and changes nothing when the player does not drive this crane or the values are not
	-- numbers in range. Call it from the remote's handler.
	function self.Input(_self: any, player: Player, turn: any, hoist: any, swing: any): boolean
		if driver ~= "player" or driverPlayer ~= player then
			return false
		end
		if not isStick(turn) or not isStick(hoist) or type(swing) ~= "boolean" then
			return false
		end
		if turn ~= 0 or hoist ~= 0 or swing then
			activeAt = os.clock()
		end
		setStick(turn, hoist, swing)
		return true
	end

	-- The server's own stick, for a crane it took with Take(). Does nothing on a player's crane.
	function self.Drive(_self: any, turn: number, hoist: number, swing: boolean?): ()
		if driver == "server" then
			setStick(clampStick(turn), clampStick(hoist), swing == true)
		end
	end

	-- One thought of a simple driver, for a crane the server took: turns towards `target`, brings the
	-- ball to its height and swings when that helps. Call it about ten times a second.
	-- `eagerness` is the chance to swing per call (default 0.1).
	function self.SteerTo(_self: any, target: Vector3, eagerness: number?): ()
		if driver ~= "server" then
			return
		end
		local now = os.clock()
		local side = zero:PointToObjectSpace(target)
		local wanted = math.deg(math.atan2(side.X, -side.Z))
		local off : number
		if allRound then
			off = (wanted - angle + 180) % 360 - 180 -- the short way round
		else
			off = math.clamp(wanted, -turnLimit, turnLimit) - angle
		end
		local tooLong = length - (tipPosition().Y - target.Y)
		local hoist = if tooLong > 1 then 1 elseif tooLong < -1 then -1 else 0
		local velocity = ball.AssemblyLinearVelocity
		slowSince = if velocity.Magnitude < STUCK_SPEED then math.min(slowSince, now) else math.huge
		if now - slowSince > STUCK_AFTER and tooLong > -3 then
			slowSince = math.huge
			hoistUntil = now + STUCK_HOIST
		end
		if now < hoistUntil then
			hoist = 1
		end
		local helps = velocity.Magnitude < STILL or velocity:Dot(flat(target - ball.Position)) > 0
		local swing = math.abs(off) < AIM and tooLong > -12 and helps and math.random() < (eagerness or 0.1)
		setStick(math.clamp(off / EASE, -1, 1), hoist, swing)
	end

	-- Nobody drives: the arm stops and the ball swings out by itself. For the end of a round, or a
	-- driver who is gone (one who leaves the server is released for you).
	function self.Release(_self: any): ()
		driver = "none"
		driverPlayer = nil
		stickTurn, stickHoist = 0, 0
	end

	-- Releases it, turns the arm to ParkAngle and holds the ball still, pulled up under the tip.
	function self.Park(_self: any): ()
		self.Release(self)
		angle, angleSpeed = parkAngle, 0
		length = ropeMin
		ball.Anchored = true
		applyArm()
		rope.Length = length
		ball.CFrame = CFrame.new(tipPosition() - Vector3.new(0, length, 0))
	end

	-- The player who drives; nil when nobody does, or the server.
	function self.GetDriver(_self: any): Player?
		return driverPlayer
	end

	function self.IsServerDriven(_self: any): boolean
		return driver == "server"
	end

	-- Seconds since the player who drives last did something; 0 when no player drives.
	function self.GetIdleTime(_self: any): number
		return if driver == "player" then os.clock() - activeAt else 0
	end

	-- Where the arm points (degrees, positive = right), how long the rope is, and where it hangs.
	function self.GetState(_self: any): { Angle: number, RopeLength: number, Tip: Vector3 }
		return { Angle = angle, RopeLength = length, Tip = tipPosition() }
	end

	-- Stops moving the crane. The model stays, with the ball held still.
	function self.Destroy(_self: any): ()
		if destroyed then
			return
		end
		destroyed = true
		self.Release(self)
		trove:Destroy()
		self.BeforePhysics:DisconnectAll()
		if ball.Parent then
			ball.Anchored = true
		end
	end

	trove:Connect(RunService.PreSimulation, function(dt: number)
		if ball.Anchored or ball.Parent == nil then
			return
		end
		if os.clock() - stickAt > inputTimeout then
			stickTurn, stickHoist = 0, 0 -- the driver's messages stopped: hands off
		end
		local change = turnAccel * dt
		angleSpeed += math.clamp(stickTurn * turnSpeed - angleSpeed, -change, change)
		local newAngle = angle + angleSpeed * dt
		if allRound then
			newAngle = (newAngle + 180) % 360 - 180
		else
			newAngle = math.clamp(newAngle, -turnLimit, turnLimit)
		end
		if newAngle ~= angle then
			angle = newAngle
			applyArm()
		else
			angleSpeed = 0
		end
		local newLength = math.clamp(length - stickHoist * ropeSpeed * dt, ropeMin, ropeMax)
		if newLength ~= length then
			length = newLength
			rope.Length = length
		end
		local velocity = ball.AssemblyLinearVelocity * math.max(0, 1 - airDrag * dt)
		if velocity.Magnitude > maxBallSpeed then
			velocity = velocity.Unit * maxBallSpeed
		end
		ball.AssemblyLinearVelocity = velocity
		self.BeforePhysics:Fire(ball, dt)
	end)
	trove:Connect(Players.PlayerRemoving, function(player: Player)
		if player == driverPlayer then
			self.Release(self)
		end
	end)

	self.Park(self)
	return (self :: any) :: Crane
end

-- Pure API: nothing runs before the game makes a crane.
Lifecycle.Define(WreckingCraneService, {
	Name = "WreckingCrane",
	Needs = {},
})

return WreckingCraneService
