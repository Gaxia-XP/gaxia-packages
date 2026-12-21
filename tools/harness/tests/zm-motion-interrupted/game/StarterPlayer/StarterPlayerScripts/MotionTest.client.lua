local Motion = require(game:GetService("ReplicatedStorage").__GaxPkgs).UI.Motion

local failed: { string } = {}
local function check(ok: boolean, what: string)
	if not ok then
		table.insert(failed, what)
	end
end

local screen = Instance.new("ScreenGui")
screen.Parent = game:GetService("Players").LocalPlayer:WaitForChild("PlayerGui")
local REST = UDim2.new(0.5, 10, 0.25, 20)
local function panel(): Frame
	local frame = Instance.new("Frame")
	frame.Position = REST
	frame.Parent = screen
	return frame
end

local faded = panel()
Motion.FadeOut(faded, 0.2)
task.wait(0.5)
check(faded.Visible == false, "a finished FadeOut does not hide the GUI")
local interrupted = panel()
local fade = Motion.FadeOut(interrupted, 0.5)
task.wait(0.1)
fade:Cancel()
task.wait(0.1)
check(interrupted.Visible == true, "a cancelled FadeOut hides the GUI")

local slid = panel()
for _ = 1, 3 do
	Motion.SlideIn(slid, "Left", 0.5)
	task.wait(0.1)
end
task.wait(1)
check(slid.Position == REST, `SlideIn again mid-way ends at {slid.Position}`)
-- The game moved the GUI: that is its new place.
slid.Position = UDim2.fromScale(0.1, 0.1)
Motion.SlideIn(slid, "Right", 0.2)
task.wait(0.5)
check(slid.Position == UDim2.fromScale(0.1, 0.1), `SlideIn after a move ends at {slid.Position}`)

-- Moved by the game right after a cancel, or while paused: that place counts.
local moved = panel()
local slide = Motion.SlideIn(moved, "Left", 0.5)
task.wait(0.1)
slide:Cancel()
moved.Position = UDim2.fromScale(0.1, 0.1)
Motion.SlideIn(moved, "Left", 0.1)
task.wait(0.5)
check(
	moved.Position == UDim2.fromScale(0.1, 0.1),
	`SlideIn after cancel and move ends at {moved.Position}`
)
local paused = panel()
Motion.SlideIn(paused, "Left", 0.5):Pause()
paused.Position = UDim2.fromScale(0.1, 0.1)
task.wait(0.2)
Motion.Shake(paused, 8, 0.2)
task.wait(0.5)
check(
	paused.Position == UDim2.fromScale(0.1, 0.1),
	`Shake after pause and move ends at {paused.Position}`
)

local shaken = panel()
for _ = 1, 3 do
	Motion.Shake(shaken, 50, 0.6)
	task.wait(0.07)
end
task.wait(1.5)
check(shaken.Position == REST, `Shake again mid-way ends at {shaken.Position}`)
local both = panel()
Motion.SlideIn(both, "Up", 0.5)
task.wait(0.1)
Motion.Shake(both, 20, 0.3)
check(both.Position == REST, "Shake during SlideIn sweeps in from off-screen")
task.wait(1.5)
check(both.Position == REST, `Shake during SlideIn ends at {both.Position}`)

print(if #failed == 0 then "[Motion] ok" else "[Motion] FAIL: " .. table.concat(failed, " | "))
