--!strict
-- ─────────────────────────────────────────────────────────────
-- Module:   Smoother
-- Location: ReplicatedStorage/__GaxPkgs/Shared/Smoother
-- Purpose:  Hides corrections of a moving thing that this client predicts (Server Authority, or your own
--           movement that the server puts right). When it moves further than its speed explains, the rest
--           is kept as an offset that fades out, so what you draw glides there. The real position is never
--           changed: draw a model at the result, and keep the physics part as it is. One Smoother per point.
--           Pure: no services.
-- ─────────────────────────────────────────────────────────────

export type Options = {
	MinJump: number?, -- studs; a smaller correction is not visible and is left alone (default 0.25)
	RestartDistance: number?, -- studs; a longer jump is a respawn or a teleport, shown at once (default 8)
	FadeTime: number?, -- seconds in which most of the offset goes (default 0.1)
	MaxPerFrame: number?, -- studs of offset taken away in one frame, at most (default 0.7)
}

type Data = {
	minJump: number,
	restartDistance: number,
	fadeTime: number,
	maxPerFrame: number,
	last: Vector3?,
	velocity: Vector3,
	offset: Vector3,
}

local Smoother = {}
Smoother.__index = Smoother

export type Smoother = typeof(setmetatable({} :: Data, Smoother))

-- A smoother for one point.
function Smoother.new(options: Options?): Smoother
	local opts: Options = options or {}
	local data: Data = {
		minJump = opts.MinJump or 0.25,
		restartDistance = opts.RestartDistance or 8,
		fadeTime = opts.FadeTime or 0.1,
		maxPerFrame = opts.MaxPerFrame or 0.7,
		last = nil,
		velocity = Vector3.zero,
		offset = Vector3.zero,
	}
	return setmetatable(data, Smoother)
end

-- Returns where to draw the point, which really is at `position` and moves at `velocity` (studs per
-- second, a part's AssemblyLinearVelocity). Call it once every frame.
function Smoother.Step(self: Smoother, position: Vector3, velocity: Vector3, dt: number): Vector3
	local last = self.last
	if last then
		-- The speeds before and after the frame explain any move between the two, so a landing or the
		-- start of a jump is no correction.
		local a, b, moved = self.velocity * dt, velocity * dt, position - last
		local jump = moved - moved:Max(a:Min(b):Min(Vector3.zero)):Min(a:Max(b):Max(Vector3.zero))
		if jump.Magnitude > self.restartDistance then
			self.offset = Vector3.zero
		elseif jump.Magnitude > self.minJump then
			self.offset -= jump
			if self.offset.Magnitude > self.restartDistance then
				self.offset = Vector3.zero -- corrections that pile up faster than they fade
			end
		end
	end
	local size = self.offset.Magnitude
	if size > 0 then
		self.offset -= self.offset.Unit * math.min(size * (1 - math.exp(-dt / self.fadeTime)), self.maxPerFrame)
	end
	self.last, self.velocity = position, velocity
	return position + self.offset
end

-- Forgets everything: the next position is drawn as it is. Call it when you move the thing yourself
-- (a respawn), or when the smoother gets another thing to follow.
function Smoother.Clear(self: Smoother): ()
	self.last, self.velocity, self.offset = nil, Vector3.zero, Vector3.zero
end

return Smoother
