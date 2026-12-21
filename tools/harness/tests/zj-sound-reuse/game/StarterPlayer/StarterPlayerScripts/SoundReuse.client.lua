local Gaxia = require(game:GetService("ReplicatedStorage").__GaxPkgs)
local Sound = Gaxia.Sound

local failed: { string } = {}
local function check(ok: boolean, what: string)
	if not ok then
		table.insert(failed, what)
	end
end

local fresh = Sound.Play("rbxassetid://1")
local home, rollOff = fresh.Parent, fresh.RollOffMaxDistance
Sound.StopAll()

local group = Instance.new("SoundGroup")
local speaker = Instance.new("Part")
speaker.Parent = workspace
local first = Sound.Play("rbxassetid://2", { SoundGroup = group, RollOffMaxDistance = 33, Parent = speaker, PlaybackSpeed = 2, Name = "Boom" })
check(first.SoundGroup == group and first.Parent == speaker, "props were not applied")
Instance.new("EchoSoundEffect").Parent = first
Sound.StopAll()

local second = Sound.Play("rbxassetid://3")
check(second == first, "the pooled Sound was not reused")
check(second.SoundGroup == nil, "SoundGroup leaked")
check(second.RollOffMaxDistance == rollOff, "RollOffMaxDistance leaked")
check(second.Parent == home, "Parent leaked")
check(second.PlaybackSpeed == 1, "PlaybackSpeed leaked")
check(#second:GetChildren() == 0, "a sound effect leaked")
check(second.Name == fresh.Name and second.Name ~= "Boom", "Name leaked")
Sound.StopAll()

-- The part the sound plays on is destroyed, and the Sound with it.
local doomed = Sound.Play("rbxassetid://4", { Parent = speaker })
speaker:Destroy()
Sound.StopAll()
for _ = 1, 3 do
	local s = Sound.Play("rbxassetid://5")
	check(s ~= doomed and s.Parent == home, "a destroyed Sound was reused")
end
Sound.StopAll()

-- A fade-out that outlives StopAll must not silence the next track on the same Sound.
local old = Sound.PlayMusic("rbxassetid://6", 0)
Sound.StopMusic(2)
task.wait(0.5)
Sound.StopAll()
local new = Sound.PlayMusic("rbxassetid://7", 0.5)
check(new == old, "the pooled music Sound was not reused")
task.wait(3)
check(new.IsPlaying and new.Volume == 1, "the old fade-out silenced the new track")
print(if #failed == 0 then "[Sound] ok" else "[Sound] FAIL: " .. table.concat(failed, " | "))
