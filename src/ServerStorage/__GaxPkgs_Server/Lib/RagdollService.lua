--!strict
-- ─────────────────────────────────────────────────────────────
-- RagdollService.lua
-- Location: ServerStorage/__GaxPkgs_Server/Lib/RagdollService
-- Purpose : Toggle a character into a physics ragdoll and back — combat knock-
--           down, raid defeat, obby falls. Enable() makes the limbs go limp and
--           platform-stands the Humanoid; Disable() rebuilds the rig and stands it
--           back up. Motor6D rigs get a BallSocketConstraint per joint (built from
--           C0/C1). Avatar Joint Upgrade rigs already have the sockets: their
--           AnimationConstraints are switched off, except the root joint, which
--           keeps the body on the HumanoidRootPart. WatchState observes Humanoid
--           state transitions WITHOUT driving them (a detector, not a controller)
--           so games can react to FallingDown/Dead and decide to ragdoll.
--
-- Access  : Gaxia.Ragdoll  (server)
--   Gaxia.Ragdoll.Enable(character) ; task.wait(2) ; Gaxia.Ragdoll.Disable(character)
--   Gaxia.Ragdoll.AutoRagdollOnDeath(character)
-- ─────────────────────────────────────────────────────────────
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Signal    = require(ReplicatedStorage.__GaxPkgs.Shared.Signal)
local Lifecycle = require(script.Parent.ServiceLifecycle)

local RAGDOLL_FLAG : string = "__GaxiaRagdolled"
local PART_FLAG : string = "__GaxiaRagdollPart"
local JOINT_OFF : string = "__GaxiaRagdollOff"

local RagdollService = {}

-- (character) after Enable went limp
RagdollService.OnRagdoll = Signal.new() :: Signal.Signal<Instance>
-- (character) after Disable rebuilt the rig
RagdollService.OnRecover = Signal.new() :: Signal.Signal<Instance>

local function getHumanoid(character: Instance): Humanoid?
	return character:FindFirstChildOfClass("Humanoid")
end

-- The part an attachment is on; rig attachments can sit under other attachments.
local function partOf(attachment: Attachment?): BasePart?
	return if attachment then attachment:FindFirstAncestorWhichIsA("BasePart") else nil
end

-- Avatar Joint Upgrade rigs join parts with AnimationConstraints. Switching one off leaves the
-- limb on its BallSocketConstraint (one is added when the rig has none). The root joint stays,
-- and so does a joint to anything outside the character.
local function releaseAnimationJoints(character: Instance): ()
	local joints : { AnimationConstraint } = {}
	local sockets : { BallSocketConstraint } = {}
	for _, d in character:GetDescendants() do
		if d:IsA("AnimationConstraint") and d.Enabled then
			table.insert(joints, d)
		elseif d:IsA("BallSocketConstraint") and d.Enabled then
			table.insert(sockets, d)
		end
	end
	for _, joint in joints do
		local p0, p1 = partOf(joint.Attachment0), partOf(joint.Attachment1)
		if not p0 or not p1 or p0.Name == "HumanoidRootPart" or p1.Name == "HumanoidRootPart"
			or not p0:IsDescendantOf(character) or not p1:IsDescendantOf(character) then
			continue
		end
		local held = false
		for _, socket in sockets do
			local s0, s1 = partOf(socket.Attachment0), partOf(socket.Attachment1)
			if (s0 == p0 and s1 == p1) or (s0 == p1 and s1 == p0) then
				held = true
				break
			end
		end
		if not held then
			local socket = Instance.new("BallSocketConstraint")
			socket.Attachment0 = joint.Attachment0
			socket.Attachment1 = joint.Attachment1
			socket:SetAttribute(PART_FLAG, true)
			socket.Parent = p0
		end
		joint:SetAttribute(JOINT_OFF, true)
		joint.Enabled = false
	end
end

-- ── Enable ──

function RagdollService.Enable(character: Instance): boolean
	if character:GetAttribute(RAGDOLL_FLAG) then
		return false
	end
	local hum = getHumanoid(character)
	if not hum then
		return false
	end

	for _, motor in ipairs(character:GetDescendants()) do
		if motor:IsA("Motor6D") and motor.Part0 and motor.Part1 then
			local a0 = Instance.new("Attachment")
			a0.CFrame = motor.C0
			a0:SetAttribute(PART_FLAG, true)
			a0.Parent = motor.Part0

			local a1 = Instance.new("Attachment")
			a1.CFrame = motor.C1
			a1:SetAttribute(PART_FLAG, true)
			a1.Parent = motor.Part1

			local socket = Instance.new("BallSocketConstraint")
			socket.Attachment0 = a0
			socket.Attachment1 = a1
			socket:SetAttribute(PART_FLAG, true)
			socket.Parent = motor.Part0

			motor.Enabled = false
		end
	end
	releaseAnimationJoints(character)

	hum.PlatformStand = true
	hum.AutoRotate = false
	pcall(function()
		hum:ChangeState(Enum.HumanoidStateType.Physics)
	end)

	character:SetAttribute(RAGDOLL_FLAG, true)
	RagdollService.OnRagdoll:Fire(character)
	return true
end

-- ── Disable / Recover ──

function RagdollService.Disable(character: Instance): boolean
	if not character:GetAttribute(RAGDOLL_FLAG) then
		return false
	end
	for _, d in ipairs(character:GetDescendants()) do
		if d:GetAttribute(PART_FLAG) then
			d:Destroy()
		end
	end
	for _, motor in ipairs(character:GetDescendants()) do
		if motor:IsA("Motor6D") then
			motor.Enabled = true
		elseif motor:IsA("AnimationConstraint") and motor:GetAttribute(JOINT_OFF) then
			motor:SetAttribute(JOINT_OFF, nil)
			motor.Enabled = true
		end
	end
	local hum = getHumanoid(character)
	if hum then
		hum.PlatformStand = false
		hum.AutoRotate = true
		pcall(function()
			hum:ChangeState(Enum.HumanoidStateType.GettingUp)
		end)
	end
	character:SetAttribute(RAGDOLL_FLAG, false)
	RagdollService.OnRecover:Fire(character)
	return true
end

function RagdollService.IsRagdolled(character: Instance): boolean
	return character:GetAttribute(RAGDOLL_FLAG) == true
end

function RagdollService.Toggle(character: Instance): ()
	if RagdollService.IsRagdolled(character) then
		RagdollService.Disable(character)
	else
		RagdollService.Enable(character)
	end
end

-- ── State watch (detector only — never drives the Humanoid) ──

function RagdollService.WatchState(humanoid: Humanoid, fn: (old: Enum.HumanoidStateType, new: Enum.HumanoidStateType) -> ()): RBXScriptConnection
	return humanoid.StateChanged:Connect(fn)
end

-- Convenience: ragdoll on death (still detector-driven — Died fires, we react).
function RagdollService.AutoRagdollOnDeath(character: Instance): RBXScriptConnection?
	local hum = getHumanoid(character)
	if not hum then
		return nil
	end
	return hum.Died:Connect(function()
		RagdollService.Enable(character)
	end)
end

-- Pure API: nothing to set up. Registered so Features / IsEnabled know it.
Lifecycle.Define(RagdollService, {
	Name = "Ragdoll",
	Needs = {},
})

return RagdollService
