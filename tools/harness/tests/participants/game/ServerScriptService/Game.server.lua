local GaxiaServer = require(game:GetService("ServerStorage").__GaxPkgs_Server)
local Participants = GaxiaServer.Participants

local function makeBot(number: number): (Model, string?)
	local model = Instance.new("Model")
	model.Name = `Bot{number}`
	local root = Instance.new("Part")
	root.Name = "HumanoidRootPart"
	root.Parent = model
	model.PrimaryPart = root
	Instance.new("Humanoid").Parent = model
	model.Parent = workspace
	return model, `Robo {number}`
end

local log: { string } = {}
local function note(text: string)
	table.insert(log, text)
end
Participants.Spawned:Connect(function(who)
	note(`spawned {who.Name}`)
end)
Participants.Died:Connect(function(who)
	note(`died {who.Name}`)
end)
Participants.RoleChanged:Connect(function(who, before)
	note(`{who.Name} {if before == "" then "-" else before}>{who.Role}`)
end)
Participants.Observe(function(who)
	note(`in {who.Name}`)
	return function()
		note(`out {who.Name}`)
	end
end)
_G.Participants = Participants
_G.makeBot = makeBot
_G.takeLog = function(): string
	local text = table.concat(log, ", ")
	table.clear(log)
	return text
end
