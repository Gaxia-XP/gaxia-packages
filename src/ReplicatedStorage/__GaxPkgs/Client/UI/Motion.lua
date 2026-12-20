--!strict
-- ─────────────────────────────────────────────────────────────
-- Motion.lua
-- Location: ReplicatedStorage/__GaxPkgs/Client/UI/Motion
-- Purpose : UI motion presets — the polish layer over raw TweenService. Every
--           menu re-hand-rolls fade/slide/pop/shake with copy-pasted TweenInfo
--           and forgotten cleanup. Motion gives named enter/exit transitions
--           (FadeIn/SlideIn/Pop), a Shake, a Sequence runner (timeline of
--           tweens + delays), and Stagger (apply a preset down a list with an
--           incremental delay) so lists cascade in. Each preset returns its Tween
--           so callers can await/chain. Pairs with the 22.x component library.
--
-- Access  : Gaxia.UI.Motion  (client)
--   Gaxia.UI.Motion.FadeIn(panel)
--   Gaxia.UI.Motion.Stagger(rows, function(r) return Gaxia.UI.Motion.SlideIn(r, "Left") end, 0.05)
-- ─────────────────────────────────────────────────────────────
local CollectionService = game:GetService("CollectionService")

local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local DEFAULT_DUR : number = 0.25

-- Edge SlideIn enters from (unknown values fall back to "Left").
export type SlideDirection = "Left" | "Right" | "Up" | "Down"

local Motion = {}

local function info(dur: number?, style: Enum.EasingStyle?, dir: Enum.EasingDirection?): TweenInfo
	return TweenInfo.new(dur or DEFAULT_DUR, style or Enum.EasingStyle.Quad, dir or Enum.EasingDirection.Out)
end

local function getScale(gui: GuiObject): UIScale
	local existing = gui:FindFirstChildOfClass("UIScale")
	if existing then
		return existing
	end
	local s = Instance.new("UIScale")
	s.Parent = gui
	return s
end

-- TextLabel / TextButton / TextBox all have TextTransparency; sets it and returns
-- true for those, false (untouched) for any other GuiObject.
local function setTextTransparency(gui: GuiObject, value: number): boolean
	if gui:IsA("TextLabel") then
		gui.TextTransparency = value
	elseif gui:IsA("TextButton") then
		gui.TextTransparency = value
	elseif gui:IsA("TextBox") then
		gui.TextTransparency = value
	else
		return false
	end
	return true
end

-- Where a GUI rests while SlideIn / Shake moves it, so a preset that starts mid-way ends
-- there and not at the position it found. Each preset puts its own table in; the one that
-- still owns the entry when it ends takes it out. Once its Tween stopped (Cancel, Pause) the
-- game may have moved the GUI, so then the GUI's position counts again.
type Rest = { Position: UDim2, Tween: Tween? }
local resting: { [GuiObject]: Rest } = setmetatable({}, { __mode = "k" }) :: any

local function holdRest(gui: GuiObject): Rest
	local current = resting[gui]
	local moving = current and current.Tween and current.Tween.PlaybackState == Enum.PlaybackState.Playing
	local rest: Rest = { Position = if moving then current.Position else gui.Position }
	resting[gui] = rest
	return rest
end

-- ── Fades ──

function Motion.FadeIn(gui: GuiObject, dur: number?): Tween
	gui.BackgroundTransparency = 1
	gui.Visible = true
	local goal: { [string]: any } = { BackgroundTransparency = 0 }
	if setTextTransparency(gui, 1) then
		goal.TextTransparency = 0
	end
	local t = TweenService:Create(gui, info(dur), goal)
	t:Play()
	return t
end

function Motion.FadeOut(gui: GuiObject, dur: number?): Tween
	local goal: { [string]: any } = { BackgroundTransparency = 1 }
	if gui:IsA("TextLabel") or gui:IsA("TextButton") or gui:IsA("TextBox") then
		goal.TextTransparency = 1
	end
	local t = TweenService:Create(gui, info(dur), goal)
	t.Completed:Once(function(state: Enum.PlaybackState)
		if state == Enum.PlaybackState.Completed then -- not when a FadeIn or Cancel interrupted it
			gui.Visible = false
		end
	end)
	t:Play()
	return t
end

-- ── Slide ──

local OFFSCREEN: { [string]: UDim2 } = {
	Left = UDim2.fromScale(-1.5, 0),
	Right = UDim2.fromScale(1.5, 0),
	Up = UDim2.fromScale(0, -1.5),
	Down = UDim2.fromScale(0, 1.5),
}

function Motion.SlideIn(gui: GuiObject, direction: (SlideDirection | string)?, dur: number?): Tween
	local rest = holdRest(gui)
	local target = rest.Position
	local off = OFFSCREEN[direction or "Left"] or OFFSCREEN.Left
	gui.Position = target + off
	gui.Visible = true
	local t = TweenService:Create(gui, info(dur, Enum.EasingStyle.Quint), { Position = target })
	rest.Tween = t
	t.Completed:Once(function()
		if resting[gui] == rest then
			resting[gui] = nil
		end
	end)
	t:Play()
	return t
end

-- ── Pop (scale-in with overshoot) ──

function Motion.Pop(gui: GuiObject, dur: number?): Tween
	local scale = getScale(gui)
	scale.Scale = 0
	gui.Visible = true
	local t = TweenService:Create(scale, info(dur or 0.3, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = 1 })
	t:Play()
	return t
end

-- ── Shake ──

function Motion.Shake(gui: GuiObject, intensity: number?, dur: number?): Tween
	local rest = holdRest(gui)
	local origin = rest.Position
	gui.Position = origin -- the tween starts where the GUI is now: not mid-slide
	local amt = intensity or 8
	local t = TweenService:Create(
		gui,
		TweenInfo.new((dur or 0.3) / 6, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, 5, true),
		{ Position = origin + UDim2.fromOffset(amt, 0) }
	)
	rest.Tween = t
	t.Completed:Once(function()
		if resting[gui] == rest then
			resting[gui] = nil
			gui.Position = origin
		end
	end)
	t:Play()
	return t
end

-- ── Sequence (timeline of tweens + delays) ──
-- steps: each is a function returning a Tween (awaited) | a number (delay) | nil.
function Motion.Sequence(steps: { () -> any }, onComplete: (() -> ())?): ()
	task.spawn(function()
		for _, step in ipairs(steps) do
			local result = step()
			if typeof(result) == "number" then
				task.wait(result)
			elseif typeof(result) == "Instance" and result:IsA("Tween") then
				result.Completed:Wait()
			end
		end
		if onComplete then
			onComplete()
		end
	end)
end

-- ── Stagger (cascade a preset down a list) ──
function Motion.Stagger(guis: { GuiObject }, presetFn: (gui: GuiObject) -> any, gap: number?): ()
	local g = gap or 0.05
	for i, gui in ipairs(guis) do
		task.delay((i - 1) * g, function()
			presetFn(gui)
		end)
	end
end

return Motion
