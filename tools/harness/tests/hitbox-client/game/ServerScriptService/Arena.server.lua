-- Player1 swings (Swing.client.lua); Player2 never does.
local Players = game:GetService("Players")
local Hitbox = require(game:GetService("ServerStorage").__GaxPkgs_Server).Hitbox

local function part(name: string, position: Vector3): Part
	local new = Instance.new("Part")
	new.Name = name
	new.Anchored = true
	new.Size = Vector3.new(2, 2, 2)
	new.CFrame = CFrame.new(position)
	new.Parent = workspace
	return new
end
Hitbox.Track(part("Front", Vector3.new(0, 5, -4)))
Hitbox.Track(part("Behind", Vector3.new(0, 5, 4)))

-- A crowd far away, for one attack that reaches all of it.
for i = 1, 90 do
	Hitbox.Track(part("Crowd", Vector3.new(i % 10, 5, 100 + i // 10)))
end
local crowd = 0
Hitbox.Define("Quake", {
	Size = Vector3.new(30, 5, 30), Offset = CFrame.new(0, 0, 105), Duration = 0.1, Cooldown = 0.5,
	OnHit = function()
		crowd += 1
	end,
})

local hits: { string } = {}
local function attack(name: string, duration: number): ()
	Hitbox.Define(name, {
		Size = Vector3.new(6, 5, 7), Offset = CFrame.new(0, 0, -3.5), Delay = 0.2, Duration = duration, Cooldown = 0.5,
		OnHit = function(player: Player, thing: Instance)
			-- both players spawn at the same point: count only the parts
			if thing:IsA("BasePart") then
				table.insert(hits, `{name}:{player.Name}>{thing.Name}`)
			end
		end,
	})
end
attack("Sword", 0.3)
attack("Flash", 0.001)
Hitbox.OnRejected:Connect(function(player: Player, reason: string)
	print(`[HitboxClient] FAIL: {player.Name} was refused: {reason}`)
end)

local remote = Instance.new("RemoteEvent")
remote.Name = "Report"
remote.Parent = game:GetService("ReplicatedStorage")
remote.OnServerEvent:Connect(function(_, answers: string)
	local want = "true,false,false,true"
	local wantHits = "Sword:Player1>Front,Flash:Player1>Front"
	local Chrono = require(game:GetService("ReplicatedStorage").__GaxPkgs.Shared.Chrono)
	local second = Chrono.Holder.GetEntityFromPlayer(Players:WaitForChild("Player2") :: Player) ~= nil
	if answers ~= want then
		print(`[HitboxClient] FAIL: Swing returned {answers}, want {want}`)
	elseif table.concat(hits, ",") ~= wantHits then
		print(`[HitboxClient] FAIL: hits {table.concat(hits, ",")}, want {wantHits}`)
	elseif crowd ~= 90 then
		print(`[HitboxClient] FAIL: the quake hit {crowd} of 90`)
	elseif not second then
		print("[HitboxClient] FAIL: the player who never swung is not registered")
	else
		print("[HitboxClient] ok")
	end
end)
