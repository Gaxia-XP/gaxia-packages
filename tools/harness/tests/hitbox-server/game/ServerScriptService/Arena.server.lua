-- A part that crosses the player's sword at 20 studs/s, an enemy that stands in it, and a sword.
local GaxiaServer = require(game:GetService("ServerStorage").__GaxPkgs_Server)
local Hitbox = GaxiaServer.Hitbox

local arena = { hits = {}, refused = {} }
_G.arena = arena

local target = Instance.new("Part")
target.Name = "Target"
target.Anchored = true
target.Size = Vector3.new(2, 2, 2)
target.CFrame = CFrame.new(-500, 5, -3.5)
target.Parent = workspace
Hitbox.Track(target)
-- Set CrossAt (os.clock time) and the part is in the middle of the sword at that moment.
game:GetService("RunService").Heartbeat:Connect(function()
	local crossAt = workspace:GetAttribute("CrossAt")
	if crossAt then
		target.CFrame = CFrame.new(20 * (os.clock() - crossAt), 5, -3.5)
	end
end)

local function enemy(name: string, position: Vector3): Model
	local model = Instance.new("Model")
	model.Name = name
	local root = Instance.new("Part")
	root.Name = "HumanoidRootPart"
	root.Anchored = true
	root.CFrame = CFrame.new(position)
	root.Parent = model
	Instance.new("Humanoid").Parent = model
	model.PrimaryPart = root
	model.Parent = workspace
	return model
end
arena.enemy = enemy("Enemy", Vector3.new(0, 5, -5))
arena.untrack = Hitbox.Track(arena.enemy)
Hitbox.Track(enemy("Far", Vector3.new(0, 5, -60)))

Hitbox.Define("Sword", {
	Size = Vector3.new(6, 5, 7), Offset = CFrame.new(0, 0, -3.5), Delay = 0.2, Duration = 0.15, Cooldown = 0.5,
	CanUse = function()
		if workspace:GetAttribute("Slow") then
			task.wait(0.4)
		end
		return not workspace:GetAttribute("Disarmed")
	end,
	OnHit = function(player: Player, thing: Instance)
		if workspace:GetAttribute("Boom") then
			workspace:SetAttribute("Boom", nil)
			error("boom from OnHit")
		end
		table.insert(arena.hits, `{player.Name}>{thing.Name}`)
	end,
})
Hitbox.OnRejected:Connect(function(_, reason: string)
	table.insert(arena.refused, reason)
end)

local function refuses(what: string, fn: () -> ()): ()
	local ok, err = pcall(fn)
	if ok then
		print(`[Hitbox] FAIL: {what} raised no error`)
	elseif not string.find(tostring(err), "Hitbox", 1, true) then
		print(`[Hitbox] FAIL: {what}: unclear error: {err}`)
	end
end
refuses("defining Sword twice", function()
	Hitbox.Define("Sword", { Size = Vector3.one, Duration = 1, Cooldown = 1, OnHit = function() end })
end)
refuses("an attack without a size", function()
	Hitbox.Define("NoSize", { Duration = 1, Cooldown = 1, OnHit = function() end } :: any)
end)
refuses("a NaN cooldown", function()
	Hitbox.Define("NaN", { Size = Vector3.one, Duration = 1, Cooldown = 0 / 0, OnHit = function() end })
end)
refuses("tracking a thing twice", function()
	Hitbox.Track(target)
end)
refuses("tracking a model without a root", function()
	Hitbox.Track(Instance.new("Model"))
end)
arena.refuses = refuses
