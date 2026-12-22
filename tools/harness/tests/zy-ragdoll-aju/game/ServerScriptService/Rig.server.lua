local GaxiaServer = require(game:GetService("ServerStorage").__GaxPkgs_Server)
local Ragdoll = GaxiaServer.Ragdoll

local rig = Instance.new("Model")
rig.Name = "Rig"
Instance.new("Humanoid").Parent = rig

local function part(name: string): BasePart
	local p = Instance.new("Part")
	p.Name = name
	p.Parent = rig
	return p
end
local function attachment(on: BasePart): Attachment
	local a = Instance.new("Attachment")
	a.Parent = on
	return a
end
local function joint(name: string, from: BasePart, to: BasePart, socket: boolean): AnimationConstraint
	local c = Instance.new("AnimationConstraint")
	c.Name = name
	c.Attachment0 = attachment(from)
	c.Attachment1 = attachment(to)
	c.Parent = to
	if socket then
		local s = Instance.new("BallSocketConstraint")
		s.Name = name .. "BallSocket"
		-- as on real avatars' shoulders: the socket's attachments sit under other attachments
		local a0, a1 = Instance.new("Attachment"), Instance.new("Attachment")
		a0.Parent, a1.Parent = c.Attachment0, c.Attachment1
		s.Attachment0, s.Attachment1 = a0, a1
		s.Parent = to
	end
	return c
end

local hrp, lower, upper = part("HumanoidRootPart"), part("LowerTorso"), part("UpperTorso")
local head, hand = part("Head"), part("Hand")
local root = joint("Root", hrp, lower, false)
local waist = joint("Waist", lower, upper, true)
local neck = joint("Neck", upper, head, false) -- a rig with no socket of its own
local wrist = joint("Wrist", upper, hand, true)
wrist.Enabled = false -- the game had already switched this one off
-- a classic Motor6D joint in the same model still swaps and comes back
local motor = Instance.new("Motor6D")
motor.Part0, motor.Part1 = upper, part("Tail")
motor.Parent = upper
-- the game's own constraint to something outside the character (dragging a crate) is left alone
local crate = Instance.new("Part")
crate.Parent = workspace
local drag = joint("Drag", crate, hand, false)
rig.Parent = workspace

local function sockets(): number
	local n = 0
	for _, root in { rig, crate } :: { Instance } do
		for _, d in root:GetDescendants() do
			if d:IsA("BallSocketConstraint") then
				n += 1
			end
		end
	end
	return n
end

local failed = false
local function expect(step: string, want: string)
	local got = `root={root.Enabled} waist={waist.Enabled} neck={neck.Enabled} wrist={wrist.Enabled} motor={motor.Enabled} drag={drag.Enabled} sockets={sockets()}`
	if got ~= want then
		failed = true
		warn(`[Ragdoll] {step}: got {got}, want {want}`)
	end
end

assert(Ragdoll.Enable(rig), "Enable returned false")
expect("ragdolled", "root=true waist=false neck=false wrist=false motor=false drag=true sockets=4")
assert(Ragdoll.Disable(rig), "Disable returned false")
expect("recovered", "root=true waist=true neck=true wrist=false motor=true drag=true sockets=2")
if not failed then
	print("[Ragdoll] ok")
end
