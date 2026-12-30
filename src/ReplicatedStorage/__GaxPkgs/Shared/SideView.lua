--!strict
-- ─────────────────────────────────────────────────────────────
-- SideView.lua
-- Location: ReplicatedStorage/__GaxPkgs/Shared/SideView
-- Purpose : The camera of a 2D game seen from the side: studs to pixels and back, a view that pans
--           left and right between the ends of the level, and a ground line that stays put.
--           World x grows to the right and y upwards; screen y grows downwards. Pixels count from
--           the top-left corner of the ScreenGui (or frame) that the level is drawn in.
--           Pure: no services. Draw the pictures with Gaxia.Sprite.
-- ─────────────────────────────────────────────────────────────

local SideView = {}

export type Camera = {
	x: number, -- the stud in the middle of the screen
	width: number, -- of the screen, in pixels
	height: number,
	studs: number, -- how many studs the screen is high: the same on every device
	groundPx: number, -- the pixel row where world y = 0 is
}

-- A camera for a screen of width x height pixels that shows `studs` studs from top to bottom.
-- `groundPx` is the row of world y = 0 (default: the bottom edge).
function SideView.new(width: number, height: number, studs: number, groundPx: number?): Camera
	return { x = 0, width = width, height = height, studs = studs, groundPx = groundPx or height }
end

-- Pixels in one stud.
function SideView.PixelsPerStud(camera: Camera): number
	return camera.height / camera.studs
end

-- The pixel of a world point.
function SideView.ToScreen(camera: Camera, x: number, y: number): (number, number)
	local scale = SideView.PixelsPerStud(camera)
	return camera.width / 2 + (x - camera.x) * scale, camera.groundPx - y * scale
end

-- The world point of a pixel. For a press (InputObject.Position, Gaxia.Pointer) take the
-- AbsolutePosition of the frame that the level is drawn in away first.
function SideView.ToWorld(camera: Camera, px: number, py: number): (number, number)
	local scale = SideView.PixelsPerStud(camera)
	return camera.x + (px - camera.width / 2) / scale, (camera.groundPx - py) / scale
end

-- Where the middle of the view may be at `x` so that the screen stays between the two ends of a
-- level; the middle of the level when all of it fits on the screen.
function SideView.ClampX(camera: Camera, x: number, minX: number, maxX: number): number
	local half = camera.width / SideView.PixelsPerStud(camera) / 2
	local low, high = minX + half, maxX - half
	if low >= high then
		return (minX + maxX) / 2
	end
	return math.clamp(x, low, high)
end

-- Moves the camera after a finger or the mouse dragged the level by `pixels` to the right.
function SideView.Pan(camera: Camera, pixels: number, minX: number, maxX: number): ()
	camera.x = SideView.ClampX(camera, camera.x - pixels / SideView.PixelsPerStud(camera), minX, maxX)
end

return SideView
