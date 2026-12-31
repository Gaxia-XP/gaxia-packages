--!strict
-- ─────────────────────────────────────────────────────────────
-- BreakableService.lua
-- Location: ServerStorage/__GaxPkgs_Server/Lib/BreakableService
-- Purpose : Structures that break where they are hit and can be repaired. Parts that stand
--           face to face are joined; a hit that is strong enough breaks the joints around
--           it. Whatever no longer reaches a holder (the floor) through its joints is
--           loose: it falls, and is removed after a while, unless a player puts it back.
--           A standing structure hangs on anchored holders, so it costs the physics
--           engine nothing.
--
-- Access  : GaxiaServer.Breakable  (server)
--   local wall = GaxiaServer.Breakable.new(parts, { Holders = { floor }, Strength = 25 })
--   wall:HitAhead(ball, dt) -- every physics step, for a thrown or swinging ball
--   wall:RepairBy(player, part)
--
-- Clients see two attributes on each part: "Loose" (boolean) and "Home" (its CFrame in the
-- structure). Gaxia.Breakable (Client/BreakableController) aims the repair tool with them.
-- ─────────────────────────────────────────────────────────────
local Players           = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService        = game:GetService("RunService")

-- ── Dependencies (static requires only; see playbooks/framework) ──
local Shared        = ReplicatedStorage.__GaxPkgs.Shared
local BreakableMath = require(Shared.BreakableMath)
local Signal        = require(Shared.Signal)
local Trove         = require(Shared.Trove)
local Lifecycle     = require(script.Parent.ServiceLifecycle)

-- ── Types ──

export type Options = {
	Holders: { BasePart }, -- anchored parts that hold the structure up: the floor, a rock. Parts that touch one stand
	-- The speed towards a part, in studs per second, that breaks its joints. Between two parts the weaker one counts.
	Strength: (number | ((part: BasePart) -> number))?, -- default 25
	Joints: { { BasePart } }?, -- the pairs that are joined (a part with a part or a holder). Default: all that stand face to face
	Spread: number?, -- share of a hit that is passed on to the neighbours (default 0.35)
	SpreadSteps: number?, -- how many neighbours far (default 3)
	Slow: number?, -- share of a broken part's strength that the ball loses in speed (default 0.3)
	RepeatDelay: number?, -- seconds before the same part can be hit again (default 0.15)
	LooseSeconds: number?, -- a loose part is removed after this long (default 5; math.huge = never)
	LooseGroup: string?, -- collision group of loose parts, for example one that players walk through
	Reach: number?, -- RepairBy: how far the player may stand from the part (default 12)
	MaxDrift: number?, -- RepairBy: how far the part may have moved from its place (default 4)
	Cooldown: number?, -- RepairBy: seconds between two repairs of one player (default 3)
}

-- Why a repair was refused: "Stopped", "NotAPart" (not of this structure, or removed), "NotLoose", "NothingToHold"
-- (no standing neighbour), "SomeoneThere" (a character stands in the gap), "Cooldown", "TooFar", "PartTooFar",
-- "NoCharacter".
export type Refusal = string

export type Structure = {
	-- (part, position, speed, by) a hit landed, whether it broke something or not: for sound and dust
	Hit: Signal.Signal<BasePart, Vector3, number, Instance?>,
	-- (part, by) a part came loose; `by` is the ball, or what you passed to HitPart
	Loosened: Signal.Signal<BasePart, Instance?>,
	-- (part, player or model) a part was put back
	Repaired: Signal.Signal<BasePart, Instance?>,
	HitAhead: (self: Structure, ball: BasePart, dt: number) -> number,
	HitPart: (self: Structure, part: BasePart, speed: number, by: Instance?) -> number,
	Repair: (self: Structure, part: BasePart, by: Instance?) -> (boolean, Refusal?),
	RepairBy: (self: Structure, who: Player | Model, part: BasePart) -> (boolean, Refusal?),
	IsLoose: (self: Structure, part: BasePart) -> boolean,
	Count: (self: Structure) -> (number, number),
	Stop: (self: Structure) -> (),
	Destroy: (self: Structure) -> (),
}

type Piece = {
	part: BasePart,
	home: CFrame,
	box: BreakableMath.Box, -- where it stands when it is not loose
	strength: number,
	joints: { [Piece]: WeldConstraint },
	grounds: { WeldConstraint }, -- joints with holders
	holders: { BasePart }, -- the holders it touches at home
	neighbours: { Piece }, -- the parts it touches at home
	loose: boolean,
	looseAt: number,
	hitAt: number,
	group: string, -- its collision group while it stands
}

-- A part that the ball is about to touch: the share of its way until then, and where.
type Contact = { piece: Piece, share: number, at: Vector3 }

-- A part that withstood the ball: where the ball touches it, and the direction it stops.
type Wall = { at: Vector3, normal: Vector3 }

local BreakableService = {}

-- ── Constants ──
local LOOSE      : string = "Loose"
local HOME       : string = "Home"
local TOUCH_GAP  : number = 0.1 -- studs between two faces that still count as touching
local SKIN       : number = 0.2 -- studs added to the ball, so a hit is seen just before the engine sees it
local MIN_SPEED  : number = 4 -- studs/s; anything slower is leaning, not hitting
local LOOK_AHEAD : number = 2 -- physics steps
local BEHIND     : number = 0.05 -- studs; a part this much further than one that holds is behind it
local TIDY_EVERY : number = 0.25 -- s between two rounds of tidying

-- ── Helpers ──

local function weld(a: BasePart, b: BasePart): WeldConstraint
	local joint = Instance.new("WeldConstraint")
	joint.Name = "GaxiaBreakableJoint"
	joint.Part0 = a
	joint.Part1 = b
	joint.Parent = a
	return joint
end

local function join(a: Piece, b: Piece): ()
	if not a.joints[b] then
		local joint = weld(a.part, b.part)
		a.joints[b] = joint
		b.joints[a] = joint
	end
end

local function unjoin(a: Piece, b: Piece): ()
	local joint = a.joints[b]
	if joint then
		joint:Destroy()
		a.joints[b] = nil
		b.joints[a] = nil
	end
end

local function letGo(piece: Piece): ()
	for _, joint in piece.grounds do
		joint:Destroy()
	end
	table.clear(piece.grounds)
end

local function detach(piece: Piece): ()
	for other in table.clone(piece.joints) do
		unjoin(piece, other)
	end
	letGo(piece)
end

-- Whether a character stands where the part would go back to.
local function isSomeoneIn(piece: Piece): boolean
	local size = piece.box.size
	local params = OverlapParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { piece.part }
	local room = Vector3.new(math.max(size.X - 0.2, 0.05), math.max(size.Y - 0.2, 0.05), math.max(size.Z - 0.2, 0.05))
	for _, part in workspace:GetPartBoundsInBox(piece.home, room, params) do
		local model = part:FindFirstAncestorOfClass("Model")
		while model do
			if model:FindFirstChildOfClass("Humanoid") then
				return true
			end
			model = model:FindFirstAncestorOfClass("Model")
		end
	end
	return false
end

-- ── A structure ──

-- Joins the parts and lets go of them: from now on they can break. Everything that touches a holder,
-- directly or through other parts, stands; the rest falls at once. The parts must be in the
-- Workspace, where they belong. Make one structure per round, and Destroy it when the round is over.
function BreakableService.new(parts: { BasePart }, options: Options): Structure
	local strengthOption = options.Strength
	local strengthOf : (part: BasePart) -> number = if type(strengthOption) == "function"
		then strengthOption :: (part: BasePart) -> number
		else function(_part: BasePart): number
			return (strengthOption or 25) :: number
		end
	local spread = options.Spread or 0.35
	local spreadSteps = options.SpreadSteps or 3
	local slow = options.Slow or 0.3
	local repeatDelay = options.RepeatDelay or 0.15
	local looseSeconds = options.LooseSeconds or 5
	local looseGroup = options.LooseGroup

	local trove = Trove.new()
	local pieces : { [BasePart]: Piece } = {}
	local order : { Piece } = {}
	local readyAt : { [any]: number } = {} -- per player or model: when RepairBy works again
	local running = true
	local destroyed = false

	local self = {
		Hit = Signal.new() :: Signal.Signal<BasePart, Vector3, number, Instance?>,
		Loosened = Signal.new() :: Signal.Signal<BasePart, Instance?>,
		Repaired = Signal.new() :: Signal.Signal<BasePart, Instance?>,
	}

	-- Marks what nothing holds up any more. Returns how many parts that is.
	local function updateSupport(by: Instance?): number
		local starts : { Piece } = {}
		for _, piece in order do
			if #piece.grounds > 0 then
				table.insert(starts, piece)
			end
		end
		local held = BreakableMath.Connected(starts, function(piece: Piece): { [Piece]: any }
			return piece.joints
		end)
		local fallen : { Piece } = {}
		local now = os.clock()
		for _, piece in order do
			if held[piece] then
				continue
			end
			if not piece.loose then
				piece.loose = true
				piece.looseAt = now
				piece.part.CollisionGroup = looseGroup or piece.group
				piece.part:SetAttribute(LOOSE, true)
				table.insert(fallen, piece)
			end
			-- The server moves it, also after it split off a bigger chunk: a player near it must not.
			if piece.part:CanSetNetworkOwnership() then
				piece.part:SetNetworkOwner(nil)
			end
		end
		for _, piece in fallen do
			self.Loosened:Fire(piece.part, by)
		end
		return #fallen
	end

	-- Breaks every joint that the hit is strong enough for, and passes the rest of it on.
	local function breakFrom(first: Piece, speed: number): boolean
		local broke = false
		local seen : { [Piece]: boolean } = { [first] = true }
		local wave : { Piece } = { first }
		for _ = 0, spreadSteps do
			local nextWave : { Piece } = {}
			for _, piece in wave do
				for other in table.clone(piece.joints) do
					if not seen[other] then
						seen[other] = true
						table.insert(nextWave, other)
					end
					if speed >= math.min(piece.strength, other.strength) then
						unjoin(piece, other)
						broke = true
					end
				end
				if #piece.grounds > 0 and speed >= piece.strength then
					letGo(piece)
					broke = true
				end
			end
			speed *= spread
			wave = nextWave
			if #wave == 0 then
				break
			end
		end
		return broke
	end

	local function forget(piece: Piece): ()
		if pieces[piece.part] ~= piece then
			return
		end
		detach(piece)
		pieces[piece.part] = nil
		local at = table.find(order, piece)
		if at then
			table.remove(order, at)
		end
	end

	-- Looks where the ball will be within the next two physics steps and breaks what it is about to
	-- hit, so the parts are already free when the engine makes them collide. A part that withstands
	-- the ball covers what stands behind it. Call it in RunService.PreSimulation. Returns how many
	-- parts came loose.
	function self.HitAhead(_self: any, ball: BasePart, dt: number): number
		if not running then
			return 0
		end
		local velocity = ball.AssemblyLinearVelocity
		if velocity.Magnitude < MIN_SPEED then
			return 0
		end
		local from = ball.Position
		local size = ball.Size
		local radius = math.min(size.X, size.Y, size.Z) / 2 + SKIN
		local way = velocity * dt * LOOK_AHEAD
		local now = os.clock()
		local reached : { Contact } = {}
		for _, piece in order do
			if not piece.loose then
				local share, at = BreakableMath.Reach(piece.box, from, way, radius)
				if share and at then
					table.insert(reached, { piece = piece, share = share, at = at })
				end
			end
		end
		-- Nearest first: every part that breaks slows the ball down for the next one.
		table.sort(reached, function(a: Contact, b: Contact): boolean
			return if a.share ~= b.share then a.share < b.share else (a.at - from).Magnitude < (b.at - from).Magnitude
		end)
		local broke = false
		local walls : { Wall } = {}
		for _, contact in reached do
			local towards = contact.at - from
			local normal = if towards.Magnitude > 0.01 then towards.Unit else velocity.Unit
			-- What is left of the ball's speed after the parts in front that did not give way.
			local left = velocity
			for _, wall in walls do
				if (contact.at - wall.at):Dot(wall.normal) > BEHIND then
					left -= wall.normal * math.max(0, left:Dot(wall.normal))
				end
			end
			local speed = left:Dot(normal)
			if speed < MIN_SPEED then
				continue
			end
			local piece = contact.piece
			if now - piece.hitAt >= repeatDelay then
				piece.hitAt = now
				self.Hit:Fire(piece.part, contact.at, speed, ball)
				if breakFrom(piece, speed) then
					broke = true
					velocity -= normal * math.min(speed, piece.strength) * slow
				end
			end
			if #piece.grounds > 0 or next(piece.joints) ~= nil then
				table.insert(walls, { at = contact.at, normal = normal })
			end
		end
		if not broke then
			return 0
		end
		ball.AssemblyLinearVelocity = velocity
		return updateSupport(ball)
	end

	-- One hit on one part, for an explosion, a pickaxe or a bullet. `speed` is measured against
	-- Strength. Returns how many parts came loose.
	function self.HitPart(_self: any, part: BasePart, speed: number, by: Instance?): number
		local piece = pieces[part]
		if not running or piece == nil or piece.loose or speed ~= speed then
			return 0
		end
		piece.hitAt = os.clock()
		self.Hit:Fire(part, part.Position, speed, by)
		return if breakFrom(piece, speed) then updateSupport(by) else 0
	end

	-- Puts a loose part back in its place and joins it to what still stands around it. Checks only
	-- what the structure itself needs; use RepairBy for a player's request.
	function self.Repair(_self: any, part: BasePart, by: Instance?): (boolean, Refusal?)
		local piece = pieces[part]
		if not running then
			return false, "Stopped"
		elseif piece == nil then
			return false, "NotAPart"
		elseif not piece.loose then
			return false, "NotLoose"
		end
		local standing : { Piece } = {}
		for _, other in piece.neighbours do
			if pieces[other.part] == other and not other.loose then
				table.insert(standing, other)
			end
		end
		if #standing == 0 and #piece.holders == 0 then
			return false, "NothingToHold"
		end
		if isSomeoneIn(piece) then
			return false, "SomeoneThere"
		end
		detach(piece)
		part.AssemblyLinearVelocity = Vector3.zero
		part.AssemblyAngularVelocity = Vector3.zero
		part.CFrame = piece.home
		part.CollisionGroup = piece.group
		for _, holder in piece.holders do
			table.insert(piece.grounds, weld(part, holder))
		end
		for _, other in standing do
			join(piece, other)
		end
		piece.loose = false
		part:SetAttribute(LOOSE, false)
		updateSupport(nil) -- what hung on it before is on its own now
		self.Repaired:Fire(part, by)
		return true, nil
	end

	-- A player (or a bot's model) puts a part back: checks the distance, how far the part has moved,
	-- and the cooldown, then does Repair. A refused try costs no cooldown.
	function self.RepairBy(_self: any, who: Player | Model, part: BasePart): (boolean, Refusal?)
		local piece = pieces[part]
		if not running then
			return false, "Stopped"
		elseif piece == nil then
			return false, "NotAPart"
		elseif not piece.loose then
			return false, "NotLoose"
		end
		local now = os.clock()
		if now < (readyAt[who] or 0) then
			return false, "Cooldown"
		end
		local character = if who:IsA("Player") then who.Character else who :: Model
		local root = character and character:FindFirstChild("HumanoidRootPart")
		if root == nil or not root:IsA("BasePart") then
			return false, "NoCharacter"
		end
		if (root.Position - part.Position).Magnitude > (options.Reach or 12) then
			return false, "TooFar"
		end
		if (part.Position - piece.home.Position).Magnitude > (options.MaxDrift or 4) then
			return false, "PartTooFar"
		end
		local ok, reason = self.Repair(self, part, who)
		if ok then
			readyAt[who] = now + (options.Cooldown or 3)
		end
		return ok, reason
	end

	function self.IsLoose(_self: any, part: BasePart): boolean
		local piece = pieces[part]
		return piece ~= nil and piece.loose
	end

	-- How many parts stand, and how many there were at the start.
	function self.Count(_self: any): (number, number)
		local standing = 0
		for _, piece in order do
			if not piece.loose then
				standing += 1
			end
		end
		return standing, #parts
	end

	-- Freezes everything as it is, for the end of a round: nothing breaks, falls or is repaired any
	-- more.
	function self.Stop(_self: any): ()
		if not running then
			return
		end
		running = false
		for _, piece in order do
			piece.part.Anchored = true
		end
	end

	-- Stops, removes the loose parts and all joints, and leaves the standing parts anchored where they
	-- are, for the game to clear.
	function self.Destroy(_self: any): ()
		if destroyed then
			return
		end
		destroyed = true
		self.Stop(self)
		trove:Destroy()
		for _, piece in table.clone(order) do
			forget(piece)
			if piece.loose then
				piece.part:Destroy()
			else
				piece.part:SetAttribute(LOOSE, nil)
				piece.part:SetAttribute(HOME, nil)
			end
		end
		self.Hit:DisconnectAll()
		self.Loosened:DisconnectAll()
		self.Repaired:DisconnectAll()
	end

	-- ── Building it ──

	for _, holder in options.Holders do
		assert(holder.Anchored, `[Breakable] the holder {holder:GetFullName()} must be anchored`)
	end
	for _, part in parts do
		assert(part:IsDescendantOf(workspace), `[Breakable] {part.Name} must be in the Workspace`)
		if pieces[part] then
			continue
		end
		local piece : Piece = {
			part = part, home = part.CFrame, box = { frame = part.CFrame, size = part.Size },
			strength = strengthOf(part),
			joints = {}, grounds = {}, holders = {}, neighbours = {},
			loose = false, looseAt = 0, hitAt = -math.huge, group = part.CollisionGroup,
		}
		pieces[part] = piece
		table.insert(order, piece)
		part:SetAttribute(HOME, piece.home)
		part:SetAttribute(LOOSE, false)
	end

	local function connect(a: Piece, b: Piece): ()
		table.insert(a.neighbours, b)
		table.insert(b.neighbours, a)
		join(a, b)
	end
	local function ground(piece: Piece, holder: BasePart): ()
		table.insert(piece.holders, holder)
		table.insert(piece.grounds, weld(piece.part, holder))
	end
	if options.Joints then
		for _, pair in options.Joints do
			local a, b = pieces[pair[1]], pieces[pair[2]]
			if a and b then
				connect(a, b)
			elseif a or b then
				local holder = if a then pair[2] else pair[1]
				assert(table.find(options.Holders, holder), `[Breakable] Joints: {holder.Name} is neither one of the parts nor a holder`)
				ground((a or b) :: Piece, holder)
			end
		end
	else
		for index, piece in order do
			for _, holder in options.Holders do
				if BreakableMath.FacesTouch(piece.box, { frame = holder.CFrame, size = holder.Size }, TOUCH_GAP) then
					ground(piece, holder)
				end
			end
			for other = index + 1, #order do
				if BreakableMath.FacesTouch(piece.box, order[other].box, TOUCH_GAP) then
					connect(piece, order[other])
				end
			end
		end
	end
	for _, piece in order do
		piece.part.Anchored = false
	end
	updateSupport(nil)

	-- ── Tidying: loose parts that lay around long enough, and parts the game or the void destroyed ──

	local tidyIn = TIDY_EVERY
	trove:Connect(RunService.Heartbeat, function(dt: number)
		tidyIn -= dt
		if tidyIn > 0 or not running then
			return
		end
		tidyIn = TIDY_EVERY
		local now = os.clock()
		local lost = false
		for _, piece in table.clone(order) do
			if piece.part.Parent == nil then
				lost = lost or not piece.loose
				forget(piece)
			elseif piece.loose and now - piece.looseAt >= looseSeconds then
				forget(piece)
				piece.part:Destroy()
			end
		end
		if lost then
			updateSupport(nil)
		end
	end)
	trove:Connect(Players.PlayerRemoving, function(player: Player)
		readyAt[player] = nil
	end)

	return (self :: any) :: Structure
end

-- Pure API: nothing runs before the game makes a structure.
Lifecycle.Define(BreakableService, {
	Name = "Breakable",
	Needs = {},
})

return BreakableService
