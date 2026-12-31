--!strict
-- ─────────────────────────────────────────────────────────────
-- Module:   WreckingCraneController
-- Location: ReplicatedStorage/__GaxPkgs/Client/WreckingCraneController
-- Purpose:  The driver's controls for GaxiaServer.WreckingCrane: A and D (or an on-screen
--           stick) turn, W and S (or two buttons) pull the rope in and let it out, Space
--           (or a button) swings. Sends about 15 times a second while something is held
--           and once when it is let go, never while nothing changes. The GUI is the
--           game's; so is the remote.
--
-- Access  : Gaxia.WreckingCrane  (client)
--   local controls = Gaxia.WreckingCrane.StartControls({ Send = function(turn, hoist, swing) … end })
--   controls:Destroy() -- the turn is over
-- ─────────────────────────────────────────────────────────────

-- ── Services ──
local RunService       = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

-- ── Dependencies ──
local Trove = require(script.Parent.Parent.Shared.Trove)

-- ── Types ──

export type Control = "Turn" | "Hoist" | "Swing"

export type ControlOptions = {
	-- turn and hoist from -1 to 1 (positive = right, up). Send them to the server, for example with Net.FireServer
	Send: (turn: number, hoist: number, swing: boolean) -> (),
	Stick: GuiObject?, -- drag left and right in it to turn
	Knob: GuiObject?, -- moves inside Stick with the finger (AnchorPoint 0.5, 0.5)
	Up: GuiObject?, -- held: pull the rope in
	Down: GuiObject?, -- held: let the rope out
	Swing: GuiButton?,
	OnUsed: ((control: Control) -> ())?, -- the player used it: ends a tip, for example
	SendRate: number?, -- messages per second while something is held (default 15)
}

export type Controls = {
	Swing: (self: Controls) -> (),
	Destroy: (self: Controls) -> (),
}

export type WreckingCraneControllerType = {
	StartControls : (options: ControlOptions) -> Controls,
}

-- Client-only: the server's half is GaxiaServer.WreckingCrane.
if not RunService:IsClient() then
	return ({} :: any) :: WreckingCraneControllerType
end

local DEAD_ZONE : number = 0.15 -- of the stick's half width
local TRAVEL    : number = 0.7 -- share of the half width that is full speed

local WreckingCraneController = {}

local function isPress(input: InputObject): boolean
	return input.UserInputType == Enum.UserInputType.Touch or input.UserInputType == Enum.UserInputType.MouseButton1
end

-- Whether `input` ends what `held` began: the same finger, or the mouse button.
local function isSame(held: InputObject, input: InputObject): boolean
	return input == held or (input.UserInputType == Enum.UserInputType.MouseButton1 and held.UserInputType == Enum.UserInputType.MouseButton1)
end

-- Starts reading keys and the GUI objects you give. Call it when the player gets the crane, and
-- Destroy it when their turn ends: that also sends a last "let go".
function WreckingCraneController.StartControls(options: ControlOptions): Controls
	local trove = Trove.new()
	local interval = 1 / (options.SendRate or 15)
	local stick = 0
	local up, down = false, false
	local sentTurn, sentHoist, sentAt = 0, 0, 0
	local destroyed = false

	local function key(code: Enum.KeyCode): number
		return if UserInputService:IsKeyDown(code) then 1 else 0
	end
	local function read(): (number, number)
		if UserInputService:GetFocusedTextBox() then
			return 0, 0 -- typing in the chat must not drive
		end
		local turn = math.clamp(stick + key(Enum.KeyCode.D) - key(Enum.KeyCode.A), -1, 1)
		local hoist = math.clamp((if up then 1 else key(Enum.KeyCode.W)) - (if down then 1 else key(Enum.KeyCode.S)), -1, 1)
		return turn, hoist
	end
	local function used(control: Control): ()
		if options.OnUsed then
			options.OnUsed(control)
		end
	end
	local function send(swing: boolean): ()
		local turn, hoist = read()
		sentTurn, sentHoist, sentAt = turn, hoist, os.clock()
		options.Send(turn, hoist, swing)
		if turn ~= 0 then
			used("Turn" :: Control)
		end
		if hoist ~= 0 then
			used("Hoist" :: Control)
		end
		if swing then
			used("Swing" :: Control)
		end
	end

	local self = {}

	-- One swing, as if the button was pressed.
	function self.Swing(_self: any): ()
		if not destroyed then
			send(true)
		end
	end

	function self.Destroy(_self: any): ()
		if destroyed then
			return
		end
		destroyed = true
		trove:Destroy()
		if options.Knob then
			options.Knob.Position = UDim2.fromScale(0.5, 0.5)
		end
		if sentTurn ~= 0 or sentHoist ~= 0 then
			options.Send(0, 0, false)
		end
	end

	trove:Connect(RunService.Heartbeat, function()
		local turn, hoist = read()
		local holding = turn ~= 0 or hoist ~= 0
		local letGo = not holding and (sentTurn ~= 0 or sentHoist ~= 0)
		if letGo or (holding and os.clock() - sentAt >= interval) then
			send(false)
		end
	end)

	-- ── On-screen stick ──
	local area, knob = options.Stick, options.Knob
	if area then
		local finger : InputObject? = nil
		local function moveTo(x: number): ()
			local half = math.max(area.AbsoluteSize.X / 2, 1)
			local share = math.clamp((x - area.AbsolutePosition.X - half) / (half * TRAVEL), -1, 1)
			stick = if math.abs(share) < DEAD_ZONE then 0 else share
			if knob then
				knob.Position = UDim2.fromScale(0.5 + share * TRAVEL / 2, 0.5)
			end
		end
		trove:Connect(area.InputBegan, function(input: InputObject)
			if isPress(input) and finger == nil then
				finger = input
				moveTo(input.Position.X)
			end
		end)
		trove:Connect(UserInputService.InputChanged, function(input: InputObject)
			local held = finger
			if held == nil then
				return
			end
			local mouse = held.UserInputType == Enum.UserInputType.MouseButton1 and input.UserInputType == Enum.UserInputType.MouseMovement
			if mouse or input == held then
				moveTo(input.Position.X)
			end
		end)
		trove:Connect(UserInputService.InputEnded, function(input: InputObject)
			if finger ~= nil and isSame(finger, input) then
				finger = nil
				stick = 0
				if knob then
					knob.Position = UDim2.fromScale(0.5, 0.5)
				end
			end
		end)
	end

	-- ── On-screen buttons: held until that finger lifts, wherever it is by then ──
	local function hold(button: GuiObject?, set: (held: boolean) -> ()): ()
		if button == nil then
			return
		end
		local finger : InputObject? = nil
		trove:Connect(button.InputBegan, function(input: InputObject)
			if isPress(input) then
				finger = input
				set(true)
			end
		end)
		trove:Connect(UserInputService.InputEnded, function(input: InputObject)
			if finger ~= nil and isSame(finger, input) then
				finger = nil
				set(false)
			end
		end)
	end
	hold(options.Up, function(held: boolean)
		up = held
	end)
	hold(options.Down, function(held: boolean)
		down = held
	end)
	if options.Swing then
		trove:Connect(options.Swing.Activated, function()
			self.Swing(self)
		end)
	end
	-- Space also when Roblox used it for the jump: a driver sits in the crane and cannot jump.
	trove:Connect(UserInputService.InputBegan, function(input: InputObject)
		if input.KeyCode == Enum.KeyCode.Space and not UserInputService:GetFocusedTextBox() then
			self.Swing(self)
		end
	end)

	return (self :: any) :: Controls
end

return WreckingCraneController :: WreckingCraneControllerType
