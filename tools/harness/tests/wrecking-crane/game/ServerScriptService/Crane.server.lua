local GaxiaServer = require(game:GetService("ServerStorage").__GaxPkgs_Server)
local function part(name: string, position: Vector3, anchored: boolean): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Size = Vector3.new(4, 4, 4)
	p.CFrame = CFrame.new(position)
	p.Anchored = anchored
	p.Parent = workspace
	return p
end
-- The arm points along +X; angle 0 looks at -Z.
local hub, tip, ball = part("Hub", Vector3.new(0, 50, 0), true), part("Tip", Vector3.new(30, 60, 0), false), part("Ball", Vector3.new(30, 40, 0), false)
local rope = Instance.new("RopeConstraint")
rope.Parent = ball
_G.steps = 0
_G.make = function(more: { [string]: any }?)
	hub.CFrame = CFrame.new(0, 50, 0)
	local options: any = { Hub = hub, Tip = tip, Ball = ball, Rope = rope, LookAt = Vector3.new(0, 0, -100), ParkAngle = 40, TurnSpeed = 20, TurnAccel = 40, RopeMin = 10, RopeMax = 40 }
	for key, value in more or {} do
		options[key] = value
	end
	_G.crane = GaxiaServer.WreckingCrane.new(options)
	_G.crane.BeforePhysics:Connect(function(_: BasePart, dt: number)
		_G.steps += 1
		assert(dt > 0)
	end)
	return _G.crane
end
_G.make()
_G.hub, _G.ball, _G.rope = hub, ball, rope
