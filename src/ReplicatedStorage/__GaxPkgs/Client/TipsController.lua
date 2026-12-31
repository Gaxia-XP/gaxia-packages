--!strict
-- ─────────────────────────────────────────────────────────────
-- Module:   TipsController
-- Location: ReplicatedStorage/__GaxPkgs/Client/TipsController
-- Purpose:  Short tips for a new player, each shown once: a line of text, and an arrow
--           that bounces over a button or a place in the world. Shows one tip at a time,
--           the first of the list whose time has come. Which tips a player has seen is
--           in their save file (GaxiaServer.Tips), and no tip shows before that is known.
--
-- Access  : Gaxia.Tips  (client)
--   Gaxia.Tips.Define({ { Id = "Jump", Text = "Press Space to jump", Target = jumpButton } })
--   Gaxia.Tips.Done("Jump") -- the player did it
-- ─────────────────────────────────────────────────────────────

-- ── Services ──
local Players    = game:GetService("Players")
local RunService = game:GetService("RunService")

-- ── Dependencies ──
local Shared = script.Parent.Parent.Shared
local Net    = require(Shared.NetService)
local Signal = require(Shared.Signal)

-- ── Types ──

-- What the arrow points at: a button, a part, or a place in the world.
export type Target = GuiObject | BasePart | Attachment | Vector3

export type Tip = {
	Id: string, -- 1 to 40 characters. It is saved, so never use it again for another tip
	Text: string | (() -> string), -- a function is asked when the tip shows, for another text on touch
	When: (() -> boolean)?, -- the tip shows only while this is true. Must not wait. Default: always
	Target: (Target | (() -> Target?))?, -- a function is asked every frame. Default: no arrow
	Seconds: number?, -- counts as seen after showing this long. Default: only when Done is called
	OnShow: (() -> ())?, -- for example, to turn the camera
}

-- The game's own look, instead of the built-in one.
export type Look = {
	Frame: GuiObject, -- shown while there is a tip
	Label: TextLabel, -- gets the text
	Arrow: GuiObject?, -- points down at the target; it is turned over under a target at the top of the screen
}

export type TipsControllerType = {
	Shown : Signal.Signal<string>,
	Finished : Signal.Signal<string>,
	Define : (tips: { Tip }, look: Look?) -> (),
	Done : (id: string) -> (),
	IsSeen : (id: string) -> boolean,
	GetCurrent : () -> string?,
	SetPaused : (paused: boolean) -> (),
}

-- Client-only: the server's half is GaxiaServer.Tips.
if not RunService:IsClient() then
	return ({} :: any) :: TipsControllerType
end

-- ── Constants ──
local GAP          : number = 6 -- px between the arrow and its target
local BOUNCE       : number = 12 -- px
local BOUNCE_SPEED : number = 4
local RETRY        : number = 5 -- s before asking or telling the server again
local FEATURES     : string = "GaxiaServerFeatures" -- attribute with the services the server has started

-- ── State ──
local tips : { Tip } = {}
local look : Look? = nil
local builtIn : ScreenGui? = nil
local seen : { [string]: boolean } = {}
local unsaved : { [string]: boolean } = {} -- seen, but the server has not confirmed it
local loaded = false -- the server told what this player has seen
local current : Tip? = nil
local shownAt = 0
local paused = false
local running = false
local saving = false
local reported : { [string]: boolean } = {} -- one red line per broken callback, not one per frame

local TipsController = {}

-- (id) a tip appeared
TipsController.Shown = Signal.new() :: Signal.Signal<string>
-- (id) a tip counts as seen from now on
TipsController.Finished = Signal.new() :: Signal.Signal<string>

-- ── Helpers ──

-- Calls a callback of the game; an error is shown once and counts as `fallback`.
local function ask(id: string, what: string, fn: () -> any, fallback: any): any
	local ok, result = pcall(fn)
	if ok then
		return result
	end
	local key = `{id}/{what}`
	if not reported[key] then
		reported[key] = true
		task.spawn(error, `[Tips] {what} of "{id}": {result}`, 0)
	end
	return fallback
end

-- Whether the player can see this GUI object: it and everything around it is on, and its middle is
-- on the screen and not scrolled away.
local function isOnScreen(gui: GuiObject): boolean
	if not gui.Visible then
		return false
	end
	local middle = gui.AbsolutePosition + gui.AbsoluteSize / 2
	local parent = gui.Parent
	while parent do
		if parent:IsA("GuiObject") then
			if not parent.Visible then
				return false
			end
			if parent.ClipsDescendants then
				local from, to = parent.AbsolutePosition, parent.AbsolutePosition + parent.AbsoluteSize
				if middle.X < from.X or middle.Y < from.Y or middle.X > to.X or middle.Y > to.Y then
					return false
				end
			end
		elseif parent:IsA("LayerCollector") then
			return parent.Enabled
		end
		parent = parent.Parent
	end
	return false
end

-- The top and the bottom of the target on the screen, in the pixels of GuiObject.AbsolutePosition;
-- nil when the player cannot see it.
local function edgesOf(target: Target): { top: Vector2, bottom: Vector2 }?
	if typeof(target) == "Instance" and target:IsA("GuiObject") then
		if not isOnScreen(target) then
			return nil
		end
		local top = target.AbsolutePosition + Vector2.new(target.AbsoluteSize.X / 2, 0)
		return { top = top, bottom = top + Vector2.new(0, target.AbsoluteSize.Y) }
	end
	local place : Vector3
	if typeof(target) == "Vector3" then
		place = target
	elseif typeof(target) == "Instance" and target:IsA("BasePart") then
		place = target.Position + Vector3.new(0, target.Size.Y / 2, 0)
	elseif typeof(target) == "Instance" and target:IsA("Attachment") then
		place = target.WorldPosition
	else
		return nil
	end
	local camera = workspace.CurrentCamera
	local point, visible = camera:WorldToScreenPoint(place)
	if not visible or point.Z <= 0 then
		return nil
	end
	local at = Vector2.new(point.X, point.Y)
	return { top = at, bottom = at }
end

-- A point of the screen as an offset inside `parent`, whatever UIScale is around it.
local function offsetIn(parent: Instance?, point: Vector2): Vector2
	local scale = 1
	local node = parent
	while node do
		local uiScale = node:FindFirstChildOfClass("UIScale")
		if uiScale then
			scale *= uiScale.Scale
		end
		node = if node:IsA("LayerCollector") then nil else node.Parent
	end
	local origin = if parent and parent:IsA("GuiBase2d") then parent.AbsolutePosition else Vector2.zero
	return (point - origin) / math.max(scale, 0.001)
end

local function buildLook(): Look
	local screen = Instance.new("ScreenGui")
	screen.Name = "GaxiaTips"
	screen.ResetOnSpawn = false
	screen.DisplayOrder = 50
	screen.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")
	builtIn = screen

	local font = Font.new("rbxasset://fonts/families/Kanit.json", Enum.FontWeight.Bold) -- has Thai letters
	local label = Instance.new("TextLabel")
	label.Name = "Tip"
	label.AnchorPoint = Vector2.new(0.5, 0)
	label.Position = UDim2.new(0.5, 0, 0.12, 0)
	label.Size = UDim2.fromScale(0.9, 0)
	label.AutomaticSize = Enum.AutomaticSize.Y
	label.BackgroundColor3 = Color3.fromRGB(20, 24, 34)
	label.BackgroundTransparency = 0.2
	label.TextColor3 = Color3.new(1, 1, 1)
	label.FontFace = font
	label.TextSize = 20
	label.TextWrapped = true
	label.Visible = false
	local limit = Instance.new("UISizeConstraint")
	limit.MaxSize = Vector2.new(420, math.huge)
	limit.Parent = label
	local padding = Instance.new("UIPadding")
	padding.PaddingTop, padding.PaddingBottom = UDim.new(0, 8), UDim.new(0, 8)
	padding.PaddingLeft, padding.PaddingRight = UDim.new(0, 14), UDim.new(0, 14)
	padding.Parent = label
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 12)
	corner.Parent = label
	label.Parent = screen

	local arrow = Instance.new("TextLabel")
	arrow.Name = "Arrow"
	arrow.Size = UDim2.fromOffset(44, 44)
	arrow.BackgroundTransparency = 1
	arrow.Text = "▼"
	arrow.TextColor3 = Color3.fromRGB(255, 214, 64)
	arrow.TextStrokeTransparency = 0.3
	arrow.TextSize = 40
	arrow.Visible = false
	arrow.Parent = screen
	return { Frame = label, Label = label, Arrow = arrow }
end

local function hide(): ()
	current = nil
	if look then
		look.Frame.Visible = false
		if look.Arrow then
			look.Arrow.Visible = false
		end
	end
end

-- ── Remembering ──

local function save(): ()
	if saving or not loaded then
		return
	end
	saving = true
	task.spawn(function()
		while next(unsaved) ~= nil do
			for id in table.clone(unsaved) do
				local result = Net.Client.Invoke("Tips.MarkSeen", { id = id })
				if result.ok and result.data == true then
					unsaved[id] = nil
				end
			end
			if next(unsaved) ~= nil then
				task.wait(RETRY)
			end
		end
		saving = false
	end)
end

-- Waits for the server's half, then for its answer.
local function load(): ()
	local package = script.Parent.Parent :: Instance
	local askedAt, warned = os.clock(), false
	while true do
		local services = package:GetAttribute(FEATURES)
		if type(services) == "string" and table.find(string.split(services, ","), "Tips") then
			local result = Net.Client.Invoke("Tips.Read", {})
			if result.ok and type(result.data) == "table" then
				for _, id in result.data :: { string } do
					seen[id] = true
				end
				loaded = true
				save()
				return
			end
			task.wait(RETRY)
		else
			if not warned and os.clock() - askedAt > RETRY then
				warned = true
				warn("[Tips] no tip shows: the server has not started GaxiaServer.Tips. Add \"Tips\" to ServerStorage.GaxiaFeatures, or use GaxiaServer.Tips in a server Script")
			end
			task.wait(0.25)
		end
	end
end

-- ── The tip on the screen ──

local function nextTip(): Tip?
	if not loaded or paused then
		return nil
	end
	for _, tip in tips do
		if not seen[tip.Id] and (tip.When == nil or ask(tip.Id, "When", tip.When, false) == true) then
			return tip
		end
	end
	return nil
end

local function show(tip: Tip): ()
	local l = look :: Look
	current = tip
	shownAt = os.clock()
	local text = tip.Text
	l.Label.Text = if type(text) == "function" then tostring(ask(tip.Id, "Text", text, "")) else text
	l.Frame.Visible = true
	if tip.OnShow then
		task.spawn(tip.OnShow)
	end
	TipsController.Shown:Fire(tip.Id)
end

local function placeArrow(tip: Tip): ()
	local arrow = (look :: Look).Arrow
	if arrow == nil then
		return
	end
	local target : any = tip.Target
	if type(target) == "function" then
		target = ask(tip.Id, "Target", target, nil)
	end
	local edges = if target ~= nil then edgesOf(target) else nil
	arrow.Visible = edges ~= nil
	if edges == nil then
		return
	end
	local top, bottom = edges.top, edges.bottom
	local jump = math.abs(math.sin(os.clock() * BOUNCE_SPEED)) * BOUNCE
	-- No room between the target and Roblox's top bar: under it, turned over.
	local under = top.Y - GAP - BOUNCE - arrow.AbsoluteSize.Y < 0
	local at = if under then bottom + Vector2.new(0, GAP + jump) else top - Vector2.new(0, GAP + jump)
	local offset = offsetIn(arrow.Parent, at)
	arrow.AnchorPoint = Vector2.new(0.5, if under then 0 else 1)
	arrow.Rotation = if under then 180 else 0
	arrow.Position = UDim2.fromOffset(offset.X, offset.Y)
end

local function step(): ()
	local tip = nextTip()
	if tip ~= current then
		hide()
		if tip then
			show(tip)
		end
	end
	if tip == nil or current ~= tip then
		return
	end
	if tip.Seconds and os.clock() - shownAt >= tip.Seconds then
		TipsController.Done(tip.Id)
		return
	end
	placeArrow(tip)
end

-- ── Public API ──

-- Sets the tips, in order: of the tips that could show now, the first one does. Call it once when
-- the game's GUI is ready; calling it again replaces the list. Without `look`, a plain built-in
-- label and arrow are used.
function TipsController.Define(newTips: { Tip }, newLook: Look?): ()
	for index, tip in newTips do
		assert(type(tip.Id) == "string" and #tip.Id >= 1 and #tip.Id <= 40, `[Tips] tip {index}: Id must be 1 to 40 characters`)
	end
	hide()
	tips = newTips
	if newLook then
		if builtIn then
			builtIn:Destroy()
			builtIn = nil
		end
		look = newLook
		hide()
	elseif builtIn == nil then
		look = buildLook()
	end
	if not running then
		running = true
		task.spawn(load)
		RunService.RenderStepped:Connect(step)
	end
end

-- The player did what the tip says (or never needs it): it goes away and never shows again. Safe to
-- call at any time and as often as you like.
function TipsController.Done(id: string): ()
	if current and current.Id == id then
		hide()
	end
	if seen[id] then
		return
	end
	seen[id] = true
	unsaved[id] = true
	TipsController.Finished:Fire(id)
	save()
end

-- True when the player has seen the tip, in this session or an earlier one. False until the server
-- has answered.
function TipsController.IsSeen(id: string): boolean
	return seen[id] == true
end

-- The Id of the tip on the screen, or nil.
function TipsController.GetCurrent(): string?
	return if current then current.Id else nil
end

-- True hides the tip and shows none until SetPaused(false), for example while a menu is open.
function TipsController.SetPaused(value: boolean): ()
	paused = value
end

return TipsController :: TipsControllerType
