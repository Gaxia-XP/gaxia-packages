--!strict

--[=[
	@class Spring

	Simulates a critically damped spring. This is mostly just a wrapper around
	[`TweenService:SmoothDamp()`](https://create.roblox.com/docs/reference/engine/classes/TweenService#SmoothDamp).
]=]

local TweenService = game:GetService("TweenService")

local Spring = {}
Spring.__index = Spring

local Bouncy = {} -- the class behind Spring.Bouncy
Bouncy.__index = Bouncy

local DEFAULT_FREQUENCY = 3
local DEFAULT_DAMPING = 0.4

export type Spring<T> = typeof(setmetatable(
	{} :: {
		Current: T,
		Target: T,
		Velocity: T,
		SmoothTime: number,
		MaxSpeed: number,
	},
	Spring
))

-- What Spring.Bouncy returns: the same fields and methods as Spring<T>, tuned with
-- Frequency and Damping (both may be changed while it moves) instead of SmoothTime.
export type BouncySpring<T> = typeof(setmetatable(
	{} :: {
		Current: T,
		Target: T,
		Velocity: T,
		Frequency: number, -- swings per second
		Damping: number, -- 0 = never settles, 1 = no overshoot
	},
	Bouncy
))

--[=[
	Creates a new spring.

	The type `T` can be a `number`, `Vector2`, `Vector3`, or `CFrame`.

	@param initial T -- Initial value
	@param smoothTime number -- Approximate time it takes to reach target
	@param maxSpeed number -- Maximum speed (defaults to infinity)
]=]
function Spring.new<T>(initial: T, smoothTime: number, maxSpeed: number?): Spring<T>
	local self = setmetatable({
		Current = initial,
		Target = initial,
		Velocity = if typeof(initial) == "CFrame" then CFrame.identity else (initial :: any) * 0,
		SmoothTime = smoothTime,
		MaxSpeed = if maxSpeed ~= nil then maxSpeed else math.huge,
	}, Spring)

	return self
end

--[=[
	@within Spring
	@method Update

	Updates the spring. This method should be called continuously, even if the target value hasn't changed.

	```lua
	local newValue = spring:Update(dt)
	```

	@param deltaTime number
	@return T
]=]
function Spring.Update<T>(self: Spring<T>, dt: number): T
	self.Current, self.Velocity =
		TweenService:SmoothDamp(self.Current, self.Target, self.Velocity, self.SmoothTime, self.MaxSpeed, dt)

	return self.Current
end

--[=[
	@within Spring
	@method Impulse

	Impulses the spring.

	```lua
	spring:Impulse(rng:NextUnitVector() * 10)
	```

	@param velocity T
]=]
function Spring.Impulse<T>(self: Spring<T>, velocity: T)
	self.Velocity += velocity :: any
end

--[=[
	@within Spring
	@method Reset

	Resets the spring to the given value.

	@param value T
]=]
function Spring.Reset<T>(self: Spring<T>, value: T)
	self.Current = value
	self.Target = value
	self.Velocity = if typeof(self.Current) == "CFrame" then CFrame.identity else (self.Current :: any) * 0
end

-- ── Bouncy ───────────────────────────────────────────────────

-- A spring that overshoots its Target and swings back, for squash, wobble and pop-in. Spring.new never overshoots.
-- frequency = swings per second (default 3), damping = how fast the swings die: 0.1 wobbles for long, 0.4 (default)
-- bounces a few times, 1 does not overshoot. T is a number, Vector2 or Vector3 (not a CFrame).
-- Then, like Spring.new: set Target, call Update(dt) every frame, kick it with Impulse(velocity), Reset(value).
function Spring.Bouncy<T>(initial: T, frequency: number?, damping: number?): BouncySpring<T>
	local kind = typeof(initial)
	assert(
		kind == "number" or kind == "Vector2" or kind == "Vector3",
		`Spring.Bouncy: the start value must be a number, Vector2 or Vector3, not a {kind}`
	)
	assert(frequency == nil or frequency > 0, "Spring.Bouncy: frequency must be above 0")
	assert(damping == nil or damping >= 0, "Spring.Bouncy: damping must be 0 or more")
	return setmetatable({
		Current = initial,
		Target = initial,
		Velocity = (initial :: any) * 0,
		Frequency = frequency or DEFAULT_FREQUENCY,
		Damping = damping or DEFAULT_DAMPING,
	}, Bouncy)
end

-- The exact solution of the spring for `dt`, not small steps: it stays stable at any frame rate, and
-- one long frame ends where many short ones do.
function Bouncy.Update<T>(self: BouncySpring<T>, dt: number): T
	local target, velocity = self.Target :: any, self.Velocity :: any
	local offset = (self.Current :: any) - target
	local w = self.Frequency * 2 * math.pi
	local damping = math.clamp(self.Damping, 0, 1)
	local decay = math.exp(-damping * w * dt)
	if damping > 0.999 then -- critical: the swinging formula would divide by ~0
		local slope = velocity + offset * w
		self.Current = target + (offset + slope * dt) * decay
		self.Velocity = (velocity - slope * (w * dt)) * decay
	else
		local swing = w * math.sqrt(1 - damping * damping)
		local cos, sin = math.cos(swing * dt), math.sin(swing * dt) / swing
		self.Current = target + (offset * cos + (velocity + offset * (damping * w)) * sin) * decay
		self.Velocity = (velocity * cos - (offset * (w * w) + velocity * (damping * w)) * sin) * decay
	end
	return self.Current
end

function Bouncy.Impulse<T>(self: BouncySpring<T>, velocity: T)
	self.Velocity = (self.Velocity :: any) + (velocity :: any)
end

function Bouncy.Reset<T>(self: BouncySpring<T>, value: T)
	self.Current = value
	self.Target = value
	self.Velocity = (value :: any) * 0
end

return Spring
