--!strict
-- ─────────────────────────────────────────────────────────────
-- Playback.lua
-- Location: ReplicatedStorage/__GaxPkgs/Shared/Playback
-- Purpose : Shows a fight that only the server runs. The server sends small snapshots, stamped with
--           its own time, and the client plays them back a moment late: things glide from one
--           snapshot to the next, and events (a shot, a hit) come when they are due, however
--           unevenly the messages arrive. It can also run faster, slower or stand still.
--           For things that are not parts in the world (2D stages, boards, simulations). Parts and
--           characters are replicated by Roblox itself.
--           Pure: no services, no remotes. Send the snapshots with Gaxia.Net.
--
-- Three clocks: `real` is os.clock() on the client; play time counts in the server's seconds;
-- Now() is the client's time stretched by the rate, for everything that is animated on top.
-- ─────────────────────────────────────────────────────────────

-- What every snapshot must have. Yours adds whatever there is to draw.
export type Snapshot = {
	t: number, -- the server's time that it is true for
	round: number?, -- goes up with every new round: what is left of the old one is dropped (default 1)
	rate: number?, -- seconds of play in a real one from here on: 2 twice as fast, 0 paused (default 1)
	events: { any }?, -- what happened since the last snapshot
}

-- An event that is not due yet.
export type Pending = {
	event: any,
	due: number, -- in play time
	extra: any, -- what Options.Due returned second
	knownAt: number?, -- free for the game: when it first looked at this one
}

export type Options = {
	Delay: number?, -- seconds behind the server (default 0.2): at least two snapshots
	-- When an event is due, in play time (default: the t of its snapshot). Return less to start
	-- something early that must end at t, such as an arrow's flight; at most Delay less. A second
	-- value is kept as `extra`.
	Due: ((event: any, snapshot: any) -> (number, any?))?,
	OffsetPushes: number?, -- snapshots that the clock difference is taken from (default 40)
}

-- What to draw now. The snapshots are the tables you pushed.
export type Sample = {
	older: any, -- draw between these two: from + (to - from) * alpha
	newer: any,
	alpha: number, -- 0 at older, 1 at newer
	newest: any, -- the last one that arrived, for what the player acts on
	playTime: number, -- in the server's seconds
	now: number, -- the client's stretched time, as Now()
	due: { { event: any, age: number, extra: any } }, -- each once; age: seconds of play since it was due
	roundChanged: boolean, -- the first sample of a round that replaced another: clear the screen
}

local Playback = {}
Playback.__index = Playback

type State = {
	delay: number,
	dueOf: ((event: any, snapshot: any) -> (number, any?))?,
	offsetPushes: number,
	round: number?,
	roundChanged: boolean,
	-- Snapshots that can still be drawn, oldest first (read-only for the game).
	buffer: { any },
	-- Events that are not due yet, in the order they came (read-only for the game).
	pending: { Pending },
	offsets: { number },
	playTime: number,
	over: number, -- snapshots of this round and of older ones are dropped
	rate: number,
	ahead: number, -- how far Now() was from the real time when the rate last changed
	since: number,
}

export type Playback = typeof(setmetatable({} :: State, Playback))

-- A player for one stream of snapshots.
function Playback.new(options: Options?): Playback
	local opts: Options = options or {}
	local state: State = {
		delay = opts.Delay or 0.2,
		dueOf = opts.Due,
		offsetPushes = opts.OffsetPushes or 40,
		round = nil,
		roundChanged = false,
		buffer = {},
		pending = {},
		offsets = {},
		playTime = -math.huge,
		over = 0,
		rate = 1,
		ahead = 0,
		since = 0,
	}
	return setmetatable(state, Playback)
end

-- The client's time at a real one: animate everything on the stage with it and all of it speeds up,
-- slows down and stands still together.
function Playback.Now(self: Playback, real: number): number
	return real + self.ahead + (real - self.since) * (self.rate - 1)
end

-- How fast it goes, as last told by the server.
function Playback.GetRate(self: Playback): number
	return self.rate
end

local function setRate(self: Playback, rate: number, real: number): ()
	if rate ~= self.rate then
		self.ahead += (real - self.since) * (self.rate - 1)
		self.rate = rate
		self.since = real
	end
end

local function forget(self: Playback): ()
	self.buffer = {}
	self.pending = {}
	self.offsets = {}
	self.playTime = -math.huge
end

-- The player left the round: nothing is drawn until a snapshot of a later round comes.
function Playback.Stop(self: Playback): ()
	self.over = self.round or self.over
	forget(self)
end

-- Takes a snapshot in, in the order they were sent. `real` is os.clock(), here and in Sample.
function Playback.Push(self: Playback, snapshot: Snapshot, real: number): ()
	local round = snapshot.round or 1
	if round <= self.over then
		return
	end
	local now = Playback.Now(self, real)
	setRate(self, snapshot.rate or 1, real)
	if self.round ~= round then
		self.roundChanged = self.round ~= nil -- the very first round replaces nothing
		self.round = round
		forget(self)
	end
	-- While the game is paused its time stands still: only the newest state of a moment counts.
	local last = self.buffer[#self.buffer]
	if last and last.t == snapshot.t then
		self.buffer[#self.buffer] = snapshot
	else
		table.insert(self.buffer, snapshot)
	end
	local events: { any } = snapshot.events or {}
	for _, event in events do
		local due: number, extra: any = snapshot.t, nil
		if self.dueOf then
			due, extra = self.dueOf(event, snapshot)
		end
		table.insert(self.pending, { event = event, due = due, extra = extra })
	end
	table.insert(self.offsets, now - snapshot.t)
	if #self.offsets > self.offsetPushes then
		table.remove(self.offsets, 1)
	end
end

-- What to draw now, or nil before the first snapshot and after Stop. Call it once a frame: each
-- event comes out once.
function Playback.Sample(self: Playback, real: number): Sample?
	local buffer = self.buffer
	if #buffer == 0 then
		return nil
	end
	local now = Playback.Now(self, real)

	-- The quickest message of the last ones tells the difference of the clocks best.
	local offset = math.huge
	for _, o in self.offsets do
		offset = math.min(offset, o)
	end
	self.playTime = math.max(self.playTime, now - offset - self.delay)
	local playTime = self.playTime

	-- Drop what play time has passed, but keep the older neighbour.
	while #buffer > 1 and buffer[2].t <= playTime do
		table.remove(buffer, 1)
	end
	local older = buffer[1]
	local newer = older -- holds still before the first snapshot and past the newest one
	local alpha = 0
	if #buffer > 1 and older.t <= playTime then
		newer = buffer[2]
		alpha = (playTime - older.t) / (newer.t - older.t)
	end

	local due: { { event: any, age: number, extra: any } }, later: { Pending } = {}, {}
	for _, item in self.pending do
		if item.due <= playTime then
			table.insert(due, { event = item.event, age = playTime - item.due, extra = item.extra })
		else
			table.insert(later, item)
		end
	end
	self.pending = later

	local roundChanged = self.roundChanged
	self.roundChanged = false
	return {
		older = older,
		newer = newer,
		alpha = alpha,
		newest = buffer[#buffer],
		playTime = playTime,
		now = now,
		due = due,
		roundChanged = roundChanged,
	}
end

return Playback
