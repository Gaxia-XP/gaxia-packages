--!strict
-- ─────────────────────────────────────────────────────────────
-- Module:   RateMeter
-- Location: ReplicatedStorage/__GaxPkgs/Shared/RateMeter
-- Purpose:  Judges a rate over a long test (frames per second, server steps per second) by its worst
--           minute. The average of a whole test hides a slowdown near its end, and the lowest second
--           makes one hitch look like a slowdown. Pure: no services. Feed it Gaxia.Perf.GetFPS() once
--           a second.
-- ─────────────────────────────────────────────────────────────

type Data = {
	-- Average of the last window.
	Last: number,
	-- Average of the worst window; of everything so far until one window is full.
	Lowest: number,
	-- Seconds spent below the limit.
	SlowSeconds: number,
	-- Seconds measured.
	Seconds: number,
	limit: number,
	window: number,
	samples: { number }, -- the last window, the oldest is overwritten first
	next: number,
	sum: number,
}

local RateMeter = {}
RateMeter.__index = RateMeter

export type RateMeter = typeof(setmetatable({} :: Data, RateMeter))

-- A meter that counts a rate below `limit` as slow. `window` is the number of samples averaged together
-- (default 60: a minute, at one sample a second).
function RateMeter.new(limit: number, window: number?): RateMeter
	local size = window or 60
	if size < 1 or size % 1 ~= 0 then
		error(`[RateMeter] new: window must be a whole number of at least 1, got {size}`, 2)
	end
	local data: Data = {
		Last = 0, Lowest = 0, SlowSeconds = 0, Seconds = 0,
		limit = limit, window = size, samples = table.create(size) :: { number }, next = 1, sum = 0,
	}
	return setmetatable(data, RateMeter)
end

-- Adds the rate measured over the last `seconds` (default 1). Then read Last, Lowest, SlowSeconds and Seconds.
function RateMeter.Add(self: RateMeter, rate: number, seconds: number?): ()
	local span = seconds or 1
	local wasFull = #self.samples == self.window
	self.sum += rate - (self.samples[self.next] or 0)
	self.samples[self.next] = rate
	self.next = self.next % self.window + 1
	self.Last = self.sum / #self.samples
	self.Lowest = if wasFull then math.min(self.Lowest, self.Last) else self.Last
	if rate < self.limit then
		self.SlowSeconds += span
	end
	self.Seconds += span
end

return RateMeter
