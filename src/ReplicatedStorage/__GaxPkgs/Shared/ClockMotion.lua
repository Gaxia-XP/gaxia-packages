--!strict
-- ─────────────────────────────────────────────────────────────
-- Module:   ClockMotion
-- Location: ReplicatedStorage/__GaxPkgs/Shared/ClockMotion
-- Purpose:  Things that move or switch on and off by the clock alone: where a platform is at a time, and
--           whether a trap is on. The server and every client work it out for themselves and agree, with
--           nothing sent. Use the same clock on both sides: workspace:GetServerTimeNow(), or time() inside
--           RunService:BindToSimulation. GaxiaServer.Motion3D moves parts on the server only; use this
--           when clients must know the place too (Server Authority, effects, warnings).
--           Pure: no services.
-- ─────────────────────────────────────────────────────────────

local MAX_REST: number = 0.49 -- half of the period at each end would leave no time to move

local ClockMotion = {}

-- Where something is at time `t` that goes from `base` to `base + by` and back once every `period`
-- seconds. At t = 0 it stands at the base, for `rest` of the period (default 0.25); it stands as long at
-- the far end from half of the period on. `phase` (seconds, default 0) moves it on in time.
function ClockMotion.Swing(base: Vector3, by: Vector3, period: number, t: number, phase: number?, rest: number?): Vector3
	local half = math.pi * math.clamp(rest or 0.25, 0, MAX_REST)
	local wave = math.cos((t + (phase or 0)) * 2 * math.pi / period - half)
	-- the wave is made taller than its limits: cut off, it rests
	local s = math.clamp(wave / math.cos(half), -1, 1)
	return base + by * ((1 - s) / 2)
end

-- Its velocity over the `dt` seconds that end at `t`. An anchored part has none of its own: set its
-- AssemblyLinearVelocity to this, and what stands on it is carried along.
function ClockMotion.SwingVelocity(base: Vector3, by: Vector3, period: number, t: number, dt: number, phase: number?, rest: number?): Vector3
	if dt <= 0 then
		return Vector3.zero
	end
	local now = ClockMotion.Swing(base, by, period, t, phase, rest)
	return (now - ClockMotion.Swing(base, by, period, t - dt, phase, rest)) / dt
end

-- Whether something that is on for `on` seconds and then off for `off` seconds is on at time `t`.
-- It turns on at t = 0; `phase` (seconds, default 0) moves it on in time.
function ClockMotion.IsOn(on: number, off: number, t: number, phase: number?): boolean
	return (t + (phase or 0)) % (on + off) < on
end

return ClockMotion
