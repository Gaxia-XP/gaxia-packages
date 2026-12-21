--!strict
-- ─────────────────────────────────────────────────────────────
-- Module:   InputManager
-- Location: ReplicatedStorage/__GaxPkgs/Client/InputManager
-- Purpose:  Unified keybind manager for keyboard / mouse / gamepad.
--           Built on Roblox's Input Action System: each named action
--           ("Jump", "Sprint", "Interact") is a Bool InputAction with one
--           InputBinding per key, inside one InputContext ("GaxiaInput")
--           under the local player. Game code declares an action once
--           and can rebind its keys later (settings menu rebinds).
--           Exposes a Signal so other systems can react to ANY bound
--           action without connecting to each InputAction.
-- ─────────────────────────────────────────────────────────────

local Players          = game:GetService("Players")
local RunService       = game:GetService("RunService")
local TextChatService  = game:GetService("TextChatService")
local UserInputService = game:GetService("UserInputService")

-- ── Dependencies ──
-- Shared/Signal directly (pure; no loader round-trip, and the Signal type flows
-- into OnAction below).
local Signal = require(script.Parent.Parent.Shared.Signal)

-- ── Types ──

export type ActionState = "Begin" | "End"

-- A bindable input: a keyboard/gamepad key or a mouse/touch input type.
export type InputKey = Enum.KeyCode | Enum.UserInputType

export type InputBinding = {
	name     : string,
	keys     : { InputKey },
	callback : (actionName: string, state: ActionState) -> (),
}

export type InputManagerType = {
	Bind        : (name: string, keys: { InputKey }, callback: (name: string, state: ActionState) -> ()) -> (),
	Unbind      : (name: string) -> (),
	Rebind      : (name: string, newKeys: { InputKey }) -> boolean,
	IsHeld      : (name: string) -> boolean,
	GetBindings : () -> { [string]: { InputKey } },
	-- (name, state) — fires for every bound action
	OnAction    : Signal.Signal<string, ActionState>,
}

-- Client-only guard. Server require returns a typed empty shell so cross-context
-- requires (e.g. server-side typeof(require(...))) still compile.
if not RunService:IsClient() then
	return ({} :: any) :: InputManagerType
end

-- The Input Action System binds mouse buttons and touch by KeyCode. Keys given
-- as these UserInputTypes are bound with the matching KeyCode.
local USER_INPUT_KEYCODES: { [Enum.UserInputType]: Enum.KeyCode } = {
	[Enum.UserInputType.MouseButton1] = Enum.KeyCode.MouseLeftButton,
	[Enum.UserInputType.MouseButton2] = Enum.KeyCode.MouseRightButton,
	[Enum.UserInputType.MouseButton3] = Enum.KeyCode.MouseMiddleButton,
	[Enum.UserInputType.Touch]        = Enum.KeyCode.TouchPosition,
}
-- Every UserInputType, to tell a key's enum apart (any other is a KeyCode).
local IS_USER_INPUT_TYPE: { [EnumItem]: boolean } = {}
for _, item in Enum.UserInputType:GetEnumItems() do
	IS_USER_INPUT_TYPE[item] = true
end

-- ── State ──
-- bindings[name] holds the *user-facing* record (keys as the caller gave them).
-- actions[name] holds the InputAction built for it and its two connections.
local bindings : { [string]: InputBinding } = {}
local actions  : { [string]: { action: InputAction, connections: { RBXScriptConnection } } } = {}
local held     : { [string]: boolean } = {}
local context  : InputContext? = nil

-- (name, state)
local OnAction = Signal.new() :: Signal.Signal<string, ActionState>

local InputManager = {}
InputManager.OnAction = OnAction

-- ── Helpers ──

-- The one InputContext every action lives in, made on the first Bind.
local function getContext(): InputContext
	local existing = context
	if existing then
		return existing
	end
	local created = Instance.new("InputContext")
	created.Name = "GaxiaInput"
	created.Parent = Players.LocalPlayer
	context = created
	return created
end

-- ContextActionService did not run actions while the player typed in a TextBox
-- or in the chat bar. Keep that: a press made while typing is ignored.
local function isTyping(): boolean
	if UserInputService:GetFocusedTextBox() ~= nil then
		return true
	end
	local chatBar = TextChatService:FindFirstChildOfClass("ChatInputBarConfiguration")
	return chatBar ~= nil and chatBar.IsFocused
end

-- Runs the action's callback, then OnAction.
local function emit(name: string, state: ActionState)
	local binding = bindings[name]
	if binding then
		-- pcall isolates user-callback errors so one bad listener can't
		-- corrupt the OnAction signal fanout below.
		local ok, err = pcall(binding.callback, name, state)
		if not ok then
			warn(`[InputManager] callback for '{name}' errored: {tostring(err)}`)
		end
	end
	OnAction:Fire(name, state)
end

-- Destroys the action built for `name`. A held action gets its "End" first
-- (sent to the callback still bound), so games never keep a stuck "is held".
local function removeAction(name: string)
	local entry = actions[name]
	if not entry then return end
	actions[name] = nil
	for _, connection in entry.connections do
		connection:Disconnect()
	end
	entry.action:Destroy()
	if held[name] then
		held[name] = false
		emit(name, "End")
	end
end

-- ── Bind ──
-- Registers a named action with one or more keys. Re-binding the same name
-- replaces the prior registration cleanly.
function InputManager.Bind(
	name     : string,
	keys     : { InputKey },
	callback : (name: string, state: ActionState) -> ()
): ()
	-- Quietly replace — saves callers from juggling Unbind boilerplate.
	removeAction(name)
	bindings[name] = {
		name     = name,
		keys     = keys,
		callback = callback,
	}
	held[name] = false

	local action = Instance.new("InputAction")
	action.Name = name
	action.Type = Enum.InputActionType.Bool
	for _, key in keys do
		local keyCode: Enum.KeyCode? = if IS_USER_INPUT_TYPE[key]
			then USER_INPUT_KEYCODES[key :: Enum.UserInputType]
			else key :: Enum.KeyCode
		if keyCode == nil then
			warn(`[InputManager] '{name}': {tostring(key)} cannot be bound; use a KeyCode, a mouse button or Touch`)
			continue
		end
		local inputBinding = Instance.new("InputBinding")
		inputBinding.KeyCode = keyCode
		inputBinding.Parent = action
	end

	-- One Bool action per name: Pressed when the first of its keys goes down,
	-- Released when the last one comes up.
	local connections = {
		action.Pressed:Connect(function()
			if isTyping() then return end
			held[name] = true
			emit(name, "Begin")
		end),
		action.Released:Connect(function()
			-- Only end a press that began (not one ignored while typing).
			if not held[name] then return end
			held[name] = false
			emit(name, "End")
		end),
	}
	actions[name] = { action = action, connections = connections }
	action.Parent = getContext()
end

-- ── Unbind ──
-- Removes the action entirely. Safe to call for unknown names.
function InputManager.Unbind(name: string): ()
	if not bindings[name] then return end
	removeAction(name)
	bindings[name] = nil
	held[name] = nil
end

-- ── Rebind ──
-- Swap keys for an existing action without losing the callback. Returns false
-- if the name was never bound (caller can decide whether to Bind fresh).
function InputManager.Rebind(name: string, newKeys: { InputKey }): boolean
	local existing = bindings[name]
	if not existing then return false end
	local cb = existing.callback
	-- Reuse the Bind path so the action / held tracking is identical.
	InputManager.Bind(name, newKeys, cb)
	return true
end

-- ── IsHeld ──
-- True while the action's primary state is Begin. Useful for per-frame movement
-- code that doesn't want to maintain its own UserInputService listener.
function InputManager.IsHeld(name: string): boolean
	return held[name] == true
end

-- ── GetBindings ──
-- Shallow-clone the keys per action so the caller (settings UI, rebind menu)
-- can iterate without mutating our internal state.
function InputManager.GetBindings(): { [string]: { InputKey } }
	local copy : { [string]: { InputKey } } = {}
	for n, b in pairs(bindings) do
		local keys = table.create(#b.keys)
		for i, k in ipairs(b.keys) do
			keys[i] = k
		end
		copy[n] = keys
	end
	return copy
end

return InputManager :: InputManagerType
