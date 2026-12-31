--!strict
-- ─────────────────────────────────────────────────────────────
-- ParticipantsService.lua
-- Location: ServerStorage/__GaxPkgs_Server/Lib/ParticipantsService
-- Purpose : Everybody who takes part, real players and bots alike, in one list, each with
--           a role ("Builder", "Out", ...). Game rules then need no second path for bots.
--           FillTo tops the server up with bots and replaces broken ones; WatchRole tells
--           when somebody with an important role left or does nothing, so that a bot can
--           take over. What a bot looks like and thinks is the game's.
--
-- Access  : GaxiaServer.Participants  (server)
--   GaxiaServer.Participants.FillTo(6, makeBot)
--   for _, who in GaxiaServer.Participants.WithRole("Builder") do … end
--
-- The role is also the attribute "Role" of the Player (or of the bot's model), so clients
-- can read it.
-- ─────────────────────────────────────────────────────────────
local Players           = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

-- ── Dependencies (static requires only; see playbooks/framework) ──
local Shared    = ReplicatedStorage.__GaxPkgs.Shared
local Signal    = require(Shared.Signal)
local Trove     = require(Shared.Trove)
local Lifecycle = require(script.Parent.ServiceLifecycle)

-- ── Types ──

export type Participant = {
	Id: number, -- UserId, or a number below -1000 for a bot (Studio's test players are -1, -2, ...)
	Name: string, -- DisplayName, or the bot's name
	Player: Player?, -- nil for a bot
	Bot: Model?, -- nil for a player
	Role: string, -- "" until SetRole
	Memory: { [string]: any }, -- the game's own notes, such as a bot's plan. ForgetMemory empties it
}

export type VacantReason = "left" | "idle"

export type WatchOptions = {
	IdleAfter: number?, -- seconds without MarkActive before OnVacant(who, "idle"). Default: never. Bots are never idle
	WarnAfter: number?, -- seconds without MarkActive before OnWarn
	OnWarn: ((who: Participant, secondsLeft: number) -> ())?, -- once each time they go quiet; secondsLeft until "idle"
	-- Once per turn in the role: "left" the server, or "idle". Whoever is idle keeps the role until you give it to
	-- somebody else.
	OnVacant: (who: Participant, reason: VacantReason) -> (),
}

type Private = {
	trove: any,
	activeAt: number, -- os.clock() of the last MarkActive or SetRole
}

-- The part of the optional Player package used here: a teleport that the anti-cheat accepts.
type PlayerApi = { Teleport: (player: Player, cframe: CFrame) -> () }

local ParticipantsService = {}

-- (who) somebody joined, or a bot was added
ParticipantsService.Added = Signal.new() :: Signal.Signal<Participant>
-- (who) somebody left, or a bot was removed; they are no longer in the list
ParticipantsService.Removed = Signal.new() :: Signal.Signal<Participant>
-- (who) a new character is ready, standing at its spawn: move it now if it belongs elsewhere
ParticipantsService.Spawned = Signal.new() :: Signal.Signal<Participant>
-- (who) the character died
ParticipantsService.Died = Signal.new() :: Signal.Signal<Participant>
-- (who, the role before)
ParticipantsService.RoleChanged = Signal.new() :: Signal.Signal<Participant, string>

-- ── Constants ──
local ROLE         : string = "Role" -- attribute on the Player or the bot's model
local FIRST_BOT_ID : number = -1001
local WATCH_EVERY  : number = 0.25 -- s between two checks for idle role holders

-- ── State ──
local list : { Participant } = {}
local byPlayer : { [Player]: Participant } = {}
local byBot : { [Model]: Participant } = {}
local private : { [Participant]: Private } = {}
local roleSince : { [Participant]: number } = setmetatable({}, { __mode = "k" }) :: any -- os.clock() of the last SetRole; also for those who left
local botCount = 0

-- ── Helpers ──

local function isStanding(who: Participant): boolean
	local _, root, humanoid = ParticipantsService.GetBody(who)
	return root ~= nil and humanoid ~= nil and humanoid.Health > 0
end

local function watchCharacter(who: Participant, trove: any, model: Model): ()
	local humanoid = model:WaitForChild("Humanoid", 10) :: Humanoid?
	local root = model:WaitForChild("HumanoidRootPart", 10)
	if humanoid == nil or root == nil or private[who] == nil then
		return
	end
	trove:Add(humanoid.Died:Once(function()
		ParticipantsService.Died:Fire(who)
	end))
	task.wait() -- Roblox puts the character at its spawn first; a move before that would be undone
	if private[who] ~= nil and model.Parent ~= nil then
		ParticipantsService.Spawned:Fire(who)
	end
end

local function add(who: Participant): any
	local now = os.clock()
	local trove = Trove.new()
	private[who] = { trove = trove, activeAt = now }
	roleSince[who] = now
	table.insert(list, who)
	ParticipantsService.Added:Fire(who)
	return trove
end

local function remove(who: Participant): ()
	local p = private[who]
	if p == nil then
		return
	end
	private[who] = nil
	local at = table.find(list, who)
	if at then
		table.remove(list, at)
	end
	ParticipantsService.Removed:Fire(who)
	p.trove:Destroy()
end

local function onPlayerAdded(player: Player): ()
	if byPlayer[player] then
		return
	end
	local who : Participant = { Id = player.UserId, Name = player.DisplayName, Player = player, Bot = nil, Role = "", Memory = {} }
	byPlayer[player] = who
	local trove = add(who)
	trove:Connect(player.CharacterAdded, function(model: Model)
		watchCharacter(who, trove, model)
	end)
	local character = player.Character
	if character then
		task.spawn(watchCharacter, who, trove, character)
	end
end

local function onPlayerRemoving(player: Player): ()
	local who = byPlayer[player]
	if who then
		byPlayer[player] = nil
		remove(who)
	end
end

-- ── The list ──

-- Everybody, in joining order.
function ParticipantsService.GetAll(): { Participant }
	return table.clone(list)
end

-- How many real players and how many bots there are.
function ParticipantsService.Count(): (number, number)
	local real = 0
	for _, who in list do
		if who.Player then
			real += 1
		end
	end
	return real, #list - real
end

-- The participant behind a player, a character or a bot's model; nil for anything else.
function ParticipantsService.Get(thing: Player | Model): Participant?
	if thing:IsA("Player") then
		return byPlayer[thing]
	end
	local model = thing :: Model
	local player = Players:GetPlayerFromCharacter(model)
	return if player then byPlayer[player] else byBot[model]
end

-- Everybody with this role.
function ParticipantsService.WithRole(role: string): { Participant }
	local found : { Participant } = {}
	for _, who in list do
		if who.Role == role then
			table.insert(found, who)
		end
	end
	return found
end

-- Runs `fn(who)` for everybody here now and for everybody who comes later. A function that `fn`
-- returns runs when that participant leaves. Returns a function that stops it (and runs those).
function ParticipantsService.Observe(fn: (who: Participant) -> (() -> ())?): () -> ()
	local cleanups : { [Participant]: () -> () } = {}
	local stopped = false
	local function begin(who: Participant): ()
		local cleanup = fn(who)
		if cleanup == nil then
			return
		elseif stopped or private[who] == nil then
			cleanup() -- left while fn was running
		else
			cleanups[who] = cleanup
		end
	end
	local function finish(who: Participant): ()
		local cleanup = cleanups[who]
		cleanups[who] = nil
		if cleanup then
			cleanup()
		end
	end
	local added = ParticipantsService.Added:Connect(begin)
	local removed = ParticipantsService.Removed:Connect(finish)
	for _, who in table.clone(list) do
		task.spawn(begin, who)
	end
	return function()
		if stopped then
			return
		end
		stopped = true
		added:Disconnect()
		removed:Disconnect()
		for who in table.clone(cleanups) do
			finish(who)
		end
	end
end

-- ── One participant ──

-- The character with its root and Humanoid, or nothing while there is none.
function ParticipantsService.GetBody(who: Participant): (Model?, BasePart?, Humanoid?)
	local player = who.Player
	local model = if player then player.Character else who.Bot
	if model == nil or model.Parent == nil then
		return nil, nil, nil
	end
	local root = model:FindFirstChild("HumanoidRootPart")
	local humanoid = model:FindFirstChildOfClass("Humanoid")
	if root == nil or humanoid == nil or not root:IsA("BasePart") then
		return nil, nil, nil
	end
	return model, root, humanoid
end

-- Gives a role and shows it to clients as the attribute "Role". Counts as activity. Does nothing
-- for somebody who left.
function ParticipantsService.SetRole(who: Participant, role: string): ()
	local p = private[who]
	if p == nil then
		return
	end
	local before = who.Role
	who.Role = role
	p.activeAt = os.clock()
	roleSince[who] = p.activeAt
	local holder : Instance? = who.Player or who.Bot
	if holder then
		holder:SetAttribute(ROLE, role)
	end
	if role ~= before then
		ParticipantsService.RoleChanged:Fire(who, before)
	end
end

-- Puts the character somewhere: out of its seat, standing still, and without alarming the
-- anti-cheat. A bot also stops walking to where it was going.
function ParticipantsService.MoveTo(who: Participant, target: CFrame): ()
	local model, root, humanoid = ParticipantsService.GetBody(who)
	if model == nil or root == nil or humanoid == nil then
		return
	end
	humanoid.Sit = false
	root.AssemblyLinearVelocity = Vector3.zero
	root.AssemblyAngularVelocity = Vector3.zero
	local player = who.Player
	if player == nil then
		model:PivotTo(target)
		humanoid:MoveTo(target.Position)
		return
	end
	local PlayerService : PlayerApi? = Lifecycle.Find("Player")
	if PlayerService then
		PlayerService.Teleport(player, target)
	else
		model:PivotTo(target)
	end
end

-- ── Bots ──

-- Adds a bot. Its model needs a Humanoid and a HumanoidRootPart, and must be in the Workspace. The
-- server keeps moving it, also when a player comes near.
function ParticipantsService.AddBot(model: Model, name: string?): Participant
	local known = byBot[model]
	if known then
		return known
	end
	assert(model:FindFirstChildOfClass("Humanoid"), `[Participants] AddBot: {model.Name} has no Humanoid`)
	botCount += 1
	local who : Participant = {
		Id = FIRST_BOT_ID - botCount, Name = name or model.Name, Player = nil, Bot = model, Role = "", Memory = {},
	}
	byBot[model] = who
	local root = model:FindFirstChild("HumanoidRootPart")
	if root and root:IsA("BasePart") and root:IsDescendantOf(workspace) and root:CanSetNetworkOwnership() then
		root:SetNetworkOwner(nil)
	end
	local trove = add(who)
	task.spawn(watchCharacter, who, trove, model)
	return who
end

-- Removes a bot and destroys its model.
function ParticipantsService.RemoveBot(who: Participant): ()
	local model = who.Bot
	if model == nil or byBot[model] ~= who then
		return
	end
	byBot[model] = nil
	remove(who)
	model:Destroy()
end

-- Adds or removes bots until players and bots together are `total`. A bot that is dead or fell
-- apart is replaced. `makeBot(number)` returns a model in the Workspace, and a name if you like.
-- `makeBot` may yield: whoever joins or leaves meanwhile counts too. Call it between rounds, not in
-- the middle of one.
function ParticipantsService.FillTo(total: number, makeBot: (number: number) -> (Model, string?)): ()
	for _, who in table.clone(list) do
		if who.Bot and not isStanding(who) then
			ParticipantsService.RemoveBot(who)
		end
	end
	-- Takes away the bots that are too many, and tells whether one is missing.
	local function isShort(): boolean
		local real = 0
		local bots : { Participant } = {}
		for _, who in list do
			if who.Player then
				real += 1
			else
				table.insert(bots, who)
			end
		end
		local wanted = math.max(0, total - real)
		while #bots > wanted do
			ParticipantsService.RemoveBot(table.remove(bots) :: Participant)
		end
		return #bots < wanted
	end
	local made = 0
	while isShort() and made < total do
		made += 1
		local model, name = makeBot(botCount + 1)
		if isShort() then
			ParticipantsService.AddBot(model, name)
		elseif byBot[model] == nil then
			model:Destroy() -- a player took the place while it was made
		end
	end
end

-- Empties everybody's Memory. Call it when a round starts, so that no bot follows last round's plan.
function ParticipantsService.ForgetMemory(): ()
	for _, who in list do
		table.clear(who.Memory)
	end
end

-- ── Role holders who are gone ──

-- The player did something in their role. Call it from the handler of the role's remote.
function ParticipantsService.MarkActive(who: Participant): ()
	local p = private[who]
	if p then
		p.activeAt = os.clock()
	end
end

-- Seconds since MarkActive or SetRole; 0 for a bot.
function ParticipantsService.GetIdleTime(who: Participant): number
	local p = private[who]
	return if p and who.Player then os.clock() - p.activeAt else 0
end

-- Watches everybody who has `role` and tells when one of them leaves the server or does nothing for
-- too long, so that the game can hand the role to somebody else. Returns a function that stops it.
function ParticipantsService.WatchRole(role: string, options: WatchOptions): () -> ()
	local vacated : { [Participant]: number } = {} -- roleSince of the turn that OnVacant was told about
	local warned : { [Participant]: number } = {} -- activeAt when OnWarn was told
	local running = true

	-- Only a role that was held when the player left counts, not one the game took away before.
	local removed = ParticipantsService.Removed:Connect(function(who: Participant)
		if who.Role == role and vacated[who] ~= roleSince[who] then
			options.OnVacant(who, "left" :: VacantReason)
		end
		vacated[who], warned[who] = nil, nil
	end)

	task.spawn(function()
		while running do
			task.wait(WATCH_EVERY)
			if not running then
				return
			end
			for _, who in ParticipantsService.WithRole(role) do
				local p = private[who]
				if p == nil or who.Player == nil then
					continue
				end
				local idle = os.clock() - p.activeAt
				local idleAfter = options.IdleAfter or math.huge
				local onWarn, warnAfter = options.OnWarn, options.WarnAfter or math.huge
				if idle >= idleAfter then
					if vacated[who] ~= roleSince[who] then
						vacated[who] = roleSince[who]
						task.spawn(options.OnVacant, who, "idle" :: VacantReason)
					end
				elseif onWarn and idle >= warnAfter and warned[who] ~= p.activeAt then
					warned[who] = p.activeAt
					task.spawn(onWarn, who, idleAfter - idle)
				end
			end
		end
	end)

	return function()
		running = false
		removed:Disconnect()
	end
end

Lifecycle.Define(ParticipantsService, {
	Name = "Participants",
	Needs = {},
	Init = function()
		Players.PlayerAdded:Connect(onPlayerAdded)
		Players.PlayerRemoving:Connect(onPlayerRemoving)
		for _, player in Players:GetPlayers() do
			onPlayerAdded(player)
		end
	end,
})

return ParticipantsService
