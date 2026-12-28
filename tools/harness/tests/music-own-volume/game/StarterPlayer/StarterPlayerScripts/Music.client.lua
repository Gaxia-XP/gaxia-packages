local Gaxia = require(game:GetService("ReplicatedStorage").__GaxPkgs)

local failed: { string } = {}
local function check(ok: boolean, what: string)
	if not ok then
		table.insert(failed, what)
	end
end

local Sound = Gaxia.Sound
local function near(a: number, b: number): boolean
	return math.abs(a - b) < 1e-3
end

-- Without the new argument: full volume, normal speed, looped.
local plain = Sound.PlayMusic("rbxassetid://1", 0)
check(plain.Volume == 1 and plain.PlaybackSpeed == 1 and plain.Looped, "the old call changed")

-- Its own volume and speed, reached at the end of the fade; the old track fades out.
local quiet = Sound.PlayMusic("rbxassetid://2", 0.5, { volume = 0.4, PlaybackSpeed = 1.1 })
check(quiet.Volume == 0 and quiet.PlaybackSpeed == 1.1 and quiet.Looped, "start of the fade")
task.wait(0.7)
check(near(quiet.Volume, 0.4), `after the fade: {quiet.Volume}`)
check(not plain.IsPlaying, "the old track still plays")

-- The player's music slider scales it and brings it back.
Sound.SetCategoryVolume("music", 0.5)
check(near(quiet.Volume, 0.2), "category volume")
local loud = Sound.PlayMusic("rbxassetid://3", 0, { Volume = 0.8, category = "sfx", Looped = false })
check(near(loud.Volume, 0.4) and not loud.Looped, "Volume / Looped")
Sound.SetCategoryVolume("sfx", 0)
check(near(loud.Volume, 0.4), "music went to another bus")
Sound.SetCategoryVolume("music", 1)
check(near(loud.Volume, 0.8), "category volume back to 1")

-- Nothing is left on the Sounds the next tracks reuse.
Sound.StopAll()
for id = 4, 6 do
	local again = Sound.PlayMusic(`rbxassetid://{id}`, 0)
	check(again.Volume == 1 and again.PlaybackSpeed == 1 and again.Looped, `track {id} kept old settings`)
	task.wait(0.1)
end
Sound.StopMusic(0)

print(if #failed == 0 then "[Music] ok" else "[Music] FAIL: " .. table.concat(failed, " | "))
