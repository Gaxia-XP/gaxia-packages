local Gaxia = require(game:GetService("ReplicatedStorage").__GaxPkgs)

local failed: { string } = {}
local function check(ok: boolean, what: string)
	if not ok then
		table.insert(failed, what)
	end
end

local Effects = Gaxia.Effects
local host = workspace:WaitForChild("Gaxia_EffectsHost")
local function count(): number
	return #host:GetChildren()
end

-- At a point.
Effects.ShowWord("แป้ก!", Vector3.new(1, 5, 2), { Color = Color3.new(1, 0, 0), Time = 0.6, Rise = 4 })
local gui = host:FindFirstChildWhichIsA("BillboardGui", true) :: BillboardGui
local label = gui:FindFirstChildWhichIsA("TextLabel") :: TextLabel
check((gui.Adornee :: BasePart).Position == Vector3.new(1, 5, 2), "word at the wrong point")
check(label.Text == "แป้ก!" and label.TextColor3 == Color3.new(1, 0, 0), "text or colour")
check(gui.Size.X.Scale >= gui.Size.Y.Scale * 3, "box too narrow")
task.wait(0.3)
check(label.Size == UDim2.fromScale(1, 1) and label.TextTransparency == 0, "not at full size")
-- the harness sets a tween's end values when it completes: look between the end (0.6) and the removal (0.65)
task.wait(0.32)
check(math.abs(gui.StudsOffsetWorldSpace.Y - 4) < 1e-3, "does not rise")
check(label.TextTransparency == 1, "does not fade")
task.wait(0.1)
check(count() == 0, "the word was not removed")

-- Over a part it follows, and on an attachment; a "!" that stays put and straight.
local head = Instance.new("Part")
head.Size = Vector3.new(2, 4, 2)
head.Parent = workspace
Effects.ShowWord("!", head, { Rise = 0, Tilt = 0, Size = 2 })
local over = host:FindFirstChildWhichIsA("BillboardGui") :: BillboardGui
check(over.Adornee == head and over.StudsOffsetWorldSpace == Vector3.new(0, 3, 0), "not just above the part")
check((over:FindFirstChildWhichIsA("TextLabel") :: TextLabel).Rotation == 0, "tilted")
task.wait(0.5)
check(over.StudsOffsetWorldSpace == Vector3.new(0, 3, 0), "rose with Rise = 0")
local spot = Instance.new("Attachment")
spot.Parent = head
Effects.ShowWord("+10", spot)
check(count() == 2, "attachment")
Effects.ClearAll()
check(count() == 0, "ClearAll left a word")
task.wait(1.2) -- the timers of the cleared words run without an error

-- The ring.
Effects.ShowLanding(Vector3.new(0, 1, 0), 0.5, { Radius = 3 })
local ring = host:FindFirstChildWhichIsA("BasePart") :: BasePart
check(ring.Position.Y > 1 and ring.Position.Y < 1.2 and ring.Anchored and not ring.CanCollide and not ring.CanQuery, "ring part")
local frames = (ring:FindFirstChildWhichIsA("SurfaceGui") :: SurfaceGui):GetChildren()
local inner, closing = frames[1] :: Frame, frames[2] :: Frame
check(math.abs(ring.Size.X * inner.Size.X.Scale - 6) < 1e-3, "the circle does not have the radius")
check(closing.Size.X.Scale > inner.Size.X.Scale, "the outer ring starts outside")
task.wait(0.52)
check(ring.Parent ~= nil and closing.Size == inner.Size, "not closed at the landing")
task.wait(0.2)
check(count() == 0, "the ring was not removed")

local slope = CFrame.new(0, 5, 0) * CFrame.Angles(0, 0, math.rad(30))
local cancel = Effects.ShowLanding(slope, 5)
local tilted = host:FindFirstChildWhichIsA("BasePart") :: BasePart
check((tilted.CFrame.UpVector - slope.UpVector).Magnitude < 1e-3, "ignores the slope")
cancel()
check(count() == 0, "cancel left the ring")
cancel() -- a second call does nothing
Effects.ShowLanding(Vector3.zero, 5)
Effects.ClearAll()
check(count() == 0, "ClearAll left a ring")

print(if #failed == 0 then "[WordRing] ok" else "[WordRing] FAIL: " .. table.concat(failed, " | "))
