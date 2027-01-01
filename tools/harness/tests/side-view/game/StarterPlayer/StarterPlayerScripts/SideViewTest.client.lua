local Gaxia = require(game:GetService("ReplicatedStorage").__GaxPkgs)
local SideView, Sprite = Gaxia.SideView, Gaxia.Sprite
local failures: { string } = {}
local function check(ok: boolean, what: string): ()
	if not ok then
		table.insert(failures, what)
	end
end
local function near(a: number, b: number): boolean
	return math.abs(a - b) < 1e-6
end

local camera = SideView.new(800, 400, 20, 350)
check(SideView.PixelsPerStud(camera) == 20, "20 pixels a stud")
camera.x = 10
local px, py = SideView.ToScreen(camera, 13, 2)
check(px == 460 and py == 310, "ToScreen")
local x, y = SideView.ToWorld(camera, px, py)
check(near(x, 13) and near(y, 2), "ToWorld is the way back")
check(SideView.ClampX(camera, -50, 0, 100) == 20 and SideView.ClampX(camera, 500, 0, 100) == 80, "stays inside the level")
check(SideView.ClampX(camera, 3, 0, 30) == 15, "a level that fits stands in the middle")
camera.x = 50
SideView.Pan(camera, 100, 0, 100)
check(camera.x == 45, "a drag to the right shows what is on the left")
SideView.Pan(camera, 9999, 0, 100)
check(camera.x == 20, "and stops at the end")

local gui = Instance.new("ScreenGui")
local sheet = "rbxassetid://1"
local label = Sprite.new(gui, "Goblin", { Image = sheet, Rect = { 10, 20, 30, 40 } }, UDim2.fromOffset(30, 40), UDim2.new())
check(label.Image == sheet and label.ImageRectOffset == Vector2.new(10, 20) and label.ImageRectSize == Vector2.new(30, 40), "cut out")
Sprite.Set(label, { Image = sheet, Rect = { 10, 20, 30, 40 } }, { Flip = true, Share = 0.5 })
check(label.ImageRectOffset == Vector2.new(40, 20) and label.ImageRectSize == Vector2.new(-30, 20), "mirrored, the upper half")
Sprite.Set(label, { Image = sheet })
check(label.ImageRectSize == Vector2.zero, "all of it again")
local panel = Sprite.new(gui, "Panel", { Image = sheet, Rect = { 0, 0, 60, 60 }, Slice = { 20, 20, 40, 40 }, SliceScale = 0.5 }, UDim2.fromOffset(200, 100), UDim2.new())
check(panel.ScaleType == Enum.ScaleType.Slice and panel.SliceCenter == Rect.new(20, 20, 40, 40) and panel.SliceScale == 0.5, "a frame")

print(if #failures == 0 then "[Side] ok" else "[Side] FAIL: " .. table.concat(failures, " | "))
